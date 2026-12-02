#!/usr/bin/env bash
#
# Put the LAN TLS edge on the plant host, and prove it came up.
#
# The :443 edge exists because a browser exposes no camera to a
# plain-HTTP origin. The tablet has to stay on the company LAN, so it cannot use
# the public hostname, and http://192.168.15.164 is not a secure context — no
# getUserMedia, no scanner. A second edge on the plant IP, with a certificate
# issued by the plant's own root CA, is what makes the camera work there (see
# docs/deployment.md for the whole picture).
#
# This script moves the two files that DESCRIBE that edge — lan-tls.nginx.conf
# and lan-tls.compose.yml, both versioned beside it — into
# /etc/platform-lan-tls, proves the configuration loads with `nginx -t` in a
# throwaway container, brings the `platform-edge-lan` project up, and checks
# that the edge answers 200 with the plant root as the only trust anchor.
#
# It deliberately does nothing else. Certificates are NOT its business: the
# leaf, its key and the public root certificate live in /etc/platform-lan-tls/tls
# and are issued and installed by hand from the root key, which never leaves the
# Hermes host. This script never creates, copies, moves or deletes one; it
# refuses to start without them, so a typo cannot bring up an edge with no
# certificate behind it. Renewal is a documented procedure in
# docs/deployment.md, not a flag here.
#
# Why /etc and not the application tree: the Release runs deploy.sh from a
# runner workspace it re-creates, and /opt/lean-platform/deploy is only ever a
# hand copy, so anything kept under it is only as current as the last person who
# copied it. The compose file mounts its own directory, so the files it mounts
# cannot live somewhere a rewrite can take them.
#
# It runs on the plant host, from a copy of this directory that sits outside the
# application tree, because the `nginx -t` container and the Compose project it
# starts are host-local (docs/deployment.md has the two-step delivery):
#
#     ssh root@192.168.15.164 'mkdir -p /opt/lan-tls-src'           # from the repo root
#     scp -rp deploy/lan-tls/. root@192.168.15.164:/opt/lan-tls-src/
#     sudo /opt/lan-tls-src/install.sh                              # on CT102
#     sudo /opt/lan-tls-src/install.sh --dry-run    # print the plan, change nothing

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Where the edge's files and its certificates live on the host. The compose file
# mounts ./lan-tls.nginx.conf and ./tls relative to itself, so the two text
# files and tls/ must be siblings in this directory.
CONF_DIR="${CONF_DIR:-/etc/platform-lan-tls}"
CERT_DIR="$CONF_DIR/tls"

# Its own project, named apart from `lean-platform` (the application, which
# deploys with --remove-orphans) and `platform-edge` (the :80 edge), so a deploy
# or an `up -d` on either can never remove this container. Must match the
# project name the compose file's own header documents.
COMPOSE_PROJECT="platform-edge-lan"

NGINX_IMAGE="nginx:1.27-alpine"
NETWORK="${NETWORK:-platform}"

# The name the certificate carries. curl verifies the requested host against the
# certificate's SAN, and the leaf has SAN=IP:192.168.15.164,DNS:lean-platform —
# NOT 127.0.0.1. Probing https://127.0.0.1/ with --cacert therefore fails with
# exit 60 ("no alternative certificate subject name matches") even on a healthy
# edge, so the probe below asks for this name and pins it to loopback with
# --resolve. That still proves the local container without depending on how the
# host routes its own address, and it proves the certificate rather than
# skipping verification with -k.
LAN_HOST="${LAN_HOST:-192.168.15.164}"

PROBE_ATTEMPTS="${PROBE_ATTEMPTS:-20}"
PROBE_INTERVAL_SECONDS="${PROBE_INTERVAL_SECONDS:-2}"

DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) awk 'NR > 1 { if ($0 !~ /^#/) exit; sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) printf 'unknown argument: %s\n' "$arg" >&2; exit 2 ;;
  esac
done

RED=$(tput setaf 1 2>/dev/null || true)
GREEN=$(tput setaf 2 2>/dev/null || true)
YELLOW=$(tput setaf 3 2>/dev/null || true)
RESET=$(tput sgr0 2>/dev/null || true)

log()  { printf '%s\n' "  $*"; }
ok()   { printf '%s\n' "  ${GREEN}✓${RESET} $*"; }
warn() { printf '%s\n' "  ${YELLOW}!${RESET} $*" >&2; }
die()  { printf '%s\n' "  ${RED}✗${RESET} $*" >&2; exit 1; }

# True when the source file and the copy on the host already have the same
# bytes. Read-only, so the dry run can use it to say what would really change.
unchanged() {
  local src="$1" dst="$2"
  [[ -f "$dst" ]] && cmp -s "$src" "$dst"
}

plan() {
  local src="$1" dst="$2" verb="copy"
  unchanged "$src" "$dst" && verb="same"
  printf '  %-4s %s -> %s\n' "$verb" "${src#"$REPO_ROOT"/}" "$dst"
}

REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CONF_SRC="$SCRIPT_DIR/lan-tls.nginx.conf"
COMPOSE_SRC="$SCRIPT_DIR/lan-tls.compose.yml"

[[ -f "$CONF_SRC" ]]    || die "missing $CONF_SRC (run this from the repository checkout)"
[[ -f "$COMPOSE_SRC" ]] || die "missing $COMPOSE_SRC (run this from the repository checkout)"

if (( DRY_RUN )); then
  printf '\n%s\n' "LAN TLS edge — dry run, nothing will be changed"
  printf '\n%s\n' "plan:"
  plan "$CONF_SRC" "$CONF_DIR/lan-tls.nginx.conf"
  plan "$COMPOSE_SRC" "$CONF_DIR/lan-tls.compose.yml"
  printf '  %-4s %s -> %s (mode 700)\n' "mkdir" "$CONF_DIR" "$CONF_DIR"
  printf '  %-4s %s (mode 700, created only if absent)\n' "mkdir" "$CERT_DIR"
  printf '  %-4s %s\n' "test" "nginx -t in a throwaway $NGINX_IMAGE on network $NETWORK"
  printf '  %-4s COMPOSE_PROJECT_NAME=%s docker compose -f %s up -d\n' "up" "$COMPOSE_PROJECT" "$CONF_DIR/lan-tls.compose.yml"
  printf '  %-4s https://%s/ via 127.0.0.1:443, --cacert %s\n' "probe" "$LAN_HOST" "$CERT_DIR/plant-root.crt"
  printf '\n%s\n' "Requires (not printed above because this run checks nothing):"
  printf '  %s\n' "certificates already in $CERT_DIR: lan.crt, lan.key, plant-root.crt"
  printf '  %s\n' "docker, the docker compose plugin, and the external network '$NETWORK'"
  printf '\n%s\n' "Certificates are never created, copied or deleted by this script."
  printf '%s\n\n' "Nothing was changed."
  exit 0
fi

(( EUID == 0 )) || die "must run as root (it writes $CONF_DIR and starts a container)"

command -v docker >/dev/null 2>&1 || die "docker is not installed"
docker compose version >/dev/null 2>&1 || die "the docker compose plugin is not available"

# Refuse before touching anything if the certificates are not already installed.
# The edge cannot serve without them, and this script must not be the thing that
# puts one there.
for f in lan.crt lan.key plant-root.crt; do
  [[ -f "$CERT_DIR/$f" ]] || die "missing $CERT_DIR/$f — certificates are installed by hand, see docs/deployment.md"
done

# 700: the directory holds a private key one level down, and the compose file
# mounts it read-only into the edge container. Not group- or world-readable.
mkdir -p "$CONF_DIR"
chmod 700 "$CONF_DIR"
mkdir -p "$CERT_DIR"
chmod 700 "$CERT_DIR"

# install(1) writes a new file and renames it into place, so a reader (nginx, or
# compose) never sees a half-written file; and mode 0644 keeps the text files
# readable while tls/ stays 700. Neither file contains a secret.
log "installing the edge's files into $CONF_DIR"
install -m 0644 "$CONF_SRC" "$CONF_DIR/lan-tls.nginx.conf"
install -m 0644 "$COMPOSE_SRC" "$CONF_DIR/lan-tls.compose.yml"
ok "lan-tls.nginx.conf and lan-tls.compose.yml are in place"

# Prove the configuration loads BEFORE starting anything. A throwaway container,
# the same image the edge runs, the same two mounts, the same network: if the
# certificate paths, the directives or the resolver are wrong, this fails here
# and the running edge is untouched.
#
# --rm, so the check leaves nothing behind but the image. The conf is mounted as
# conf.d/default.conf because nginx.conf includes conf.d/*.conf; the repository
# file is already the `server { … }` body that belongs there.
log "testing the configuration with nginx -t"
docker run --rm \
  --network "$NETWORK" \
  -v "$CONF_DIR/lan-tls.nginx.conf:/etc/nginx/conf.d/default.conf:ro" \
  -v "$CERT_DIR:/etc/nginx/tls:ro" \
  "$NGINX_IMAGE" nginx -t \
  || die "nginx -t rejected the configuration; nothing was restarted"
ok "configuration is valid"

# up -d is idempotent: same config, same image, nothing restarted. Note what it
# does NOT do — a new certificate file on disk does not change the compose
# config, so `up -d` will not restart a running edge to pick it up. Renewal is
# `docker restart platform-edge-lan` after copying the new leaf
# (docs/deployment.md, "Renewing the leaf").
log "starting platform-edge-lan"
COMPOSE_PROJECT_NAME="$COMPOSE_PROJECT" \
  docker compose -f "$CONF_DIR/lan-tls.compose.yml" up -d
ok "platform-edge-lan is up"

# The edge answers 200, with the plant root as the ONLY trust anchor — no -k.
# This is the check the plant tablet's browser makes, minus the camera.
log "probing https://$LAN_HOST/"
attempt=1
code=""
while (( attempt <= PROBE_ATTEMPTS )); do
  code=$(curl -sS --max-time 5 \
    --cacert "$CERT_DIR/plant-root.crt" \
    --resolve "$LAN_HOST:443:127.0.0.1" \
    -o /dev/null -w '%{http_code}' \
    "https://$LAN_HOST/" 2>/dev/null || true)
  [[ "$code" == "200" ]] && break
  sleep "$PROBE_INTERVAL_SECONDS"
  attempt=$((attempt + 1))
done

if [[ "$code" != "200" ]]; then
  warn "the edge did not answer 200 (last: ${code:-no response}) after $((PROBE_ATTEMPTS * PROBE_INTERVAL_SECONDS))s"
  warn "the container's last log lines:"
  docker logs --tail 20 platform-edge-lan 2>&1 | sed 's/^/    /' || true
  die "https://$LAN_HOST/ is not serving; the :80 edge and the application were not touched"
fi

ok "https://$LAN_HOST/ answered 200 with $CERT_DIR/plant-root.crt as the trust anchor"
printf '\n%s\n' "Done. A device that trusts the plant root can scan from https://$LAN_HOST."
