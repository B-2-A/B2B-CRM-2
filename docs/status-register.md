# Feature status register

Last updated: 2026-12-15 (Phase 3 code complete through M7, awaiting owner review; Phase 3 and the M5 API change are not committed).

Status values: **Not Started**, **In Progress**, **Completed** (code written), **Tested** (automated tests exist AND have been run and passed), **Blocked**.

> **Test status (2026-12-15):** API suite **6 suites, 109 tests, all passing** and `tsc --noEmit` clean; mobile `flutter analyze` clean and **256 tests passing**; a live test of the app's HTTP stack against the real API passed (4 tests). GitHub Actions was green for Phase 1 and Phase 2 (commit `53481ce`, owner-confirmed); **CI has not run on Phase 3 or on the M5 API change** (uncommitted) and there is no Flutter CI job. Nothing is production-ready: no security review, no pen-test, no load test, no real-device test.

## Phase 1: foundation (approved)

| Feature | Status | Evidence / notes |
|---|---|---|
| Monorepo (pnpm workspace), docker-compose (PostGIS 17 + Redis 7) | Completed | Containers healthy. |
| SQL migrations 0001 (foundation) and 0002 (CRM core) | Tested | Both applied to `crm_test` and `crm_dev`; `crm_test` is used by the suite. |
| Row-level security on tenant tables | Tested | `rls.spec.ts`: no-context returns zero rows, A cannot read/update/forge B, composite foreign keys, lint of every `tenant_id` table. |
| Argon2id, JWT + live permission re-check, refresh rotation, lockout, rate limiting, TOTP MFA | Tested | `auth.spec.ts` passing. Known gap: no TOTP replay protection within its window. |
| RBAC (admin / manager / rep), member management | Tested | `isolation.spec.ts` passing. |
| Audit log (append-only, hash-chained) + verify endpoint | Tested | Chain verified after CRM and import/export actions. |
| Company A/B isolation suite (SQL and HTTP) | Tested | `rls.spec.ts`, `isolation.spec.ts`, plus child-table and import-job isolation. |
| GitHub Actions CI | Tested (owner-reported) | Green on Phase 1 and on Phase 2 (`53481ce`). Not yet run on Phase 3. |
| ADRs 0001 to 0005 | Completed | `docs/adr/`. |

## Phase 2: CRM core

| Feature | Status | Evidence / notes |
|---|---|---|
| Customers: full fields, tags, location, PATCH with version, archive/restore, assign owner | Tested | `crm.spec.ts`. List response changed to `{items, next_cursor}`. |
| Keyset pagination and filters | Tested | `crm.spec.ts` (no skips or repeats across pages). |
| Duplicate detection (phone, e-mail, website, name similarity) | Tested | `crm.spec.ts`. Thresholds are heuristic and untuned on real data. |
| Idempotency keys on customer create | Tested | `crm.spec.ts`. Extended in Phase 3 to contact, activity and task create (see Phase 3). Keys are never purged. |
| Contacts (single primary), activities, tasks, record-level visibility | Tested | `crm.spec.ts`, `rls.spec.ts`. |
| Search (customers + contacts, Arabic and Latin, phone/e-mail exact, typo tolerant) | Tested | `search.spec.ts`. Trigram index use at scale is **not** verified (catalog check only). |
| CSV import (preview, commit, all-or-nothing, expiry) | Tested | `import-export.spec.ts`. |
| XLSX import and export | Tested | Round trip incl. Arabic. Only the first sheet, text-style cells. Real-world Excel files with unusual features not tested. |
| Upload hardening: size, rows, columns, cell length, type/content checks, zip-bomb guard | Tested | Honest and lying zip bombs, corrupt workbook, wrong magic bytes, 5 MB cap. No antivirus scanning. |
| Export: permission, visibility scope, formula-injection neutralisation, audit | Tested | `import-export.spec.ts`. |
| Dependency vulnerability scan | Tested | `pnpm audit --prod` reports no known vulnerabilities (2026-12-12). Two moderate `minimatch` findings under `write-excel-file` > `archiver-node` were fixed with scoped pnpm overrides (`archiver-node>minimatch` and `readdir-glob>minimatch` = 11.0.12, root `package.json`). That code path is not loaded at runtime (fflate-based build). Re-run on every dependency change; a scan is a point-in-time result, not a guarantee. |
| Multipart upload support | Not Started | Uploads are raw bodies by design (ADR 0004). |
| Contacts import, custom fields, merge duplicates, bulk edit | Not Started | Out of Phase 2 scope. |

## Phase 3: Flutter field-sales app (Android; code complete, uncommitted)

| Feature | Status | Evidence / notes |
|---|---|---|
| App skeleton, EN/AR with RTL, language switch | Tested | Widget tests; layout audit of 9 screens x EN/AR x normal and 2x text (41 tests). Emulator checked. |
| Sign-in, MFA step, company choice, session restore, sign-out | Tested | Unit and widget tests; emulator checked against the real API. |
| Token refresh (single-flight, no loops, offline does not sign out) | Tested | Unit tests plus live test with 8 s tokens: one refresh for five parallel calls; revoked session reported once. |
| Customers list, search, filters, detail, offline read cache | Tested | Unit and widget tests, real SQLite engine tests, emulator. Cache is not encrypted. |
| Contacts, activities, tasks (create, edit, complete, 409 handling) | Tested | Widget tests; emulator checked. |
| Offline queue for new contacts, activities and tasks | Tested | 30 outbox tests; API replay and concurrency tests; emulator run (queue, relaunch, auto-send, one record, original time kept). Edits and new customers are not queued. Outbox is not encrypted. |
| Idempotency-Key on contact, activity and task create (API) | Tested | `crm.spec.ts` (6 tests). |
| Release build (obfuscated, https-only, not debuggable, no backup) | Completed | APK built and manifest inspected. Signed with the debug key; final APK predates two small UI fixes. |
| Dart dependency vulnerability scan | Not Started | No Dart advisory scanner in this toolchain. |
| Flutter CI job | Not Started | Needs owner approval. |
| Real-device, slow-network and low-memory testing | Not Started | Emulator only. |
| Offline edits, offline customer create, encryption at rest, certificate pinning, iOS | Not Started | Deliberately out of scope; see ADR 0005. |

## Known gaps (deliberately deferred)

| Item | Status | Reason |
|---|---|---|
| Password reset, email verification | Not Started | No mail provider chosen yet. |
| Multi-company login selection | In Progress | Code path exists but is unreachable: re-registering an existing email returns 409. |
| Platform super-admin / break-glass access | Not Started | Needs a separate role. |
| Audit export to write-once storage | Not Started | Needs cloud infrastructure. |
| Production configuration, secrets management, infrastructure as code | Not Started | Later phases. |
| Node version: local 26.15 vs CI 24 | Blocked on verification | See ADR 0003. |
| Load and performance testing | Not Started | Phase 8. |

## Later phases

Phases 4 to 9 (discovery engine, planner, AI assistant, web admin and billing, security review, handover): **Not Started**. Phase 4 will not begin without the owner's approval.
