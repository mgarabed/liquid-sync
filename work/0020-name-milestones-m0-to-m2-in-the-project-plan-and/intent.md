---
id: 0020
title: Name milestones M0 to M2 in the project plan and say when conventions apply
type: feature
status: draft
risk: low
tier: 
priority: P2
author: Mike Garabedian
created: 2026-11-28
branch:
pr:
milestone: on
---
# Intent: Name milestones M0 to M2 in the project plan and say when conventions apply

## Problem
The project plan orders work by component and phase, so nothing says which items lead to something running. A week in, the Mac syncs over localhost and the rest of the effort went to decision records, a bundle contract and checks. CLAUDE.md also asks for production behaviour (idempotent, `--help`, `--dry-run`, an ADR per significant decision, round-trip tests) from the first version of everything.

## Proposed outcome
- `docs/project-plan.md` opens its Phases section with milestones, each one sentence someone can observe:
  - **M0:** a Mac and an iPhone sync a test vault over HTTPS and a git commit of its files appears (0005 and the archiver spike, both by hand).
  - **M1:** the same, installed by the host tool and by `liquid-sync` commands instead of by hand (`vault add`, `setup-uri`, the archiver service).
  - **M2:** the first real vault, with backup and restore proven first.
- Each open work item is listed under the milestone it serves, or under "parked".
- CLAUDE.md's conventions say when they start to apply: `--dry-run`, idempotency and round-trip tests from a command's first use on real data (M2), `--help` and shellcheck always. An ADR is for a decision that is expensive to reverse, and fits on a page.
- README's status line names the current milestone.

## Affected users and systems
- `docs/project-plan.md`, `CLAUDE.md`, `README.md`.

## Constraints
- "Clients are sacred", the secrets rules and the Don't list don't change and apply from the start.
- No new ADR for this; it is a planning change.

## Out of scope
- Reordering the phases' content, or the kit's own milestone support (tracked in the kit).

## Open questions
- [ ] Does M1 need the generic host tool, or is a short install script in the host repo enough until a second stack exists?

## Tier
small — three prose files.

## Checks
- `sdlc verify` passes.
- Every open item in `sdlc status` appears under a milestone or under parked in the project plan.

## Order of work
- [ ] 1. Add the milestones and the item mapping to `docs/project-plan.md`.
- [ ] 2. Reword CLAUDE.md's Conventions and Testing sections with when each rule applies.
- [ ] 3. Update README's status line.
- [ ] 4. Run `sdlc verify`.
