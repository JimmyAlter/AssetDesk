# AssetDesk

[![CI](https://github.com/JimmyAlter/AssetDesk/actions/workflows/ci.yml/badge.svg)](https://github.com/JimmyAlter/AssetDesk/actions/workflows/ci.yml)

A small IT service desk and asset inventory. People raise tickets, managers assign them, technicians move them from open to resolved, and a dashboard summarises the queue and device health. React frontend, Express + SQLite API, JWT auth with role-based access enforced on the server.

**Live demo:** [assetdesk-demo.vercel.app](https://assetdesk-demo.vercel.app). The API runs on Render's free tier, so the first request after it has been idle takes around 20 seconds; the app shows a "waking up the server" notice meanwhile.

| Role | Email | Password |
|---|---|---|
| Admin | `demo@assetdesk.dev` | `demo123` |
| Support Lead | `lead@assetdesk.dev` | `demo123` |
| Field Tech | `field@assetdesk.dev` | `demo123` |

The sign-in page has one-click buttons for each role. Demo data is shared by everyone using the demo and resets to the seed whenever the API restarts or is redeployed.

| Overview | Ticket detail |
|---|---|
| ![Overview dashboard](docs/screenshots/overview.png) | ![Ticket detail with status actions and assignment](docs/screenshots/ticket-detail.png) |
| **Workforce (managers only)** | **Sign in** |
| ![People directory](docs/screenshots/workforce.png) | ![Sign-in page with demo roles](docs/screenshots/login.png) |

Screenshots are taken from the current code running locally against the seed data.

## Features

- Email and password sign-in (bcrypt hashes, 8-hour HS256 JWT, rate-limited login)
- Tickets with title, priority and description; the requester is taken from the token
- Ticket lifecycle `open → in_progress → resolved`, with "back to queue" and reopen, and a `resolved_at` timestamp
- Assignment to any user, by Admins and Support Leads
- Tickets can be linked to an asset when they are raised, and relinked later by a manager
- Asset inventory with health states, filled in automatically by a PowerShell check-in agent on Windows machines, and a people directory
- Dashboard counts: assets, open tickets (open or in progress), tickets resolved in the last 7 days, and unresolved high-priority tickets
- Search, filters and pagination on every list

## Roles and permissions

Roles are checked by the API on every request (`requireRole` middleware and per-ticket checks in `backend/src/server.js`). The UI hides controls a role can't use, but it is not what enforces the rules. The user's role is re-read from the database on each request, so a role change applies straight away.

| Action | Admin | Support Lead | Field Tech |
|---|:---:|:---:|:---:|
| View dashboard counts (organisation-wide) | ✓ | ✓ | ✓ |
| View assets | ✓ | ✓ | ✓ |
| Create a ticket | ✓ | ✓ | ✓ |
| List tickets | all | all | assigned to them or raised by them |
| Start, resolve or return a ticket to the queue | any ticket | any ticket | only tickets assigned to them |
| Reopen a resolved ticket | ✓ | ✓ | ✗ (403) |
| Assign or unassign a ticket | ✓ | ✓ | ✗ (403) |
| Change the asset linked to a ticket | ✓ | ✓ | only tickets assigned to them |
| View the people directory (`GET /api/users`) | ✓ | ✓ | ✗ (403) |

Field Techs get `404` for tickets they cannot see, and `403` when they try to change a ticket they can see but is not assigned to them.

### Ticket states

```text
open ──start──► in_progress ──resolve──► resolved
  ▲                 │                        │
  └──back to queue──┘                        │
  ▲                                          │
  └──────────── reopen (managers only) ──────┘
```

Any other transition returns `409 Conflict`. Resolving sets `resolved_at`; reopening clears it.

## Architecture

```text
React 19 + Vite (Vercel)  ──HTTPS/JSON──►  Express API (Render)  ──►  SQLite (better-sqlite3)
```

```text
agent/
  Send-AssetCheckin.ps1       CIM inventory → POST /api/assets/checkin
  Install-AssetCheckinTask.ps1  Scheduled Task as SYSTEM
backend/
  scripts/backup.js  online SQLite backup with rotation
  src/server.js    Express app: auth, requireRole, routes, error handling
  src/roles.js     Role names and the ticket state machine
  src/db.js        Schema, migration from the old schema, demo seed
  test/            node:test suites (API, RBAC, lifecycle, hardening, migration)
frontend/
  src/api.js       fetch wrapper (auth header, error messages)
  src/permissions.js  UI mirror of the role rules
  src/components/  Dashboard, Tickets, TicketDetail, Assets, Users, Login
  e2e/             Playwright smoke tests (real API + app)
```

Tickets store `requester_id` and `assignee_id` as user ids. Databases created by earlier versions (names stored as text) are migrated in place on startup.

## API

All routes except health, login and check-in need `Authorization: Bearer <token>`. Errors are JSON: `{ "error": "message" }`.

| Method | Path | Who | Notes |
|---|---|---|---|
| GET | `/api/health` | public | `{ status: "ok" }` |
| POST | `/api/auth/login` | public | `{ email, password }` → `{ token, user }`; 20 attempts/min per client |
| GET | `/api/me` | any role | the signed-in user |
| GET | `/api/summary` | any role | dashboard counts |
| GET | `/api/tickets` | any role | scoped for Field Techs, see above |
| POST | `/api/tickets` | any role | `{ title, priority?, description?, assetId? }` |
| PATCH | `/api/tickets/:id` | see table | `{ status?, assigneeId?, assetId? }` (ids, or `null` to clear) |
| GET | `/api/assets` | any role | |
| POST | `/api/assets/checkin` | agent | `X-Agent-Token: <AGENT_TOKEN>`; inventory JSON, see below. `201` new asset, `200` updated, `503` if `AGENT_TOKEN` is unset |
| GET | `/api/users` | Admin, Support Lead | never includes password hashes |

## Running it locally

Requires Node.js 22 or later.

```bash
cd backend
cp .env.example .env
npm ci
npm start            # http://localhost:4000, creates and seeds the database on first run

cd ../frontend
npm ci
npm run dev          # http://localhost:5173
```

The frontend calls `VITE_API_URL`, defaulting to `http://localhost:4000`. Backend settings are documented in [`backend/.env.example`](backend/.env.example). To start from a clean seed, delete `backend/data/assetdesk.db`.

## Windows check-in agent

[`agent/Send-AssetCheckin.ps1`](agent/Send-AssetCheckin.ps1) reads the machine's inventory with CIM (`Win32_ComputerSystem`, `Win32_BIOS`, `Win32_OperatingSystem`, `Win32_Processor`, `Win32_SystemEnclosure`, `Win32_LogicalDisk`, `Win32_NetworkAdapterConfiguration`) and posts it to `/api/assets/checkin`. It runs on Windows PowerShell 5.1 and PowerShell 7 and needs no modules.

The API matches machines by BIOS serial number, or by hostname when the serial is a vendor placeholder such as `To be filled by O.E.M.`. A new machine becomes an asset tagged with its hostname; later check-ins update the hardware fields, the signed-in user and `last_seen`.

```json
{
  "hostname": "WS-0042", "serial": "PF3XYZ12", "manufacturer": "LENOVO", "model": "21AH00BSUS",
  "type": "Laptop", "os": "Microsoft Windows 11 Pro 10.0.22631", "cpu": "12th Gen Intel(R) Core(TM) i5-1245U",
  "ramGb": 15.7, "disks": [{ "name": "C:", "sizeGb": 476.3, "freeGb": 210.1 }],
  "loggedInUser": "CORP\\jdoe", "ipAddresses": ["10.0.4.17"], "macAddresses": ["8C-16-45-AA-BB-CC"],
  "location": "HQ"
}
```

Only `hostname` is required. The agent authenticates with a shared secret, not a user account:

1. Set `AGENT_TOKEN` on the API to a long random value (`openssl rand -hex 32`). Without it the endpoint answers `503`.
2. Try it by hand: `.\agent\Send-AssetCheckin.ps1 -DryRun` prints the JSON; `.\agent\Send-AssetCheckin.ps1 -ApiUrl https://your-api -Token <AGENT_TOKEN>` sends it. A sleeping Render instance is retried for you.
3. Schedule it from an elevated PowerShell:

   ```powershell
   .\agent\Install-AssetCheckinTask.ps1 -ApiUrl https://your-api -Token <AGENT_TOKEN> -Location HQ -EveryHours 4
   Start-ScheduledTask -TaskName 'AssetDesk Check-in'   # first run now
   ```

   This copies the agent to `%ProgramData%\AssetDesk`, writes the token to `agent-token.txt` readable only by SYSTEM and Administrators, and registers the task **AssetDesk Check-in** to run as SYSTEM two minutes after startup and every 4 hours, only when the network is up. `-Uninstall` removes both. To roll it out to many machines, run the same command from a GPO startup script or Intune.

   Prefer doing it by hand? In Task Scheduler create a task that runs as `SYSTEM` with the action `powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "C:\ProgramData\AssetDesk\Send-AssetCheckin.ps1" -ApiUrl https://your-api`, and put the token in `C:\ProgramData\AssetDesk\agent-token.txt`.

## Self-hosting with Docker

```bash
export JWT_SECRET=$(openssl rand -hex 32) AGENT_TOKEN=$(openssl rand -hex 32)
docker compose up -d --build                 # app on http://localhost:8080, API on :4000
docker compose --profile backup up -d        # also back up the database every day to ./backups
```

The SQLite file lives on the `assetdesk-data` volume, so it survives restarts and rebuilds. For another host, set `PUBLIC_APP_URL` (allowed CORS origin) and `PUBLIC_API_URL` (baked into the frontend build), and put a TLS proxy in front.

### Backups

`npm run backup --prefix backend [-- <dir>]` copies the database with SQLite's online backup API, so it is safe while the API is running. It checks the copy with `PRAGMA integrity_check` and keeps the newest `BACKUP_KEEP` (default 14) files in `BACKUP_DIR` (default `backend/backups`). In Docker, run it once with `docker compose exec backend node scripts/backup.js`. To restore, stop the API and put a backup in place of `DB_PATH`.

## Tests and CI

```bash
cd backend && npm test      # 46 node:test cases against a throwaway SQLite file
cd frontend && npm test     # 16 Vitest cases
cd frontend && npx playwright install chromium && npm run test:e2e   # 3 Playwright tests; starts the API and the app itself
```

The backend suites cover:

- every data route returning 401 without a valid bearer token (missing, wrong scheme, forged, wrong algorithm, `alg: none`, deleted user)
- 403 for every role-gated action, and Field Techs only seeing their own tickets
- the ticket state machine, `resolved_at` and the "resolved this week" count
- login input type checks and identical errors for unknown email and wrong password
- JSON 404, malformed JSON (400), oversized bodies (413), generic 500s, CORS rejection (403) and localhost only outside production
- per-client rate limiting behind a trusted proxy, and that `X-Forwarded-For` is ignored without one
- migration of databases created with the old schema
- linking tickets to assets, and rejecting ids that don't exist
- agent check-in: token required, create then update by serial, placeholder serials, input validation
- the backup script copying a live WAL database and pruning old copies

The Vitest suites cover the API client (including a regression test for the header merge bug that broke ticket creation), the permission helpers, the ticket-list merge used while data is loading, and the "waking up the server" check.

The Playwright smoke tests start the real API on a throwaway database and the Vite dev server, then check in Chromium: creating a ticket linked to an asset, assigning and resolving it as Admin; that a Field Tech sees only their tickets and no people directory; and that at 375px the nav fits on one row, the role is visible and Sign out works.

GitHub Actions runs the backend tests on Node 22 and 24 (Linux) and Node 22 (Windows), the frontend lint, unit tests and build, and the Playwright suite on every push and pull request. Dependabot checks npm and Actions dependencies weekly, grouping minor and patch updates; majors that need a manual migration (Express, bcryptjs, React) are ignored, and better-sqlite3 stays on 12.x because 13 has no prebuilt Windows binary. A Windows job checks that the backend installs without build tools.

## Security notes

- Passwords are bcrypt hashes. Login compares against a dummy hash when the email is unknown, and returns the same error either way.
- JWTs are signed and verified with HS256 only, and must be sent with the `Bearer` scheme. With `NODE_ENV=production` the server exits at startup if `JWT_SECRET` is missing or still the development default.
- All queries are prepared statements with `?` placeholders.
- `helmet` sets security headers. JSON bodies are capped at 200 KB.
- CORS allows the origins in `CORS_ORIGIN`; `http://localhost` and `http://127.0.0.1` are allowed only outside production.
- The check-in endpoint takes a separate `AGENT_TOKEN` (compared in constant time), is off when it is unset, is rate limited and validates every field; agents never get a user session.
- `TRUST_PROXY` (default `1` in production) makes the login rate limit apply per client behind Render's proxy.
- Unexpected errors return `{ "error": "Internal server error" }` without stack traces.

See [SECURITY.md](SECURITY.md) for how to report a vulnerability.

## Deployment

`render.yaml` defines the API as a Render free web service. Free services have no persistent disk, so the SQLite file lives on the instance's ephemeral filesystem: it is created and seeded on startup and **reset on every redeploy or restart**, which is fine for a demo. The frontend is a static Vite build on Vercel with `VITE_API_URL` pointing at the API.

## Limitations

- SQLite on one instance. For real traffic or more than one instance, move to PostgreSQL; the data layer is in `backend/src/db.js`.
- No user management UI or self-service sign-up; users come from the seed.
- No ticket comments, status history or audit trail.
- The JWT lives in `localStorage`, and there is no refresh token or server-side revocation list (a deleted user's token stops working because the user is looked up on every request).
- The Assets view doesn't show the agent's hardware details yet (they are in `GET /api/assets`).
- The rate limiter's store is in memory, so limits reset on restart and are not shared between instances.

## License

MIT. See [LICENSE](LICENSE).
