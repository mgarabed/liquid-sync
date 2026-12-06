---
id: 0013
title: Add liquid-sync vault add and list
type: feature
status: merged
risk: low
tier: full
priority: P2
author: Mike Garabedian
created: 2026-11-26
branch: work/0013-add-liquid-sync-vault-add-list-and-remove
pr: 15
source: 0007
depends: 0012
milestone: on
spec_hash: requirements=953ce74abe02;acceptance-criteria=476de4d2e5d2;areas-of-concern=9cb51f45d834
started: 2026-12-06T15:35:34+00:00
submitted: 2026-12-06T20:07:21+00:00
submitted_verify: full
merged: 2026-12-06T20:35:00+00:00
checks: none
---
# Intent: Add liquid-sync vault add and list

## Problem
Phase 2: creating a vault on the server is still the hand-run curl steps in `docs/runbooks/local-sync-test.md`. Those steps create one CouchDB database and a members-only user per vault, as 0003 proved. M1 needs `liquid-sync vault add` to create a vault on the production Pi that a new device can join.

0003 also found that LiveSync won't sync a fresh database as a member user. The first device has to initialise it with the server admin login and then switch to the member user. So today the admin password ends up on a client.

## Proposed outcome
- `./liquid-sync vault add <vault>` creates the vault's database and its member user (no roles, a member of that database only) and sets `_security`. It then sets the vault up for LiveSync with the pinned LiveSync CLI on the host, because the plugin's first-device flow needs the admin (the owner's gate, 2026-12-06; spec reopened). Every device joins an existing setup with the member user, the first one included. The admin login never goes to a client.
- `vault add` generates the member password and prints it once on the terminal, along with what a device needs to join by hand: the server URL, the database name and the user name. Nothing secret is stored on the host, and the password never appears in logs, argv, the repo or `--dry-run` output.
- With `--password-stdin`, `vault add` takes the password from the host tool's secret store instead, prints none, and converges the user to it, so an unattended apply can create and maintain vaults (decided 2026-12-06).
- Run again on an existing vault, `vault add` reports each step as already in place and changes nothing. In particular it doesn't reset the password. `--dry-run` shows what it would do.
- `./liquid-sync vault list` shows the vaults: the databases that have a liquid-sync member user, with document counts. No secrets.
- A device joins by hand with those details plus the passphrase `vault add` printed; the first device generates the ID key and later devices import its recovery code (changed 2026-12-06), and syncs both ways with a device that's already joined. The joining steps go in a runbook.
- The code is shaped so 0021 can add the archive mirror, the replicator and archiver users, and the CLI's `settings.json` to `vault add` without a rewrite.

## Affected users and systems
- The owner, adding a vault on the production Pi (as the service user, against `couchdb.env`) or locally.
- `liquid-sync` and `lib/common.sh`, a new `test/` script, `README.md`, and a new or updated runbook for joining by hand. `docs/runbooks/local-sync-test.md`'s manual steps get replaced or point to `vault add`.
- CouchDB: `_users`, one database per vault, and its `_security`.

## Constraints
- Clients are sacred: `vault add` never touches an existing database's documents, and never prints or hands out the admin password.
- Credentials go to curl on stdin, never in argv (the pattern `init` and the runbook use).
- Vault names must be valid CouchDB database names, and the user name derives from the vault name. The spec sets the exact rules.
- E2EE: `vault add` generates the passphrase when it sets a vault up, prints it once (or takes it on stdin in apply mode), and stores it nowhere; the first device generates the ID key (changed 2026-12-06 when the spec reopened). 0021 decides how the archiver gets its copy (ADR 0002 D2).
- Tests follow CLAUDE.md: their own temp dir and fake credentials, never the running stack or a real vault.
- bash, `set -euo pipefail`, shellcheck clean, and `--help` on every subcommand.

## Out of scope
- `vault remove`. It deletes the server copy, so it waits until backup and restore exist (Phase 5). It needs its own item.
- Setup URIs and QR codes (0014, parked until M2).
- The archive mirror, replicator and archiver users, `archiver.env` and deploy keys (0021).
- Installing the stack on the Pi (the host tool).

## Open questions
Answered in spec.md's Open questions.
- [x] What exactly does LiveSync write when it initialises a database (version document, `_local` milestone, design documents)? Can `vault add` write it with curl at the pinned LiveSync commit, or does it need the pinned LiveSync CLI? A short spike in the spec answers this.
- [x] When the first device turns E2EE on, does LiveSync need to write anything a member user can't? 0003's member test ran on a database the admin had already initialised.
- [x] What's the server URL that `vault add` prints: the stable Tailscale name on a host and `http://127.0.0.1:5984` locally? Where does it get that name?
- [x] Does `vault list` need a marker on each database to tell liquid-sync vaults apart from others, such as `<vault>-archive` mirrors once 0021 lands?

## Tier
full — creates CouchDB users and per-database access, plus a spike of LiveSync's initialisation, so the spec gets its own review before planning.
