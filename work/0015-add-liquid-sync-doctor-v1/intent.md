---
id: 0015
title: Add liquid-sync doctor v1
type: feature
status: draft
risk: low
tier: 
priority: P4
author: Mike Garabedian
created: 2026-11-26
branch: 
pr: 
source: 0007
depends: 0005, 0012
---
# Intent: Add liquid-sync doctor v1

## Problem
Parked 2026-11-28: not on the path to milestone M0 or M1 (see 0020). Pick it up after the first real vault is planned.

Phase 2: doctor checks TLS validity, CouchDB config drift (scripts/check-couchdb-config) and per-vault doc counts, exiting non-zero on a problem; leave room for ADR 0002's per-stage archiver lag checks in Phase 3.

## Proposed outcome
<!-- What "better" looks like, observable from the outside. -->

## Affected users and systems
<!-- Screens, modules, services, data stores, external APIs. -->

## Constraints
<!-- Must/must-not: platforms, auth, privacy, perf budgets, deadlines, things not to touch. -->

## Out of scope
<!-- Explicitly not doing. -->

## Open questions
<!-- One per line as "- [ ] question". Answer inline ("- [x] q — answer") or defer to spec. -->

## Tier
<!-- The tier this change needs (patch, small, standard, full or high) and a one-line reason, e.g. "small — two
files, no sensitive paths". The intent skill asks you; the first accept records it. -->
