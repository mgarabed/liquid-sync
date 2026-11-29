---
id: 0005
title: Sync a Mac and an iPhone over HTTPS through svc:liquid-sync
type: feature
status: merged
risk: low
tier: small
priority: P0
author: Mike Garabedian
created: 2026-11-21
branch: work/0005-serve-couchdb-over-https-through-a-tailscale-sid
pr: 13
depends: 0003, 0010, 0011
milestone: on
started: 2026-11-29T13:46:24+00:00
submitted: 2026-11-29T16:10:32+00:00
submitted_verify: full
merged: 2026-11-29T19:54:21+00:00
checks: none
---
# Intent: Sync a Mac and an iPhone over HTTPS through svc:liquid-sync

## Problem
Milestone M0 is "a Mac and an iPhone sync a test vault over HTTPS and a git commit of its files appears". This item is its first half. The Mac has synced over localhost since 0003, but the iPhone can't reach CouchDB at all, and LiveSync on iOS needs HTTPS.

Rescoped 2026-11-28. This item used to wait for the host tool to install the bundle. The host tool isn't finished, and waiting for it has kept the project from its first end-to-end run for a week. So this run is done **by hand**, in one guided session, with the owner running each host command. It proves the bundle, the Service and the phone before any more is built on them. The host tool's install replaces the hand install later.

The stack's endpoint is unchanged: the Tailscale Service `svc:liquid-sync` at `https://liquid-sync.<tailnet>.ts.net` on 443, with the host's own `tailscale serve` forwarding to `127.0.0.1:5984`. The tailnet policy already lets the owner's devices reach the Service on 443 and nothing else on the host but SSH, so the Service form is the one that works.

## Proposed outcome
- CouchDB runs rootless on the production Pi (Fedora IoT, arm64, SELinux) from `deploy/quadlets/` as committed, installed by hand, with a throwaway vault.
- `https://liquid-sync.<tailnet>.ts.net` serves it with a valid certificate. From the Mac: an unauthenticated `/_up` returns 401, an authenticated one returns ok, and port 5984 on the host is refused.
- The Mac's test vault syncs over that URL, and the test vault on the iPhone syncs live with it in both directions.
- `docs/runbooks/local-sync-test.md` gains the HTTPS and iPhone steps, and a short "hand install" section: every piece of host state this session created and the commands that remove it.
- Whatever only a real host shows (SELinux labels, cgroup limits, linger) is fixed in the session if it blocks the sync, or listed once under "harden later" in the PR.

## Affected users and systems
- The owner's Mac and iPhone, on the tailnet, with the fixture vault only.
- The production Pi: a service user's quadlet directory, `couchdb.env`, a named volume, and the host's serve config for `svc:liquid-sync`.
- `docs/runbooks/local-sync-test.md`, and README where it says how the stack is published.
- `compose.yaml` and `deploy/quadlets/` are expected to stay as they are. If the host shows a change is needed, it follows ADR 0001's compose rules and `scripts/check-quadlets --write`.

## Constraints
- The owner runs every host command; the session explains each one first and reads its output. Ask before any SSH.
- This is a deliberate, recorded exception to "no pets": hand-made host state, test data only, listed with its teardown. No real vault touches it.
- No `rm` by hand on the host outside `/tmp`; containers and volumes are removed with podman.
- `couchdb.env` is written on the host from `couchdb.env.example` with a generated password. The password, the test user's password, the passphrase and any setup URI never appear in the session output, the runbook, the PR or a commit. The runbook writes the tailnet name as `<tailnet>`.
- CouchDB stays bound to loopback. No Funnel, no other published port.
- No step may risk data on a client device: the phone gets a new, empty vault that fetches from the remote.

## Out of scope
- The host tool, its service user and its env-file rendering. This session stands in for them once.
- The archiver (0019, the second half of M0), `vault add`, setup URIs and QR codes, CORS changes, real vaults.
- Serving the Mac's local stack over the tailnet. Local development stays on `http://127.0.0.1:5984`.

## Open questions
- [x] Does keeping the `127.0.0.1:5984` host port still make sense once HTTPS works? — Yes. It is what the host's `tailscale serve` forwards to, and local scripts like `check-couchdb-config` use it too.
- [x] Which user runs the hand install: a throwaway service user with lingering (closest to the contract in ADR 0003), or the owner's own user (fewer steps)? — The owner's own user (decided 2026-11-29): fewer steps; teardown is listed in the runbook.
- [x] Does the Service need defining in the Tailscale admin console before the host can advertise it? — Yes (2026-11-29). Without it the host had nothing to advertise. Once defined (name only, `tcp:443`, no tag, since the policy grants `svc:liquid-sync` by name), `sudo tailscale serve --service=...` advertised it and it served with no separate approval click.

## Tier
small — the diff is the runbook and a README line. It was `high` when the item added a tailnet node and an auth key; the exposure is now the host repo's Service and policy, which already exist, and the data is a throwaway vault. Choose `high` at the accept if you want the build to pause after each step.

## Checks
- `sdlc verify` passes.
- The PR records, without secrets: the 401 and ok `/_up` results over HTTPS, the refused 5984, the Mac sync, a phone edit arriving on the Mac and a Mac edit arriving on the phone.
- `scripts/check-couchdb-config` passes against the host's CouchDB.
- The runbook's hand-install section lists every piece of host state and its teardown.
- `git diff main | grep -iE 'password|passphrase|ts\.net'` shows only placeholders.

## Order of work
- [x] 1. Pre-flight on the Pi: Podman version (5.5 or later), the chosen user, lingering, and that nothing listens on 5984.
- [x] 2. Copy `deploy/quadlets/` from this checkout to the user's quadlet directory, write `couchdb.env` there, reload the user manager and start the unit.
- [x] 3. Check it on the host: authenticated `/_up`, then `scripts/check-couchdb-config`.
- [x] 4. Publish: confirm the Service is defined and the host may advertise it, then run `tailscale serve --service=svc:liquid-sync --https=443 http://127.0.0.1:5984` (check the exact form against `tailscale serve --help` on the host first).
- [x] 5. From the Mac: the 401, the ok and the refused-port checks over the Service URL.
- [x] 6. Create the test database and user with the runbook's steps, then point the Mac's test vault at the HTTPS URL and sync.
- [x] 7. iPhone: new empty vault, install LiveSync, connect, fetch from remote, then one edit in each direction.
- [x] 8. Write the runbook sections and the README line; record results in the PR.
- [x] 9. Run `sdlc verify`. Leave the hand install running for 0019.
