---
id: 0021
title: Run the archiver as a service: mirror, CLI, committer and commit triggers
type: feature
status: draft
risk: low
tier: 
priority: P2
milestone: parked
author: Mike Garabedian
created: 2026-11-29
branch:
pr:
---
# Intent: Run the archiver as a service: mirror, CLI, committer and commit triggers

## Problem
Goal 2 is durable history: every vault as plain Markdown in git. ADR 0002 chose how (a one-way mirror per vault, the LiveSync CLI reading it, a bash committer), and 0019 proved the core by hand on the production Pi. Nothing runs as a service yet, so no real vault has history.

The spike also showed what a naive committer gets wrong. A 10-second loop turned one phone edit into two commits, because the edit spanned two ticks. Every message was just `archive <timestamp>`, so `git log` says nothing about what changed. There's no way to mark a point in time on purpose, like "before I reorganise this folder". Obsidian saves every couple of seconds while you type, and iOS suspends Obsidian so the phone's changes arrive in bursts. So whatever the clients do, the archive sees fragments of editing sessions.

## Proposed outcome
- Each vault has an archiver running unattended from the bundle: mirror → CLI → committer → archive repo. It passes ADR 0002's Consequences gates.
- **One editing session becomes one commit.** The committer waits for a per-vault quiet period (no change for N minutes) before it commits. A burst from the phone resets the timer instead of producing several commits. Clients stay on LiveSync mode, and all coalescing happens on the archiver side.
- **Messages name what changed:** `Update README.md`, `Delete Notes/…/Tomato varieties.md`, and a short summary when many files change. `git log --oneline` reads without `--stat`.
- **Explicit triggers**, both:
  - `./liquid-sync archive commit <vault> -m "…"` commits now with your message, a named checkpoint.
  - `./liquid-sync archive tag <vault> <name>` marks the current archive commit without making one.
- `doctor` reports each vault's archiver: lag per stage, last commit, and any refusal (mass delete, a reset under way).

## Affected users and systems
- The owner's vaults and their archive repos. Clients are untouched: the archiver never writes to a client database.
- `compose.yaml`, `deploy/quadlets/`, new `*.env.example` files (`archiver.env`, `committer.env`), the `liquid-sync` CLI (`vault add` and `vault remove`, `archive`, `doctor`), and ADR 0001's compose rules (the exceptions ADR 0002 lists).
- Work boundaries for splitting this when it's workshopped. Each can be its own item, roughly in this order:
  1. **Mirror and users:** the `<vault>-archive` database, the replicator and archiver users, `_security`, the `_replicator` job, and the `validate_doc_update` try. Part of `vault add`.
  2. **CLI container:** the digest-pinned image, `settings.json` written by `vault add`, the hardening, the network, and the data volume.
  3. **Committer:** the image choice, debounce, path-based messages, the mass-delete guard, and knowing the CLI's progress without CouchDB access.
  4. **Triggers:** `archive commit` and `archive tag`. These need item 3's commit path, and work locally before there's a remote.
  5. **Push and the remote:** deploy keys, `known_hosts`, and force-push refusal. Blocked on plan D4, the archive remote.
  6. **Reset and drift:** detection, the decrypt-before-delete check, and `fetch --force` rebuilds.
  7. **`doctor` checks** for all of the above. It could fold into 0015.

## Constraints
- ADR 0002 is the design. Its Consequences gates are the acceptance bar, and a failed gate reopens the ADR rather than being worked around.
- 0019's findings:
  - Write the ID key as `encryptedIdDerivationKey`, never in plain text.
  - Write the new `remoteConfigurations` form.
  - Treat `settings.json` as a secret.
  - The committer handles SIGTERM.
  - The host has no `git`, so git runs in a container.
- The CLI's own `_local` writes (its milestone entry, its checkpoints every few seconds) are expected. Drift detection must ignore them.
- Clients are sacred: the archiver's credentials can't reach a client database. Secrets stay in per-service env files and never appear in logs or `podman inspect`.
- Within ADR 0001's 1 GB budget on the Pi. 0019 saw the CLI at about 84 MB on the fixture vault; the real-vault measurement is still a gate.
- Test against fixture vaults only, with the round-trip test CLAUDE.md requires.

## Out of scope
- Changing the clients' sync mode, or event-driven client sync instead of LiveSync.
- Choosing the archive remote (plan D4). The push waits for it.
- Backups of the archive repos (Phase 5).

## Open questions
- [ ] The default quiet period: 2 minutes, 5 minutes, or per vault? And should there be a ceiling (commit anyway after M minutes of continuous edits)?
- [ ] How does the committer know the CLI has caught up (ADR 0002's open design point), so a quiet folder means "done", not "behind"?
- [ ] Message format for big changes: list up to N paths, then "and K more"? Renames as `Rename a → b`?
- [ ] Does `archive commit` with nothing changed make an empty commit, refuse, or tag instead?
- [ ] Is `.obsidian` (minus plugin `data.json`) archived?

## Tier
standard — a new feature across compose, quadlets and the CLI; split along the boundaries above when it's specified.
