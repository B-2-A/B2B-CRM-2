# Field Sales CRM

Multi-tenant SaaS CRM with AI-assisted discovery of new prospects for field sales teams.

**Status: Phase 1 (foundation) approved and pushed; Phase 2 (CRM core) code complete and awaiting owner review, not yet committed.** The full local API suite (6 suites, 103 tests) passed on 2026-12-12; CI has not yet run on the Phase 2 code. Nothing here is production-ready. See [docs/status-register.md](docs/status-register.md) for the honest per-feature status.

## What exists today

- `apps/api`: NestJS 11 API with authentication (Argon2id, JWT, refresh rotation, lockout, TOTP MFA), role-based access control, member management, an audit log, and the CRM core: customers (full fields, tags, location, duplicate detection, optimistic locking), contacts, activities, follow-up tasks, search, and CSV/XLSX import and export (see [ADR 0004](docs/adr/0004-crm-core-import-export-security.md)).
- `db/`: plain SQL migrations and a small migration runner. Tenant isolation is enforced in PostgreSQL with row-level security.
- `docs/adr/`: architecture decisions. `docs/status-register.md`: feature status.
- `.github/workflows/ci.yml`: CI (typecheck, migrate, test).

Not started: mobile app, web admin, discovery engine, planner, AI assistant, billing.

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
db/              SQL migrations and runner
docs/adr/        Architecture decision records
docs/            Status register
.github/         CI workflow
```

## Legal and compliance

No legal or regulatory compliance (including data-protection law) is claimed. Legal review is required before handling real customer data.
