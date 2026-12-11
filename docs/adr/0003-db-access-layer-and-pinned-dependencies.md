# ADR 0003: Database access layer and pinned dependencies

- Status: Accepted
- Date: 2026-12-11

## Context

Row-level security, PostGIS and an append-only audit log need precise control over SQL and transactions. An ORM adds abstraction that tends to hide exactly the things we must be sure about. Separately, an unpinned `pnpm add` pulled incompatible major versions during Phase 1 setup.

## Decision: database access

- Plain SQL migrations in `db/migrations`, applied forward-only by `db/migrate.mjs` (tracked in `schema_migrations`, each in a transaction).
- The `pg` driver with no ORM.
- `DbService.tx(ctx, fn)` is the only way the application reaches the database. It validates the tenant and user ids as UUIDs, opens a transaction, sets `app.tenant_id` and `app.user_id` transaction-locally, runs the work, then commits or rolls back.
- Re-evaluate Kysely (typed query builder over plain SQL) when the query count makes hand-written SQL error-prone.

## Decision: dependency pinning

The backend uses CommonJS. The latest releases of several packages were ESM-only or otherwise incompatible with the Jest/ts-jest setup, so versions are pinned to exact values (no `^` ranges) in `apps/api/package.json`:

| Package | Version |
|---|---|
| @nestjs/common, core, platform-express, testing | 11.2.12 |
| @nestjs/cli | 11.0.24 |
| @nestjs/jwt | 11.0.2 |
| @nestjs/swagger | 11.4.8 |
| @nestjs/throttler | 6.8.0 |
| nestjs-pino / pino / pino-http | 4.6.1 / 9.14.0 / 10.5.0 |
| otplib | 12.0.1 (`authenticator` API) |
| typescript | 5.9.3 |
| jest / ts-jest / @types/jest | 29.7.0 / 29.4.15 / 29.5.14 |

Engine and peer-dependency ranges were checked against the npm registry. Upgrading a major version is a deliberate change with its own review, not a side effect of installing.

## Node version

Local development currently runs Node 26.15; CI uses Node 24 (LTS). Package engine ranges allow both, but Nest 11 has not been explicitly verified on Node 26. If problems appear, standardise on Node 24 LTS.

## Consequences

- Full control of RLS context and SQL; more hand-written SQL.
- Reproducible installs; upgrades need manual effort.
