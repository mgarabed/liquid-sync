---
id: 0019
title: Archiver spike by hand: LiveSync CLI to files to git commits
type: feature
status: merged
risk: low
tier: small
priority: P1
author: Mike Garabedian
created: 2026-11-28
branch: work/0019-archiver-spike-by-hand-livesync-cli-to-files-to
pr: 
depends: 0005
milestone: on
started: 2026-11-29T19:55:30+00:00
merged: 2026-11-29T21:58:59+00:00
checks: none
---
# Intent: Archiver spike by hand: LiveSync CLI to files to git commits

## Problem
ADR 0002 chose the LiveSync CLI as the archiver from reading alone: 0007 made trying it out of scope. The claims the decision rests on are labelled `inferred` (memory on the Pi, decoding with E2EE and path obfuscation on, what happens to deleted files, what the CLI writes to the remote). Building the archiver service on those would repeat the pattern of specifying before running. Milestone M0 is "a Mac and an iPhone sync a test vault and a git commit of its files appears", and this is its second half.

## Proposed outcome
- By hand, against the test vault from 0005: the pinned LiveSync CLI image from ADR 0002 runs on the production Pi, writes the vault's files to a folder, and a shell loop commits them to a local git repo.
- An edit on the phone shows up as a commit, and `diff -r` between the Mac's vault folder and the archive folder is clean (ignoring `.obsidian` if excluded).
- Each `inferred` gate in ADR 0002's Consequences is marked measured, with what was observed, or marked wrong, with what happened instead:
  - memory of the CLI and of CouchDB while it runs;
  - E2EE and obfuscated paths decode;
  - a file deleted on a client;
  - whether the CLI writes anything to the vault database.
- If a claim is wrong enough to change the decision, the item stops and says so. It doesn't redesign.
- M0 is reached, and the hand install is torn down or kept on purpose, with the choice recorded.

## Affected users and systems
- `docs/decisions/0002-archiver-approach.md` (the measured results).
- The production Pi and the test vault. No real vault.
- Nothing under `archiver/` yet: the spike's commands live in the runbook or the PR, not as a service.

## Constraints
- Throwaway vault and throwaway passphrase only. The passphrase goes in a file on the host, mode 0600, never in git, the PR or a command line.
- The owner runs every host command. No `rm` by hand on a host outside `/tmp`; containers and volumes are removed with podman.
- The spike reads the vault database directly. ADR 0002's one-way mirror is for real vaults and is the archiver item's job.
- No new item for anything the spike finds unless it blocks M0; other findings go in one "harden later" list in the PR.

## Out of scope
- The archiver service, its quadlet, the debounce, the push to a remote, `doctor`.

## Open questions
- [x] Run the CLI as the same user as the hand-installed CouchDB, or a second throwaway user? — The same user (decided 2026-11-29): it can join CouchDB's rootless network and reach `liquid-sync-couchdb:5984`; a second user would have to go through the Service URL and add host state.

## Tier
small — the diff is ADR 0002's results only.

## Checks
- `sdlc verify` passes.
- The PR shows the commit list from the archive repo after a phone edit, and the clean `diff -r`.
- Every `inferred` gate in ADR 0002's Consequences reads measured or wrong.
- No passphrase, password or setup URI in the diff or the PR.

## Order of work
- [x] 1. Pull the pinned CLI image on the Pi and note its size and architecture.
- [x] 2. Write the CLI's settings for the test vault on the host and run it once, files to a folder.
- [x] 3. `git init` the folder and run the commit loop; edit a note on the phone and watch the commit arrive.
- [x] 4. Run the checks: `diff -r` against the Mac's folder, delete a file on a client, read memory with `podman stats`, compare the database's `update_seq` and `_local` docs before and after.
- [x] 5. Record the results in ADR 0002 and the PR.
- [x] 6. Decide with the owner: tear the hand install down (list of commands from 0005's runbook section) or keep it until the host tool installs the stack.
- [x] 7. Run `sdlc verify`.
