# ADR 0001: Modular monolith

- Status: Accepted (owner approved the architecture plan, Scenario A)
- Date: 2026-12-11

## Context

The product needs an API, background workers (later phases), a web admin and a mobile app. The team is small (Scenario A: roughly 5-6 engineers). Tenant isolation and data integrity are the top priorities, and they are far easier to guarantee in one deployable unit with one database than across many services.

## Decision

Build the backend as a single NestJS application organised into modules (auth, members, customers, audit, and later discovery, planner, etc.). Background workers (BullMQ, Phase 4 onward) will be built from the same codebase and deployed as a separate process.

Module boundaries are enforced by convention: a module talks to other modules through exported services, never by reading another module's tables directly.

## Consequences

- One deployment, one transaction boundary, simple local development.
- No network hops between modules, so no distributed-consistency problems.
- Modules can be extracted into services later if a measured need arises. Nothing in the plan assumes that will happen.
- Risk: boundaries erode without discipline. Mitigation: code review and, later, lint rules on imports.
