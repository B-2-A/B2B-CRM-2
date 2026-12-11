# Feature status register

Last updated: 2026-12-11 (Phase 1, not yet approved as complete).

Status values: **Not Started**, **In Progress**, **Completed** (code written), **Tested** (automated tests exist AND have been run and passed), **Blocked**.

> **Test status:** the project owner reported that the full API test run (`pnpm --filter "@crm/api" test`: RLS, Company A/B isolation, auth) finished with **all tests passing**. The assistant did not see the output, so per-test counts are not recorded here and the claim is owner-reported. The CI workflow has not run. Nothing is production-ready: no security review, no pen-test, no load test.

## Phase 1: foundation

| Feature | Status | Evidence / notes |
|---|---|---|
| Monorepo (pnpm workspace), docker-compose (PostGIS 17 + Redis 7) | Completed | Containers were brought up and reported healthy earlier in this phase. |
| SQL migration 0001 (tables, RLS, roles, audit triggers) | Completed | Applied without error to `crm_dev` and `crm_test`. RLS behaviour not yet verified by tests. |
| Row-level security on tenant tables | In Progress | Policies written and applied; `rls.spec.ts` written, not run. |
| Argon2id password hashing | Completed | Code written. Hash-format test in `auth.spec.ts`, not run. |
| JWT access tokens + server-side session/permission re-check | Completed | Not yet tested. |
| Refresh-token rotation with reuse detection | Completed | Test written, not run. |
| Login lockout (5 failures, 15 minutes) and rate limiting | Completed | Tests written, not run. |
| TOTP MFA (setup, enable, login step) | Completed | Test written, not run. Known gap: no replay protection of a used code within its window. |
| RBAC (admin / manager / rep) with server-side enforcement | Completed | Tests written, not run. |
| Member management (create, disable, revoke sessions, no privilege escalation) | Completed | Tests written, not run. |
| Audit log (append-only, hash-chained) + verify endpoint | Completed | Immutability and chain tests written, not run. |
| Customers (minimal, used as the isolation canary) | Completed | Reps see own customers only; cross-tenant access returns 404. Not yet tested. |
| Company A/B isolation suite (SQL and HTTP) | In Progress | `rls.spec.ts`, `isolation.spec.ts` written, not run. |
| CI lint: every table with `tenant_id` has RLS enabled, forced, and a policy | In Progress | Implemented as a test in `rls.spec.ts`, not run. |
| GitHub Actions CI workflow | Completed (unrun) | `.github/workflows/ci.yml`. Has never executed: the repository has no commits and no GitHub remote. |
| Typecheck (`tsc --noEmit`) | Tested | Ran clean on 2026-12-11 with the pinned dependency set. |
| ADRs 0001 to 0003 | Completed | `docs/adr/`. |

## Known gaps in Phase 1 (deliberately deferred)

| Item | Status | Reason |
|---|---|---|
| Password reset, email verification | Not Started | No mail provider chosen yet. |
| Multi-company login selection | In Progress | Code path exists but is unreachable: re-registering an existing email returns 409. |
| Platform super-admin / break-glass access | Not Started | Planned for a later phase; needs a separate role. |
| Audit export to write-once storage | Not Started | Needs cloud infrastructure. |
| Production configuration, secrets management, infrastructure as code | Not Started | Planned for later phases. |
| Node version: local 26.15 vs CI 24 | Blocked on verification | Nest 11 not explicitly verified on Node 26; see ADR 0003. |

## Later phases

Phases 2 to 9 (CRM core, Flutter app, discovery engine, planner, AI assistant, web admin and billing, security review, handover): **Not Started**. Phase 2 will not begin without the owner's approval.
