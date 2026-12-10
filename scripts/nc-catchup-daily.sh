#!/usr/bin/env bash
# Daily catch-up of QC's NC feed (db mtu, quality.nc_issue) into the app.
#
# Exports the two source tables over ssh (nothing written on CT100), stages the
# importer from origin/main into the backend container on CT102, previews, and
# (unless --dry-run) writes. Verifies row counts, tears down every staged file,
# appends ONE line to the log and files ONE kanban card when something was
# imported or something failed. See docs/nc-history-import.md.
#
# Usage: nc-catchup-daily.sh [--dry-run] [--account-id N] [--nc-csv F] [--defect-csv F] [-h]
# Env:   NC_CATCHUP_HOSTS, _REPO, _REF, _NO_FETCH=1, _LOG, _CONTAINER (see defaults below)
# shellcheck disable=SC2317  # functions run from the EXIT trap
set -euo pipefail
set -o errtrace
umask 077

DRY=0 ACCOUNT=2 NC_CSV="" DEFECT_CSV=""
HOSTS=${NC_CATCHUP_HOSTS:-"pve-relats pve-relats-alt"}
REPO=${NC_CATCHUP_REPO:-/opt/claude-code/lean-platform}
REF=${NC_CATCHUP_REF:-origin/main}
LOG=${NC_CATCHUP_LOG:-/root/.hermes/state/nc-catchup.log}
CONTAINER=${NC_CATCHUP_CONTAINER:-lean-platform-backend-1}
LOCK=/root/.hermes/state/nc-catchup.lock
SCRATCH=/root/.hermes/cache/scratch
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=15)

usage() { sed -n "2,/^# Env:/p" "$0" | sed "s/^# \{0,1\}//"; }
while (($#)); do
  case $1 in
    --dry-run) DRY=1 ;;
    --account-id) ACCOUNT=${2:?--account-id needs a value}; shift ;;
    --nc-csv) NC_CSV=${2:?--nc-csv needs a value}; shift ;;
    --defect-csv) DEFECT_CSV=${2:?--defect-csv needs a value}; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
[[ $ACCOUNT =~ ^[1-9][0-9]*$ ]] || { echo "--account-id must be a positive integer" >&2; exit 2; }

# Run state, reported in the log line.
STATUS="" REASON="" SHA=- CHECKOUT=- HOST="" READ=- MAPPED=- TO_INSERT=- INSERTED=- CODES=0
BLANK=- IDS="" NEW_CODES="" FAIL_LINES="" ERR_LINE=0 T="" ISSUES=""
CLEAN_LINES=()

stamp() { TZ=Asia/Ho_Chi_Minh date +%Y-%m-%dT%H:%M:%S%:z; }

write_log() {
  local reason=${REASON//\"/\'}
  reason=${reason//$'\n'/ }
  LINE="$(stamp) nc-catchup $1 sha=$SHA checkout=$CHECKOUT host=${HOST:--} account=$ACCOUNT read=$READ mapped=$MAPPED to_insert=$TO_INSERT inserted=$INSERTED codes=+$CODES skipped-blank-source=$BLANK"
  [[ -n $IDS ]] && LINE+=" nc_ids=${IDS// /,}"
  [[ -n $reason ]] && LINE+=" reason=\"$reason\""
  mkdir -p "$(dirname "$LOG")"
  echo "$LINE" >>"$LOG"
  echo "$LINE"
}

# ---- single instance ----
mkdir -p "$(dirname "$LOCK")" "$SCRATCH"
exec 9>"$LOCK"
if ! flock -n 9; then
  REASON="another run holds $LOCK"
  write_log FAIL
  exit 1
fi

# ---- remote helpers ----
ct() { local n=$1; shift; "${SSH[@]}" "$HOST" "pct exec $n -- $*"; }                 # reads stdin
pg() { local db=$1; shift; ct 100 "runuser -u postgres -- psql -d $db -X -v ON_ERROR_STOP=1 $* -f -"; }
dock() { ct 102 "docker exec $CONTAINER $*"; }
stage() { ct 102 "docker exec -i -u root $CONTAINER sh -c 'mkdir -p /app/dev && cat > $2'" <"$1"; }

fail() { STATUS=FAIL; REASON=$1; exit 1; }

# ---- teardown, log, card: always runs, in this order ----
verify() { # place, command to run on the host; "none" printed means nothing left
  local out
  out=$("${SSH[@]}" "$HOST" "$2" 2>/dev/null </dev/null) || out="check failed"
  if [[ $out == none ]]; then CLEAN_LINES+=("clean $1")
  else CLEAN_LINES+=("NOT CLEAN $1: ${out//$'\n'/ }"); ISSUES+="NOT CLEAN $1; "; fi
}

teardown() {
  rm -rf "$T"
  if [[ -z $T || ! -e $T ]]; then CLEAN_LINES+=("clean hermes"); else CLEAN_LINES+=("NOT CLEAN hermes: $T remains"); ISSUES+="NOT CLEAN hermes; "; fi
  if [[ -z $HOST ]]; then
    CLEAN_LINES+=("skipped ct100/ct102/container (nothing staged)")
    return
  fi
  ct 102 "docker exec -u root $CONTAINER sh -c 'rm -f /tmp/nc-catchup-*.csv; rm -rf /app/dev'" </dev/null >/dev/null 2>&1
  verify ct100 "pct exec 100 -- bash -c 'ls /tmp/nc-catchup-*.csv 2>/dev/null || echo none'"
  verify ct102 "pct exec 102 -- bash -c 'ls /tmp/nc-catchup-*.csv 2>/dev/null || echo none'"
  verify container "pct exec 102 -- docker exec $CONTAINER sh -c 'ls -d /app/dev /tmp/nc-catchup-* 2>/dev/null || echo none'"
}

file_card() {
  local title body key
  if [[ $STATUS == ok || $STATUS == dry-run ]]; then title="$INSERTED NC imported"
  elif [[ $STATUS == FAIL ]]; then title="FAILED (${REASON:0:70})"
  else title="$STATUS (${REASON:0:70})"; fi
  title="NC catch-up $(TZ=Asia/Ho_Chi_Minh date +%F): $title"
  key="nc-catchup-$(TZ=Asia/Ho_Chi_Minh date +%Y%m%d)"
  body=$(mktemp "$SCRATCH/nc-catchup-card.XXXXXX")
  {
    echo "Log line:"; echo; echo "    $LINE"; echo
    echo "Inserted nc_ids: ${IDS:-none}"
    echo "New defect codes: ${NEW_CODES:-none}"
    [[ -n $FAIL_LINES ]] && { echo; echo "Failing rows:"; echo; echo "$FAIL_LINES"; }
    echo; echo "What to do: see docs/nc-history-import.md."
  } >"$body"
  env -u HERMES_DELEGATED_CHILD_CONTEXT hermes -p default kanban create "$title" --body-file "$body" \
    --assignee default --created-by nc-catchup-daily --idempotency-key "$key" || echo "card filing failed" >&2
  rm -f "$body"
}

finish() {
  local rc=$?
  trap - EXIT ERR INT TERM
  set +e +u
  if [[ -z $STATUS ]]; then
    if ((rc == 0)); then STATUS=ok; else STATUS=FAIL; REASON="unexpected error near line $ERR_LINE"; fi
  fi
  teardown
  printf '%s\n' "${CLEAN_LINES[@]}"
  if [[ -n $ISSUES ]]; then
    REASON="${REASON:+$REASON; }${ISSUES%; }"
    [[ $STATUS == ok || $STATUS == dry-run ]] && STATUS=FAIL
  fi
  [[ $STATUS == FAIL || $STATUS == UNVERIFIED ]] && rc=1
  write_log "$STATUS"
  if [[ $STATUS == FAIL || $STATUS == UNVERIFIED || ${INSERTED:--} =~ ^[1-9] ]]; then file_card; fi
  exit "$rc"
}
trap 'ERR_LINE=$LINENO' ERR
trap 'REASON="interrupted"; STATUS=FAIL; exit 130' INT TERM
trap finish EXIT

T=$(mktemp -d "$SCRATCH/nc-catchup.XXXXXX")

# ---- code source: origin/main, not the (stale) checked-out tree ----
if [[ ${NC_CATCHUP_NO_FETCH:-0} != 1 ]]; then
  git -C "$REPO" fetch -q origin main || fail "git fetch failed in $REPO"
fi
SHA=$(git -C "$REPO" rev-parse --short=12 "$REF^{commit}") || fail "cannot resolve $REF in $REPO"
CHECKOUT=$(git -C "$REPO" rev-parse --short=12 HEAD) || CHECKOUT=-
for f in import-nc-history nc-history-mapping; do
  git -C "$REPO" show "$SHA:dev/$f.mjs" >"$T/$f.mjs" || fail "cannot read dev/$f.mjs at $SHA"
done

# ---- host pick ----
for h in ${HOSTS//,/ }; do
  if "${SSH[@]}" "$h" 'pct exec 100 -- true' </dev/null >/dev/null 2>&1; then HOST=$h; break; fi
done
if [[ -z $HOST ]]; then
  STATUS=UNVERIFIED; REASON="CT100 unreachable via ${HOSTS//,/ }"
  exit 1
fi
echo "Code $SHA (checkout $CHECKOUT), host $HOST, account $ACCOUNT$([[ $DRY == 1 ]] && echo ', dry run')"

# ---- export (nothing written on CT100) ----
if [[ -z $NC_CSV ]]; then
  NC_CSV=$T/nc_issue.csv
  pg mtu -q >"$NC_CSV" 2>"$T/nc.err" <<'SQL' || fail "export of quality.nc_issue failed"
\copy (select * from quality.nc_issue order by nc_id) to stdout with csv header
SQL
fi
if [[ -z $DEFECT_CSV ]]; then
  DEFECT_CSV=$T/nc_defect_code.csv
  pg mtu -q >"$DEFECT_CSV" 2>"$T/defect.err" <<'SQL' || fail "export of quality.nc_defect_code failed"
\copy (select * from quality.nc_defect_code where not (regexp_replace(coalesce(defect_en,''), '\s', '', 'g') = '' and regexp_replace(coalesce(defect_vi,''), '\s', '', 'g') = '') order by car) to stdout with csv header
SQL
fi
blank_codes() {
  pg mtu -At 2>/dev/null <<'SQL'
select coalesce(string_agg(car, ',' order by car), 'none') from quality.nc_defect_code
 where regexp_replace(coalesce(defect_en,''), '\s', '', 'g') = '' and regexp_replace(coalesce(defect_vi,''), '\s', '', 'g') = '';
SQL
}
BLANK=$(blank_codes) || BLANK=-

# ---- app baseline (read-only) ----
baseline() {
  pg leanplatform -At 2>/dev/null >"$T/base.$1" <<'SQL'
select 'N ' || count(*) from quality_issues;
select 'O ' || count(*) from quality_issues where status in ('open','contained');
select 'R ' || external_ref from quality_issues where source = 'import' and external_ref is not null;
select 'C ' || code from defect_codes;
SQL
}
base_val() { sed -n "s/^$2 //p" "$T/base.$1"; }
base_list() { sed -n "s/^$2 //p" "$T/base.$1" | LC_ALL=C sort; }
baseline before || fail "cannot read the app baseline"
N_BEFORE=$(base_val before N) O_BEFORE=$(base_val before O)
echo "App before: $N_BEFORE issues, $O_BEFORE open/contained"

# ---- stage into the backend container ----
stage "$T/import-nc-history.mjs" /app/dev/import-nc-history.mjs || fail "staging importer failed"
stage "$T/nc-history-mapping.mjs" /app/dev/nc-history-mapping.mjs || fail "staging mapping module failed"
stage "$NC_CSV" /tmp/nc-catchup-nc_issue.csv || fail "staging nc csv failed"
stage "$DEFECT_CSV" /tmp/nc-catchup-nc_defect_code.csv || fail "staging defect csv failed"

run_import() { # extra importer flags; output to $T/import.out, exit status in IMPORT_RC
  IMPORT_RC=0
  dock node /app/dev/import-nc-history.mjs --account-id "$ACCOUNT" \
    --nc-csv /tmp/nc-catchup-nc_issue.csv --defect-csv /tmp/nc-catchup-nc_defect_code.csv "$@" \
    >"$T/import.out" 2>&1 </dev/null || IMPORT_RC=$?
}
out_sed() { sed -n "$1" "$T/import.out"; }

# ---- preview ----
run_import
if ((DRY)); then cat "$T/import.out"; else out_sed '/^\(Rows:\|Mapping failures\|To insert\)/p'; fi
ROWS=$(out_sed 's/^Rows: \([0-9]*\) read, [0-9]* skipped (judge OK), \([0-9]*\) mapped$/\1 \2/p')
READ=${ROWS% *} MAPPED=${ROWS#* }
[[ -n $ROWS ]] || READ=- MAPPED=-
FAILURES=$(out_sed 's/^Mapping failures \([0-9]*\)$/\1/p')
TO_INSERT=$(out_sed 's/^To insert \([0-9]*\), already present.*/\1/p')
[[ -z $TO_INSERT ]] && TO_INSERT=-
if [[ $READ == - || -z $FAILURES || $TO_INSERT == - ]]; then
  reason=$(out_sed 's/^FAILED: //p' | head -n1)
  fail "preview output unparseable (rc=$IMPORT_RC${reason:+, $reason})"
fi
if ((FAILURES != 0)); then
  FAIL_LINES=$(awk '/^Mapping failures/{f=1;next} f&&/^  /{print;next} f{exit}' "$T/import.out")
  echo "$FAIL_LINES"
  fail "$FAILURES mapping failure(s), nothing written"
fi
((IMPORT_RC == 0)) || fail "preview failed (rc=$IMPORT_RC): $(out_sed 's/^FAILED: //p' | head -n1)"
INSERTED=0

if ((DRY)); then STATUS=dry-run; exit 0; fi
if ((TO_INSERT == 0)); then STATUS=ok; exit 0; fi

# ---- write ----
run_import --write
out_sed '/^\(Rows:\|Mapping failures\|To insert\|WRITTEN:\|FAILED:\)/p'
INSERTED=-
((IMPORT_RC == 0)) || fail "write failed (rc=$IMPORT_RC): $(out_sed 's/^FAILED: //p' | head -n1)"
WRITTEN=$(out_sed 's/^WRITTEN: issues \([0-9]*\) \/ products [0-9]* \/ defect codes [0-9]*$/\1/p')
[[ -n $WRITTEN ]] || fail "write output unparseable (no WRITTEN line)"
INSERTED=$WRITTEN
baseline after || fail "cannot re-read the app baseline after the write"
N_AFTER=$(base_val after N) O_AFTER=$(base_val after O)
IDS=$(comm -13 <(base_list before R) <(base_list after R) | paste -sd' ')
NEW_CODES=$(comm -13 <(base_list before C) <(base_list after C) | paste -sd' ')
CODES=$(wc -w <<<"$NEW_CODES")
echo "App after: $N_AFTER issues, $O_AFTER open/contained"
if ! ((N_AFTER == N_BEFORE + TO_INSERT && N_AFTER == N_BEFORE + INSERTED)); then
  fail "count mismatch: before $N_BEFORE, to_insert $TO_INSERT, inserted $INSERTED, after $N_AFTER"
fi
((O_AFTER == O_BEFORE)) || fail "open/contained changed from $O_BEFORE to $O_AFTER"
STATUS=ok
exit 0
