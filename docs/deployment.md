# Deployment notes

How a push reaches the plant — the self-hosted runner, `deploy/`, migrations
before containers, automatic rollback — is described in the
[README's Deployment section](../README.md#deployment). This file holds what a
reader goes looking for *after* that: behaviour that differs between the browser
a Screen is developed in and the browser on the floor.

## The camera needs a secure context

`AppCameraScan` opens a real camera through the browser's media-capture API, and
a browser grants that only to a **secure context**: an `https://` page,
`localhost`, or a `file://` document. The shop's own LAN address
`http://192.168.15.164` is none of those. Chromium does not merely refuse the
camera there — it removes `navigator.mediaDevices` from the page entirely, so
`mobile_scanner` reports the same `unsupported` it reports for a browser too old
to have the API, and the dialog used to blame the browser. Nothing in the client
can lift that; it is the address, not the machine. To scan a code with a camera,
open `https://192.168.15.164` from a device that trusts the plant root CA (the
LAN edge serves the same app over TLS), or
`https://relats-lean-platform.digitalciapp.com` from anywhere; on the plain-`http`
LAN address, type the code or use the shop-floor reader. The dialog now names the
case that actually holds, by asking `window.isSecureContext` and
`navigator.mediaDevices` before it builds a scanner at all
(`frontend/lib/platform/camera_availability.dart`).

## The plant host runs two edges

CT102 (`192.168.15.164`) serves the same application through two front doors, and
the difference between them is deliberate:

| Port | Who reaches it | TLS | `/api` goes to | everything else goes to |
| --- | --- | --- | --- | --- |
| `80` | Cloudflare Tunnel (the public hostname), CT103's server-to-server calls, the floor's Windows 7 / Chrome 97 machines | no | `backend:8000` | `frontend:8080` |
| `443` | LAN devices that need a secure context — the tablets that scan with the camera | yes, issued by the plant root CA | `backend:8000` | `frontend:8080` |

`:80` is the edge that was there first — the `platform-edge` container, which
runs `dev/edge.nginx.conf` (that file's header says so, and the copy on CT102 is
production). **It is never redirected to `:443` and never sends HSTS.** CT103
calls `http://192.168.15.164/api/auth/login` server-to-server, and the floor's
Windows 7 / Chrome 97 machines use the same plain address; a redirect on `:80`
breaks both, and nothing about the camera is worth that. Give a device TLS by
placing the plant root on the device and pointing it at `https://` — never by
changing what `:80` does.

`443` is `platform-edge-lan`, a second edge container in its own Compose project
(publishing only `443:443`). It splits the same two paths and sets
`X-Client-IP` and `X-Forwarded-For` to the calling address itself, one value in
both, so `backend/src/platform/client-address.js` believes it: the peer is this
container, inside `CLIENT_TRUSTED_PROXIES`, and the last `X-Forwarded-For` entry
agrees with `X-Client-IP`. Everything arriving on `:443` is a direct LAN caller —
the tunnel's ingress points at `:80` — so `$remote_addr` is the caller, and no
`geo` classification is needed there.

### The edge's files, and how they reach the host

Two text files define `platform-edge-lan`, and both are versioned here:

- `deploy/lan-tls/lan-tls.nginx.conf`
- `deploy/lan-tls/lan-tls.compose.yml`

`deploy/lan-tls/install.sh` is the only path they take to the host, and the step
that installs them runs **on CT102 itself** — not on a workstation, not on the
Hermes host. It drives `docker` and the `nginx -t` container, and the Compose
project and the `platform` network it joins exist only there.

```bash
# Step 1 — on any machine with the repository checked out, from the repo root.
ssh root@192.168.15.164 'mkdir -p /opt/lan-tls-src'
scp -rp deploy/lan-tls/. root@192.168.15.164:/opt/lan-tls-src/

# Step 2 — on CT102, as root, from any directory: the script finds its own two
# files beside itself. Keep the sudo on both lines — /etc/platform-lan-tls is
# `700` and root-owned, so only root can see what is already installed.
sudo /opt/lan-tls-src/install.sh            # copy, nginx -t, up -d, probe
sudo /opt/lan-tls-src/install.sh --dry-run  # print the plan, change nothing
```

`/opt/lan-tls-src` and not a path under `/opt/lean-platform`: the Release's
deploy job runs `deploy/deploy.sh` from its own checkout under
`/opt/actions-runner/_work/`, which the runner wipes between runs, and it copies
nothing into `/opt/lean-platform/deploy/`. The `compose.yml` and `deploy.sh`
left in that directory are a hand copy from an earlier scheme — the
`compose.yml` there no longer matches the one in this repository — so a deploy
does not refresh them and anything placed beside them is only as current as the
last person who copied it. Step 1 is what updates `/opt/lan-tls-src` after the
two files change here; re-run it, then step 2. Both lines are safe to re-run:
`deploy/lan-tls/.` copies the directory's *contents* into `/opt/lan-tls-src`,
not the directory itself, so a second run overwrites the three files in place
instead of nesting a second `lan-tls/` one level down, and `mkdir -p` is what
makes the first run work on a host that was never staged.

It copies them into `/etc/platform-lan-tls/`, makes that directory `700` and
creates `/etc/platform-lan-tls/tls/` (`700`) if it is missing, proves the
configuration with `nginx -t` in a throwaway `nginx:1.27-alpine` container on the
`platform` network with the same two mounts, brings the Compose project up, and
finally probes the edge, failing unless it answers `200`.

The probe asks for `https://192.168.15.164/` and pins that name to
`127.0.0.1:443` with `--resolve`. The leaf carries
`SAN=IP:192.168.15.164,DNS:lean-platform` and nothing else, and curl matches the
requested host against that list, so a literal `https://127.0.0.1/` fails
verification with exit 60 even when the edge is perfectly healthy.

`/etc` and not `/opt/lean-platform` because the application tree is not kept on
the host between deploys — the Release runs `deploy/deploy.sh` from a runner
workspace it re-creates, and `/opt/lean-platform/deploy/` is only ever a hand
copy — while the Compose file mounts its own directory, so the files it mounts
cannot live somewhere a rewrite can take them.

**The installer never creates, copies or deletes a certificate or key.** It
refuses to run when one of the three files below is missing, so a typo cannot
bring up an edge with no certificate behind it. No copy of `deploy/lan-tls/` —
in the repository, on a workstation, at `/opt/lan-tls-src` — carries a
certificate either: the certificates exist only in `/etc/platform-lan-tls/tls/`
(next section), put there by hand from the root key.

### Where the certificates live

On CT102, in `/etc/platform-lan-tls/tls/` — directory `700`, key `600`:

| File | What it is |
| --- | --- |
| `lan.crt` | the leaf: `CN=192.168.15.164`, `SAN=IP:192.168.15.164,DNS:lean-platform`, `EKU=serverAuth`, issued for 397 days |
| `lan.key` | the leaf's private key |
| `plant-root.crt` | the public root certificate — the only thing a tablet trusts |

The material they are issued from, including the **root's private key**, lives on
the Hermes host in `/root/.hermes/security/lan-tls/`:

| File | What it is |
| --- | --- |
| `plant-root.key` | the root CA's private key, `0600` — never copied to CT102, never mounted into a container |
| `plant-root.crt` | the root certificate, the same bytes installed on the tablets |
| `lan.ext` | the X.509 extensions every leaf is issued with (SAN, key usage, EKU) |

The root key is what makes every tablet's trust worth something: whoever holds it
can issue a certificate for any name those tablets trust. CT102 receives a leaf
and the public root, never the key.

### Renewing the leaf

The leaf is issued for 397 days. Renewal does not change the root, so **no tablet
has to be touched** — the root that devices already trust signs the new leaf just
as it signed the old one.

On the Hermes host:

```bash
cd /root/.hermes/security/lan-tls

# A new key and CSR. The subject stays CN=192.168.15.164; lan.ext carries the
# SAN, key usage and EKU the leaf must keep. Those are what curl and the tablets
# check, so do not retype them by hand.
openssl req -new -newkey rsa:2048 -nodes -keyout lan.key -out lan.csr \
  -subj "/CN=192.168.15.164"

# Sign it with the root.
openssl x509 -req -in lan.csr -CA plant-root.crt -CAkey plant-root.key \
  -CAcreateserial -days 397 -sha256 -extfile lan.ext -out lan.crt
```

Copy the new leaf and key to the host, then restart the container. A restart is
required: nginx reads its certificate once at startup, and `docker compose up -d`
will not restart a container whose Compose file has not changed — so
`install.sh` alone leaves the OLD certificate serving.

```bash
scp lan.crt lan.key root@192.168.15.164:/etc/platform-lan-tls/tls/
ssh root@192.168.15.164 \
  'chmod 600 /etc/platform-lan-tls/tls/lan.key && docker restart platform-edge-lan'
```

Confirm what the host is actually serving, from any machine that can reach it:

```bash
openssl s_client -connect 192.168.15.164:443 \
  -CAfile /root/.hermes/security/lan-tls/plant-root.crt </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -enddate
```

That must print `subject=CN = 192.168.15.164`, `issuer=CN = Relats Plant LAN
Root` and the new end date. The root signs the leaf directly, so the edge serves
no intermediate and `plant-root.crt` is the whole chain.

### Onboarding a tablet

A tablet needs exactly one thing: `plant-root.crt` installed as a **user CA
certificate**. Then `https://192.168.15.164` opens without a warning, and because
that page is a secure context the camera button works. (`http://192.168.15.164`
stays available for everything else, but it can never scan, whatever is
installed.)

The root's SHA-256 fingerprint is the check — compare this against what the
device shows, or against the certificate itself with
`openssl x509 -in plant-root.crt -noout -fingerprint -sha256`:

```
SHA-256  9D:1B:62:4C:5D:55:1B:CA:A0:C4:41:A9:12:7F:D0:8B:5C:75:5F:72:D6:C5:D0:D6:18:87:62:20:92:9E:23:A4
```

1. Get `plant-root.crt` from `/root/.hermes/security/lan-tls/` onto the device —
   USB, email, anything that moves a file.
2. Install it, per platform:
   - **Android** (the plant tablets): Settings → Security → Encryption &
     credentials → Install a certificate → **CA certificate**, then pick
     `plant-root.crt` and accept the warning. Android 11 and later accept a CA
     certificate only through that entry (not "VPN and app user certificate"),
     and some builds offer it only once a screen lock is set.
   - **iOS / iPadOS**: install the profile, then enable full trust for "Relats
     Plant LAN Root" under Settings → General → About → Certificate Trust
     Settings. Skipping that second step is the usual reason the page still
     warns.
   - **Windows**: open the certificate → Install Certificate → Local Machine →
     Place all certificates in "Trusted Root Certification Authorities".
3. Browse `https://192.168.15.164`.

A device that still warns has the root installed but not trusted, or is on the
`http://` address. A second tablet needs the root and nothing else — not the
leaf, not the key, and no re-onboarding when the leaf is renewed.

## The API's database login

The API is meant to connect as `platform_api`, which can read and write rows
but owns nothing and cannot change the schema; migrations run as the owner
(ADR-0072). Migration `1805700000000_api-login-role` creates the role with no
password, so a deployment keeps running as before until it opts in.

Who creates the role depends on the migrating role. Where it may create roles (a
superuser, or CREATEROLE with BYPASSRLS on PostgreSQL 16+: CI and the local
compose stack), the migration does it. Where it may not (the production
cluster), the migration raises `NOTICE: platform_api not created: ...`, grants
nothing, and is recorded as applied. node-pg-migrate does not print server
notices, so the deploy log shows only that `1805700000000_api-login-role` ran;
the check query further down is what tells you the owner step is still pending
(no row). Run this once, as a superuser on the database host,
for example `pct exec <ctid> -- su postgres -c "psql -d <database>"` with the
block on stdin. It is safe to run again.

<!-- platform_api-owner-block:start -->
```sql
DO $$
DECLARE
  owner_role text;
BEGIN
  SELECT tableowner INTO owner_role
  FROM pg_tables
  WHERE schemaname = 'public' AND tablename = 'pgmigrations';
  IF owner_role IS NULL THEN
    RAISE EXCEPTION 'public.pgmigrations not found in %: connect to the Platform database', current_database();
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'platform_api') THEN
    CREATE ROLE platform_api WITH LOGIN BYPASSRLS NOSUPERUSER NOCREATEDB NOCREATEROLE;
  ELSE
    ALTER ROLE platform_api WITH LOGIN BYPASSRLS NOSUPERUSER NOCREATEDB NOCREATEROLE;
  END IF;

  EXECUTE format('GRANT CONNECT ON DATABASE %I TO platform_api', current_database());
  GRANT USAGE ON SCHEMA public TO platform_api;
  GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO platform_api;
  GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA public TO platform_api;
  GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO platform_api;
  EXECUTE format('ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO platform_api', owner_role);
  EXECUTE format('ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public GRANT USAGE, SELECT, UPDATE ON SEQUENCES TO platform_api', owner_role);
  EXECUTE format('ALTER DEFAULT PRIVILEGES FOR ROLE %I IN SCHEMA public GRANT EXECUTE ON FUNCTIONS TO platform_api', owner_role);
END;
$$;
```
<!-- platform_api-owner-block:end -->

Then give the role a password, in the same session:

```sql
ALTER ROLE platform_api WITH PASSWORD '<a new password>';
```

To check it worked:

```sql
select rolname, rolbypassrls, rolsuper from pg_roles where rolname='platform_api';
```

The row should read `platform_api | t | f`.

Then, in the repository's Actions secrets:

1. `MIGRATION_DATABASE_URL`: the current `DATABASE_URL` (the owner).
2. `DATABASE_URL`: the same host and database, as `platform_api`.

The next Release migrates as the owner and starts the API as `platform_api`.
To go back, set `DATABASE_URL` to the owner again and re-run the Release.
`pg_hba.conf` on the database host must admit `platform_api` from the API's
host, the way it admits the owner today.
