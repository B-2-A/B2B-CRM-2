# ADR 0002: Shared schema multi-tenancy enforced by PostgreSQL row-level security

- Status: Accepted
- Date: 2026-12-11

## Context

Tenant isolation is the highest-priority requirement. A bug in application code must not be able to leak one company's data to another.

## Decision

- One database, one schema. Every tenant-owned table has `tenant_id uuid NOT NULL`.
- `ENABLE` and `FORCE ROW LEVEL SECURITY` on every such table, with policies comparing `tenant_id` to `app_tenant()`, which reads the transaction-local setting `app.tenant_id`.
- Two database roles:
  - `crm_owner` (superuser) runs migrations only.
  - `crm_app` is used by the application: not superuser, `NOBYPASSRLS`, owns no tables.
- Context is set per transaction with `set_config(..., true)` (the `SET LOCAL` equivalent), so it works with transaction-mode connection pooling and cannot leak between requests.
- Composite foreign keys `(tenant_id, id)` for roles and memberships, so a row cannot reference another tenant's row.
- `users` is a global identity table (a person may belong to several companies). RLS is enabled with self-only policies; login lookup goes through the `SECURITY DEFINER` function `auth_find_user(email)`.
- `audit_log` is append-only and hash-chained per tenant: a BEFORE INSERT trigger assigns sequence and hash; BEFORE UPDATE/DELETE/TRUNCATE triggers raise an exception; `audit_verify_chain()` recomputes the chain.
- The tenant comes from the verified JWT and a database lookup. Client-supplied tenant identifiers are never trusted; request bodies containing unknown fields are rejected.

## Verification

`apps/api/test/rls.spec.ts` queries the database directly as `crm_app` and checks isolation, the composite foreign keys, audit immutability, and that every table with a `tenant_id` column has RLS enabled, forced and at least one policy. `isolation.spec.ts` checks the same through the HTTP API. The suites passed locally and in GitHub Actions (owner-confirmed for Phase 1 and Phase 2); see `docs/status-register.md`.

## Consequences

- Isolation holds even if a query forgets a `WHERE tenant_id = ...`.
- Every new tenant table needs a policy and grants; the lint test fails if it is missing.
- Platform-level (super admin) access in a later phase needs a separate role and a break-glass process; it must not use `crm_app`.
- Known gaps, not hidden: TOTP codes can be replayed inside their validity window; password reset and email verification are not built yet.
