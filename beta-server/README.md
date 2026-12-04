# Vaani Cloud beta API

The Mac beta uses username/password accounts and short-lived bearer sessions. The API keeps provider credentials server-side, applies rate and daily quotas, and stores account and request metadata in SQLite. Audio and transcripts are handled in memory.

## Run

1. Copy `.env.example` to an untracked `.env`. Generate the session secret with `openssl rand -hex 32` and configure a dedicated `SARVAM_API_KEY`.
2. Run `docker compose up -d --build`. The API is published only on `127.0.0.1:8080`.
3. Verify `GET /healthz` locally. Use an HTTPS reverse proxy for external access and enable WebSocket upgrades on `/v1/realtime`. The public Mac beta runs behind Caddy on a single Hostinger VPS.

## API contract

| Route | Purpose |
| --- | --- |
| `GET /healthz` | Service health |
| `POST /v1/accounts` | Create an account and return a bearer token |
| `POST /v1/auth/session` | Sign in and return a bearer token |
| `GET /v1/usage` | Return the signed-in account’s daily UTC usage |
| `POST /v1/transcriptions?mode=gujarati` | Authenticated multipart WAV upload using the `file` field |
| `GET /v1/realtime?mode=gujarati` | Authenticated WebSocket upgrade for live dictation |
| `POST /v1/beta/session` | Legacy iOS invite exchange, available only when invite hashes are configured |

The supported modes are `gujarati`, `gujlish`, `hindi`, `hinglish`, and `english`. The service is a single-instance portfolio beta with limited capacity. The REST route enforces a payload-size limit.

Back up the Compose data volume with restricted access. It contains account and usage data. Rotating the session signing secret invalidates existing sessions.

## Mac account access and usage

The Mac client uses `POST /v1/accounts` to create a username/password account, `POST /v1/auth/session` to sign in, and authenticated `GET /v1/usage` to fetch its own UTC daily usage. Serve these routes over HTTPS. The database stores salted scrypt password hashes. The iOS beta session endpoint continues to work for configured legacy invites.

`DAILY_TRANSCRIPT_LIMIT` is the per-account daily quota. `CLOUD_DAILY_REQUEST_LIMIT` caps REST submissions and live connections across all accounts, including failed upstream attempts. The app dashboard reports counted requests, and the operator can check aggregate usage on the VPS:

```sh
docker compose exec -T api node --input-type=module -e '
import { DatabaseSync } from "node:sqlite";
const db = new DatabaseSync("/var/lib/vaani/vaani-beta.sqlite", { readOnly: true });
console.log(JSON.stringify({
  accounts: db.prepare("SELECT count(*) AS total FROM accounts").get().total,
  dailyRequests: db.prepare("SELECT day, count FROM daily_cloud_requests ORDER BY day DESC LIMIT 14").all()
}, null, 2));
'
```
