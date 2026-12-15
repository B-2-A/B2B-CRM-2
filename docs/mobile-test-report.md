# Phase 3 (mobile) test report: milestone M6

Date: 2026-12-15. Scope: Flutter app in `apps/mobile` (Android), M0 to M6, plus the API changes made for M5.
Honest status: nothing here is production-ready. No security review, no penetration test, no load test, no real-device test (emulator only).

## Environment
Windows 11 Home, 7.7 GB RAM. Flutter 3.50.3 / Dart 3.14.3. Android emulator `crm_pixel6_api35` (API 35, 2 GB). API on Node 26.15 against PostgreSQL 17 + PostGIS in Docker.

## Results (all run in this session)
| Check | Command | Result |
|---|---|---|
| Static analysis | `flutter analyze` | No issues |
| Mobile unit and widget tests | `flutter test` | **256 passed**, 0 failed |
| API tests (re-run after the M5 API change) | `pnpm --filter @crm/api test` | **109 passed** (6 suites). Not re-run in M6: the API was not changed in M6 |
| API typecheck | `pnpm --filter @crm/api typecheck` | Clean (M5) |
| Live API test with the real HTTP stack | `flutter test test_live/live_api_test.dart` (API with 8 s tokens) | **4 passed**, see below |
| Release build | `flutter build apk --release --obfuscate --split-debug-info=... --dart-define=API_BASE_URL=https://...` | Built, 50.6 MB (3 ABIs) |
| Production dependency scan (API) | `pnpm audit --prod` | No known vulnerabilities (M5 audit date) |

## Coverage by area (mobile)
| Area | Tests | What they prove |
|---|---|---|
| App shell and language | 10 | Start-up, locale persistence, RTL switch |
| Configuration | 6 | Release needs an https URL and fails at startup otherwise |
| HTTP, tokens, refresh | 27 | Single-flight refresh, stale-token shortcut, no retry loop, offline does not sign out |
| Auth flows | 46 | Login, MFA, tenant choice, session restore, expiry, sign-out wipes the cache |
| Customers (list, search, filters, detail, cache) | 58 | Paging, debounce, offline read cache, real SQLite engine, per-user isolation |
| Contacts, activities, tasks | 38 | Create/edit/complete, permissions, 409 conflicts, double-tap protection |
| Outbox (M5) | 30 | Keys, backoff, delivery order, reuse of the same key and body, failure states, sign-out rules, durability |
| Layout audit (M6) | 41 | Every screen at 360 dp wide, English and Arabic, at normal and 2x text size: no overflow; RTL asserted; Arabic labels present; role names translated |

## Live test (no mocks): `test_live/live_api_test.dart`
Run against a real API started with 8-second access tokens and a throwaway company:
1. An expired access token is refreshed transparently and the call succeeds (1 refresh, new token).
2. Five parallel calls after expiry cause exactly one refresh, and the session stays alive (a second refresh would trigger reuse detection).
3. A queued create sent twice with the same key creates one record; the same key with different content is refused (422, mapped to "invalid").
4. A session revoked by an admin is reported as expired exactly once and the next call fails as unauthorized.

## Emulator checks (manual, earlier milestones and M5)
Login and session restore, customers and detail with contacts and timeline, log activity, create task, mark done, 409 conflicts on tasks and contacts, user switching, offline read cache, sign-out wipe (M3, M4). M5: queue while the API was down, kill and relaunch with the queue intact, automatic delivery when the API returned, one activity and one task on the server, original visit time preserved. Not repeated in M6 (the emulator is memory-starved next to Docker).

## Release build inspection (`aapt2`, APK contents)
Not debuggable; `allowBackup=false`; backup and device-transfer rules exclude everything; only the INTERNET permission; no network security config and no cleartext exception in the release build (debug only has one for the emulator host); minSdk 26, targetSdk 36. The compiled app contains the https URL and neither the emulator address `10.0.2.2` nor test tokens.

## Defects found by M6 and fixed
- **Outbox tile overflowed at 2x text size** (English and Arabic). Found by the layout audit; the header now wraps.
- **Role shown as a raw key in Arabic** (carried from M4). The three built-in roles are now translated.

## Known gaps and limits (not fixed, stated plainly)
- **Release signing:** the release build is signed with the debug key. A real keystore is a go-live task (never to be committed).
- **Not encrypted at rest:** the customer cache and the outbox are plain SQLite in private app storage. No certificate pinning, no root detection, screenshots allowed.
- **No Dart advisory scan:** `dart pub audit` does not exist in this toolchain. `flutter pub outdated` shows only patch or minor updates available (go_router 18.2.1, material_ui 1.14.0, a few transitive ones); none applied.
- **Native Android debug symbols:** the obfuscated build still warns that the ELF library contains DWARF information; the build was not stripped.
- **Final APK predates the last two UI fixes** (outbox header, role names); the build configuration they do not touch was inspected, but the APK was not rebuilt.
- **Real-device behaviour is unverified:** no physical phone, no slow or flaky network profile, no low-memory or background-kill testing beyond one force-stop.
- **Conflict handling replaces the user's edit** with the server copy (a contact edit after a 409). The user is told, but must re-apply the change.
- **Edits are online-only;** only new contacts, activities and tasks queue. New customers cannot be created in the app at all yet.
- **Idempotency keys are never purged on the server** (audit item, still open).
- **CI:** a mobile job (analyze + test) was added after this report and passed in GitHub Actions (CI #4, `c9dc680`). The live API test is not part of CI.
- **Test coverage percentage is not measured.**
