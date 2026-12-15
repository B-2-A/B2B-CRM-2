# Field Sales CRM

Multi-tenant SaaS CRM with AI-assisted discovery of new prospects for field sales teams.

**Status: Phases 1 and 2 are approved, pushed and CI-green. Phase 3 (Flutter field-sales app, Android) is code complete through milestone M7 and awaiting owner review; it is not yet committed.** API suite: 6 suites, 109 tests; mobile suite: 256 tests; both passed locally on 2026-12-15. Nothing here is production-ready. See [docs/status-register.md](docs/status-register.md) for the honest per-feature status and [docs/mobile-test-report.md](docs/mobile-test-report.md) for the mobile test report.

## What exists today

- `apps/api`: NestJS 11 API with authentication (Argon2id, JWT, refresh rotation, lockout, TOTP MFA), role-based access control, member management, an audit log, and the CRM core: customers (full fields, tags, location, duplicate detection, optimistic locking), contacts, activities, follow-up tasks, search, and CSV/XLSX import and export (see [ADR 0004](docs/adr/0004-crm-core-import-export-security.md)).
- `apps/mobile`: Flutter field-sales app for Android (English and Arabic, RTL): sign in with MFA, customers list and search with an offline read cache, customer detail, contacts, activity logging, tasks, and an offline queue for new contacts, activities and tasks. See [ADR 0005](docs/adr/0005-mobile-app-and-offline-model.md).
- `db/`: plain SQL migrations and a small migration runner. Tenant isolation is enforced in PostgreSQL with row-level security.
- `docs/adr/`: architecture decisions. `docs/status-register.md`: feature status.
- `.github/workflows/ci.yml`: CI (typecheck, migrate, test).

Not started: iOS app, web admin, discovery engine, planner, AI assistant, billing.

## Requirements

- Node.js 24 LTS or newer (developed on 26.15)
- pnpm 10 (version pinned in `package.json`)
- Docker Desktop (PostgreSQL + PostGIS and Redis run in containers)
- Git

## Getting started (Windows PowerShell)

1. Copy the environment template and fill in values. Generate your own secrets; never commit `.env`.
```powershell
Copy-Item .env.example .env
```
   `JWT_ACCESS_SECRET` must be at least 32 characters. `FIELD_ENCRYPTION_KEY` must be 32 random bytes, base64 encoded. Generate both with:
```powershell
node -e "const c=require('crypto');console.log(c.randomBytes(48).toString('hex'));console.log(c.randomBytes(32).toString('base64'))"
```

2. Install dependencies and start the databases:
```powershell
pnpm install
docker compose up -d --wait
```

3. Apply migrations to the development and test databases:
```powershell
pnpm db:migrate
pnpm db:migrate:test
```

4. Run the checks and tests:
```powershell
pnpm --filter "@crm/api" typecheck
pnpm --filter "@crm/api" test
```

5. Start the API (Swagger UI at `/docs` outside production):
```powershell
pnpm --filter "@crm/api" start:dev
```

## Mobile app (Android)

Requires Flutter 3.50.3, the Android SDK and an emulator or phone. The API must be running (`pnpm --filter "@crm/api" start:dev`, port 3001).
```powershell
cd apps/mobile
flutter pub get
flutter analyze
flutter test
flutter run
```
Debug builds reach the host machine's API from the Android emulator at `http://10.0.2.2:3001`; release builds require an https URL passed with `--dart-define=API_BASE_URL=https://...` and refuse to start otherwise. The release APK is currently signed with the debug key (a real keystore is a go-live task, never to be committed). `test_live/` holds an opt-in test against a running API with short-lived tokens; see the header of the file.

## Import and export

- Template: `GET /v1/customers/import/template?format=csv|xlsx`.
- Import: send the file as the **raw request body** to `POST /v1/customers/import/preview?filename=customers.csv` (`.csv` or `.xlsx`, max 5 MB, 5,000 rows), review the result, then `POST /v1/customers/import/{job_id}/commit`.
- Export: `GET /v1/customers/export?format=csv|xlsx` (admin and manager only; reps have no import/export). Cells that could be read as spreadsheet formulas are prefixed with `'`.

## Security model in brief

- Every tenant-owned table has a `tenant_id`, with PostgreSQL row-level security enabled and forced. The application connects as a role that cannot bypass it.
- The tenant is taken from the verified token plus a database lookup, never from client input.
- The audit log is append-only and hash-chained.
- Details and known gaps: [ADR 0002](docs/adr/0002-rls-multi-tenancy.md).

## Layout

```
apps/api/        NestJS API and tests (apps/api/test)
apps/mobile/     Flutter app (lib/, test/, test_live/)
db/              SQL migrations and runner
docs/adr/        Architecture decision records
docs/            Status register, mobile test report
.github/         CI workflow
```

## Legal and compliance

No legal or regulatory compliance (including data-protection law) is claimed. Legal review is required before handling real customer data.
