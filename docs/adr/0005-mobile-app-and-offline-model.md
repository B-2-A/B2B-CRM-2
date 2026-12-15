# ADR 0005: Flutter field-sales app and the offline model

- Status: Accepted (Phase 3, milestones M0 to M7)
- Date: 2026-12-15

## Context

Field reps need a phone app for the daily loop: sign in, find a customer, log a visit or call, handle tasks. Connectivity in the field is unreliable, but full offline editing means conflict resolution, which is a large and risky feature. The owner chose an online-first app with a read cache and a retry queue for creates, Android first, English and Arabic with RTL.

## Decision

**Stack** (`apps/mobile`, all direct dependencies exact-pinned): Flutter 3.50.3, Riverpod 3, go_router, dio, flutter_secure_storage (Android Keystore) for tokens, shared_preferences for the language, sqflite for the cache and the outbox, gen-l10n (EN/AR ARB files). Models are hand-written. Folders are feature-first (`core/`, `features/<name>/{data,domain,application,presentation}`).

**Authentication.** One `TokenManager` owns the token pair and is the only caller of `POST /auth/refresh`. Refreshes are single-flight because the API rotates refresh tokens and treats reuse as theft. A request that fails with an already replaced access token adopts the newer pair. A refresh that is rejected signs the user out; a refresh that cannot be attempted (offline, 5xx, 429) does not.

**Per-user isolation on the device.** Every per-user provider watches `sessionKeyProvider` (`tenant/user`). The read cache is wiped on explicit sign-out and when a different user signs in.

**Read cache.** Customer lists, customer details and the current user are stored locally with a "last updated" time and shown with an offline banner when the network is down. Contacts, activities and tasks are not cached.

**Outbox (creates only).**
- Queued: new contacts, activities and tasks for customers the server already knows. Not queued: customer create (the app has no such form), and every edit (PATCH).
- Each Save generates one `Idempotency-Key`, used for the first online attempt. If it fails for lack of connection, the same key and body are stored (id = key). A response lost after the server processed the request therefore cannot create a duplicate. The API stores keys per company and route; the same key with different content returns 422.
- Activities always send `occurred_at` from the device clock, so a visit logged offline keeps its real time.
- Delivery: oldest first, one at a time, stops on network, server, throttle or unauthorized failures. Retry delay 15 s doubling to 5 min, checked by a 15 s timer only while something is pending. A 4xx answer marks the item "Needs attention"; it is never retried automatically and never silently dropped. The user can retry or discard it.
- Limits: 100 items per session. If the store is broken or full, the form falls back to the normal "no connection" error and keeps what was typed.
- The outbox is a separate database file, is not part of the cache wipe, and is keyed by session. Explicit sign-out warns, then deletes that session's items. Session expiry keeps them.

**Conflicts.** Edits are online only. A 409 `version_conflict` shows the server copy; the user re-applies the change.

**Device security.** `allowBackup=false` with backup and device-transfer rules that exclude everything; INTERNET is the only permission; release builds require an https API URL (the app refuses to start otherwise) and have no cleartext exception; debug builds allow cleartext for the emulator host only; logging of requests is deliberately absent so tokens and customer data never reach logs.

**API changes made for this phase.** Idempotency-Key on contact, activity and task create (reusing the existing service and advisory-lock design), with tests for replay, per-company keys, parallel requests and optimistic-lock conflicts.

## Verification

256 mobile tests, 109 API tests, a live test of the real HTTP stack against the API with short-lived tokens, and an emulator run with the API stopped and restarted (see `docs/mobile-test-report.md`). Android only; no physical device.

## Consequences and known gaps (not hidden)

- The cache and the outbox are **not encrypted at rest** (plain SQLite in private app storage). SQLCipher was deferred because of build risk. There is no certificate pinning, root detection or screenshot blocking.
- If a session expires and a different user signs in, the first user's unsent items stay on disk, hidden and never sent, until that user signs in again or the app data is cleared.
- Offline edits and offline customer creation do not exist. Adding them needs a conflict design and a parent/child ordering rule for the queue.
- Idempotency keys on the server are never purged (retention job needed).
- The release APK is signed with the debug key; a real keystore is a go-live task and must never be committed.
- No Dart dependency advisory scanner exists in this toolchain; Dart packages are not scanned.
- The Flutter CI job (analyze + test) was added in `c9dc680`; it does not run the live API test or build the APK. iOS is not built. No legal or regulatory compliance is claimed.
