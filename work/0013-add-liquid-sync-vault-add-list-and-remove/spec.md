---
id: 0013
title: Add liquid-sync vault add and list
stage: spec
from: intent.md
---
# Spec: Add liquid-sync vault add and list

## Areas of concern
- [x] **This departs from the accepted intent: `vault add` writes no LiveSync documents.** The intent says `vault add` "does LiveSync's database initialisation as the server admin". But LiveSync 1.0.52 (the pinned commit's `manifest.json`) keeps nothing in the remote database that a member can't write itself (see Open questions, answered from source). The milestone (`_local/obsydian_livesync_milestone`), the security seed (`_local/obsidian_livesync_sync_parameters`) and the version document (`obsydian_livesync_version`) are all created lazily by the first client that connects. A member can write `_local` and ordinary documents, as 0003 saw (201s).

  0003 hit only two admin-only steps, and neither is a document write:
  - **Check server requirements** reads `/_node/_local/_config`.
  - **Overwrite Server** and **Rebuild** run `tryResetRemoteDatabase`, which destroys the database and recreates it. The recreated database has admin-only `_security`.

  Pre-written documents can't remove either step, and writing LiveSync's internal documents from bash would mean owning a format its author changes often (ADR 0002's reason against option (c)). What the intent wanted still holds: every device, the first included, joins as the member user, and the admin login never reaches a client. The way there changes. `vault add` creates the database, the user and `_security`, and nothing else. The first device joins the empty database as the member, writes LiveSync's bookkeeping and uploads its notes, and never presses Overwrite, Rebuild or Check server requirements. — **decided (owner, 2026-12-06):** accept this change. The intent's "initialisation" line is corrected to match. Pre-writing documents was rejected, and so was having the host initialise with the LiveSync CLI from the start: that would choose E2EE settings centrally and need the passphrase on the host. It stays as the fallback only.
- [x] **Unproven: the plugin's first-device flow on an empty database.** The source shows the document writes work as a member. It can't show whether the onboarding UI lets the first device, with notes, join and upload without Overwrite or Rebuild on a database with no milestone yet. 0003 and 0005 proved a first device with notes, but only through Overwrite as the admin, and both of LiveSync's rebuild paths destroy the database. — **decided (owner, 2026-12-06):** an owner's manual gate in the build, like 0003 step 7, on fixture vaults only (AC11). If the UI asks for anything admin-only as a member (Overwrite, Rebuild, a server check, or a "Create or connect to database" step that fails without admin rights), the fallback keeps the admin off clients: the host initialises the database as the admin with the pinned LiveSync CLI from 0019, then `vault add` re-applies `_security`. That fallback reopens this spec rather than being built quietly.
- [x] **The first device may bring notes.** What LiveSync does with a first device's local notes when it joins an empty remote as a member isn't established. — **decided (owner, 2026-12-06):** don't require an empty first device. AC11 proves a first device with fixture notes joining as the member and uploading them, and a failure there is the fallback's trigger. Later devices still start from a new empty vault and fetch. The runbook says to test with a fixture copy and never a real vault: bringing in a real vault with backup and verification is still Phase 4's `migrate in`.
- [x] **New permissions (baseline 7).** Each vault gets one CouchDB user, `org.couchdb.user:<vault>`, with `roles: []`. It's not a server admin, and its only grant is `members.names: ["<vault>"]` on its own database. It can read and write documents there. It can't write design documents, read other databases, list databases or read the server config. `vault add` itself uses the server admin from `couchdb.env`, which it already needs to create databases. — **decided (owner, 2026-12-06):** accept. AC10 proves the confinement against a local stack.
- [x] **The password is printed, so the terminal is the only safe place for it.** "Print once, store nothing" leaks if stdout is captured: a pipe, a file, the journal, or a command run through Claude Code's `!` prefix (its output goes into the conversation). — **decided (owner, 2026-12-06):** two modes. Interactive (the default) generates the password and prints it only when stdout is a terminal, refusing otherwise before any change. Apply mode (`--password-stdin`, R14) takes the password from the host tool's secret store on stdin and prints none, so an unattended apply can create and maintain vaults. Nothing is ever printed to stderr, logs or `--dry-run` output. The user-facing doc says to run interactive `vault add` in your own terminal, never through an agent.
- [x] **A lost or unshown password.** Nothing is stored, so if an interactive run dies after the user is created and before the password is shown (a narrow window), or the owner loses it, an interactive re-run reports the user as present and doesn't reset it. — **decided (owner, 2026-12-06):** apply mode covers it. `vault add <vault> --password-stdin` with a new password converges the user to that password (R14). No separate reset command is needed.
- [x] **The ID key is a second secret a joining device needs.** With E2EE and Obfuscate Properties on, the first device generates an ID key. Every later device needs its recovery code (`sls-id-v…`), or sync fails with "The remote document IDs do not match the configured ID key" (0005). `vault add` can't provide it: the key is generated on a client. — **decided (owner, 2026-12-06):** the join runbook carries 0005's recovery-code steps for the second and later devices. 0014's setup URI removes this step at M2.
- [x] **Apply mode puts the vault's password in the host tool's secret store.** That's a second copy of a client credential outside your password manager, which ADR 0002 already accepts for the archiver's secrets on the host. The password reaches `vault add` on stdin only, never in argv or the environment, and `vault add` never echoes it. — decided (owner, 2026-12-06): apply support is in this item. The host tool's side (where it keeps the secret, how it calls `vault add`) is the host tool's work, not this repo's.
- [x] **A changed password locks out every joined device at once.** In apply mode, a rotated or wrong secret in the host tool updates the user, and every device's stored password stops working until it's re-entered. — decided: this is what converging means, and the next apply with the right secret restores it. The runbook says that changing the secret means re-entering it on every device, and `vault add` says "password updated" whenever it happens.
- [x] **Builds on merged work only.** 0012 (the CLI, `lib/common.sh`, the stubbed-podman test pattern) is merged. 0003's runbook flow and 0005's phone join are the source for the procedures. 0021 later extends `vault add` with the archive mirror and its users. It depends on this item, not the reverse, so no `sdlc dep` is needed here.

## Requirements
- R1: `./liquid-sync vault add <vault>` and `./liquid-sync vault list` exist. `vault` with no subcommand, `vault --help`, `vault add --help` and `vault list --help` print usage on stdout and exit 0, as the top level does. An unknown subcommand or argument exits 2 with usage on stderr. The top-level `--help` lists `vault`.
- R2: A vault name matches `^[a-z][a-z0-9-]{0,47}$`. Anything else is refused with exit 2 before any request reaches CouchDB. These names are refused too, because the vault's user would clash with an existing or planned CouchDB user:
  - a name equal to `COUCHDB_USER`, since a config-defined admin has no `_users` document to detect
  - `archiver` and `replicator`
  - any name ending in `-archive`, `-archiver` or `-replicator`, reserved for 0021's mirrors and users
- R3: `vault add <vault>` leaves CouchDB with a database named `<vault>`, a user `org.couchdb.user:<vault>` with `type: user` and `roles: []`, and the database's `_security` set to `{"admins":{"names":[],"roles":[]},"members":{"names":["<vault>"],"roles":[]}}`. It writes no other document.
- R4: In interactive mode, when `vault add` creates the user, it generates a random 32-character alphanumeric password from `/dev/urandom`, the way `init` does, so it can be typed. It prints the password once on stdout together with what a device needs to join by hand: the server URL, the database name, the user name, and a pointer to the join runbook. It stores the password nowhere.
- R5: The password, generated or supplied, never appears in argv, the environment, stdout in apply mode, stderr, `--dry-run` output, a file, or a log. In interactive mode, when stdout isn't a terminal and the user doesn't exist yet, `vault add` refuses with a non-zero exit and an explanation, before any write.
- R6: `vault add` is idempotent in both modes. On a vault that's already complete (in apply mode, including the user's password already matching the supplied one) it makes no writes, reports each part as already in place, prints no password, and exits 0. Interactive mode never changes an existing user's password. It repairs exactly one case: the user exists with no roles, and the database's `_security` is the empty admin-only default, which is what a client's Overwrite Server leaves. It rewrites `_security` to R3's and says so.
- R7: `vault add` never changes something it doesn't own. It refuses when any of these hold. A refusal found by the reads comes before any write and exits 2. The one found after a write (the 412 re-check) exits 1.
  - the database's `_security` is neither R3's exactly nor the empty default (any other name or any role, in members or admins, including `admins.names: ["<vault>"]`)
  - the database exists, the user doesn't, the database holds documents (`doc_count` > 0), and its `_security` isn't exactly R3's. A database it never created isn't adopted. With R3's `_security` the database is evidently a vault whose user was lost (a `_users` restore, a deleted user), so the user is created again.
  - the user exists with any role
  - in apply mode, the password needs updating and the user document holds fields other than `_id`, `_rev`, `name`, `type`, `roles` and CouchDB's own password fields (`password_scheme`, `iterations`, `derived_key`, `salt`, `pbkdf2_prf`), since the whole-document `PUT` would drop them
  - `PUT /<vault>` answers 412 (another writer created it in the meantime) and a fresh read of `_security` fails these checks

  It never reads, changes or deletes the database's documents.
- R8: `--dry-run` (global or after `vault add`) does only reads. It prints each step it would take, generates no password, and doesn't need a terminal. Where a real run would refuse because stdout isn't a terminal, it prints that as a step. With `--password-stdin` it reads the password and reports whether it would update it.
- R9: `vault list` prints one line per vault: the name and its document count. A database counts as a vault when its `_security.members.names` is exactly `["<db name>"]` and the user `org.couchdb.user:<db name>` exists with no roles. System databases (`_users`, `_replicator`) and anything else are left out. With no vaults it prints a one-line note and exits 0. It prints no secrets.
- R10: Both subcommands read the admin credentials from `couchdb.env` the way `init` does (`COUCHDB_URL`, default `http://127.0.0.1:5984`), and pass them to curl on stdin. They fail with a clear message, and exit non-zero, when `couchdb.env` is missing, CouchDB can't be reached or refuses the admin login, or any CouchDB call returns an unexpected status. A failed request is never reported as success.
- R11: The server URL that `vault add` prints is `LIQUID_SYNC_PUBLIC_URL` if it's set, else `COUCHDB_URL`'s value. `couchdb.env.example` doesn't change; `--help` documents the variable.
- R12: `docs/runbooks/add-device.md` (new) covers joining a device by hand to a vault made by `vault add`:
  - the first device: E2EE on, the member login, never Overwrite, Rebuild or Check server requirements; with notes only from a fixture copy until `migrate in` exists
  - later devices: a new empty vault, join an existing setup, fetch from remote, and import the ID-key recovery code
  - setting a new password: `vault add <vault> --password-stdin`

  `docs/runbooks/local-sync-test.md`'s database and user setup points to `vault add` instead of its curl steps. README lists the commands.
- R13: A device joined by hand per R12, with the member login only, syncs edits both ways with another joined device. The admin login is never entered on a client.
- R14: `vault add <vault> --password-stdin` (apply mode) reads the password from the first line of stdin, exactly as written: leading and trailing spaces are kept, a missing final newline is fine, and anything after the first line is ignored. Before any request, it refuses (exit 2) when stdin is a terminal, or when the password is shorter than 16 bytes or holds anything but printable ASCII (0x20 to 0x7e; so tabs, CR, DEL and non-ASCII bytes are all refused). It needs no terminal on stdout and prints no password. It makes CouchDB match the declared state: it creates whatever R3 lists that's missing, with the supplied password. When the user exists, it checks the supplied password by authenticating as the user against `/_session`, which answers 200 or 401 whatever state the database or `_security` is in. If that fails with 401, it sets the user's password to the supplied one, keeping `roles: []`, and says "password updated". The check is point-in-time; a stale CouchDB auth cache can at worst cause one extra or one skipped update, which the next apply corrects, so the run doesn't re-verify after writing. All of R2, R6 and R7 apply unchanged.
- R15: A real `vault add` run that exits 0 ends with exactly one line, `vault add: changed` or `vault add: unchanged`, so an apply can report changed or ok without parsing the rest. A dry run ends with `vault add: would change`, `vault add: unchanged`, or `vault add: would refuse` (when a real run would refuse). A run that fails or refuses prints no such line. Exit 1 after a write means the vault may be partly done; re-running is always safe, because every step reads before it writes.

## Design
**CLI shape.** `liquid-sync`'s `main` gains a `vault` case that dispatches to `cmd_vault` with `add`, `list` and `--help`, in the style of `cmd_init`'s argument loop. Help texts are heredocs like `usage_init`. The existing global `--dry-run` sets `dry_run=1`, and `vault add` also accepts `--dry-run` after its name.

**Shared helpers (`lib/common.sh`).**
- `couch_req METHOD URL PATH [curl args]`, a generalisation of `couch_get`, prints the body and returns the HTTP status separately (`-w '%{http_code}'` to a separate stream or a trailing line split off by the caller). Credentials always go on stdin through `--config -`.
- A request body that holds the password goes in the same stdin config as a `data-binary = "…"` line, escaped with the existing `escape` helper. That's the runbook's pattern, so the password is never in argv. Every request with a JSON body sends `Content-Type: application/json`; CouchDB answers 415 without it, and the test stub rejects a body without it.
- The admin-credential loading and wait that `cmd_init` does in step 3 moves into a helper both commands use, minus the wait. `vault` commands do one `/_up` check and fail at once if it isn't 200.

**Two modes.** Interactive (the default) generates the password and shows it once on a terminal. Apply (`--password-stdin`) reads it from stdin, which is the host tool's secret store, and shows nothing. The steps are the same; the mode changes steps 1, 3, 4, 5, 6, 9 and 10.

**`vault add <vault>` steps.** All reads happen before any write, and the user is created or updated last, so in interactive mode the password is printed straight after the one write that makes it real:
1. Check the name's syntax (R2's regex and reserved names). In apply mode, refuse a terminal on stdin, read the first line with `IFS= read -r pw || [ -n "$pw" ]`, and check it under the C locale (R14). Load `couchdb.env` (R10), which makes no request. Check the name against `COUCHDB_USER`. Only then `GET /_up`, which must be 200. Every refusal in this step comes before any request to CouchDB.
2. `GET /<vault>`: 200 means the database exists (note `doc_count`), 404 means it doesn't. If it exists, `GET /<vault>/_security`.
3. `GET /_users/org.couchdb.user:<vault>`: 200 means the user exists (note `_rev`), 404 means it doesn't. In apply mode with an existing user, `GET /_session` with Basic auth as the user, with the supplied password in the stdin curl config: 200 means it matches, 401 means it differs. Any other status fails (R10). Unlike a database request, this doesn't depend on the database existing or on `_security`, so it works in the R6 repair and the lost-database cases.
4. Apply R7 to what steps 2 and 3 read, and refuse on any failure. Decide the writes: create the database if it's missing; write `_security` if the database is new, or if it's the empty default and the user is new or the R6 repair applies; create the user if it's missing; in apply mode, update the password if it differs.
5. With `--dry-run`, print the writes from step 4 (including "would update password") and stop with R15's dry-run line. In interactive mode, when the user would be created and stdout isn't a terminal, print "would refuse: not a terminal" and end with `vault add: would refuse`.
6. In interactive mode, if the user is to be created and stdout isn't a terminal (`[ -t 1 ]` fails), refuse now, before any write (R5).
7. `PUT /<vault>` if it's missing. 201 or 202 means created. 412 means another writer got there first: re-read `_security` and `doc_count`, and apply R7 again before going on.
8. `PUT /<vault>/_security` with R3's body, if step 4 decided so. CouchDB accepts a member name whose user doesn't exist yet.
9. If the user is missing: take the password (generated in interactive mode, supplied in apply mode), `PUT /_users/org.couchdb.user:<vault>` with `{"name","password","roles":[],"type":"user"}`. On 201 or 202, interactive mode prints the join details and the password at once (R4); apply mode prints "user created". A 409 means a race: report the user as present, print no password, and in apply mode fail so the next apply re-checks.
   In apply mode, if the password differs: `PUT` the same document with its `_rev`, `name`, `type`, `roles: []` and the new password. A 409 means the document changed underneath, so fail rather than retry. Every joined device then has a stale password and must re-enter it; the runbook says so (see Areas of concern).
10. If no user was created or updated, print "user exists, password unchanged" with the runbook pointer. End with R15's line.

**A seam for 0021.** Each step is its own function (`vault_add_check_*`, `vault_add_write_*`), and the read, decide and write phases are separate. 0021 then adds the mirror, its users and `settings.json` as further check and write steps without reshaping these.

The JSON parsing that steps 2, 3 and `list` need is deliberately small. Responses come from CouchDB and are compact, so `grep`/`sed` on the exact fields are enough. That keeps to bash and curl, the tools `init` already uses: CLAUDE.md's boring-tech rule wants an ADR before jq or Python become a dependency. The plan pins the exact patterns, and the stub-curl tests feed them CouchDB's real response shapes.

**`vault list`.** `GET /_all_dbs`, skip names starting with `_`. For each remaining name, `GET /<db>/_security`, and keep it when the members' names are exactly `["<db>"]` and `GET /_users/org.couchdb.user:<db>` shows a user with no roles. Then `GET /<db>` for `doc_count`. Print `name<TAB>docs` lines with a header, or `no vaults` when there are none. It's one request per database, which is fine at personal scale.

**Validation and injection (baseline 3).** The name regex is checked before any URL or JSON is built from it. Because it allows only `[a-z0-9-]`, it needs no URL or JSON escaping. A generated password is alphanumeric. A supplied one may hold any printable character, so it's JSON-escaped (`\` and `"`) for the body, then escaped with `escape` for curl's config syntax. The admin credentials go through `escape` as today.

**Output.** Progress lines go to stdout through `info`, and errors to stderr through `die`. R15's final line is the last thing on stdout. Exit codes: 0 for success, 1 for a failure (possibly after a partial write, see R15), 2 for usage or a refusal before any write.

**Keeping the password out of argv and the environment.** It only ever passes through bash builtins (`read`, `printf`) and the stdin curl config. The variable is never exported, and the script never turns on `set -x`.

**Tests (`test/liquid-sync-vault.sh`, run by `sdlc verify`).** These follow `test/liquid-sync-init.sh`:
- a temp dir under `/tmp` with a guarded cleanup
- a copy of the scripts
- a fake `couchdb.env` with fake credentials
- a stub `curl` first on `PATH`. The stub logs its argv and its stdin (with the fake credentials and any password, so the test can check where they appear), and answers from a per-case table of status and body that mimics CouchDB's real responses.

No real CouchDB, no running stack, no real env file. The TTY path runs under `script(1)` (BSD and util-linux syntaxes differ, and the test picks by `uname`). The non-TTY path is a plain redirect. If `script` is missing, the test fails with a message naming it, rather than skipping. A skip would quietly drop AC3.

**Local-stack check (build step, not in verify).** This is AC10, run once during the build against `./liquid-sync init`'s local stack with a throwaway vault name. It probes the member's confinement with curl, as 0003's runbook did, then tears down with the admin curl steps.

**Owner's gate (build step).** This is AC11, on fixture copies, against either the local stack or the production Pi.

**Rollback.** Revert the merge. Vaults created with `vault add` are plain CouchDB databases and users. They keep working without the command, and the runbook's teardown steps remove them.

## Acceptance criteria
- AC1 (0013 R1): `test/liquid-sync-vault.sh` case "help and dispatch": `vault`, `vault --help`, `vault add --help` and `vault list --help` exit 0 with usage on stdout. `vault bogus` and `vault add a b` exit 2 with usage on stderr. Top-level `--help` lists `vault`.
- AC2 (0013 R2): case "names": `Ab`, `1a`, `a_b`, `a/b`, an empty name, a 49-character name, `notes-archive`, `notes-archiver`, `notes-replicator`, `archiver`, `replicator`, and the fake `COUCHDB_USER` (`admin`) each exit 2, and the stub curl log is empty. `notes` and `my-vault-2` pass validation.
- AC3 (0013 R3, R4): case "fresh add" under `script(1)`, where the stub says that nothing exists. It checks:
  - the writes are, in order, `PUT /notes`, `PUT /notes/_security` with R3's body, and `PUT /_users/org.couchdb.user:notes` with `roles:[]` and `type:user`, each with a JSON content type where it has a body
  - stdout holds the URL, `notes`, the user name and a 32-character alphanumeric password
- AC4 (0013 R5): case "no secrets in argv or stderr": the generated password and the fake admin password appear in no logged argv and not in stderr. Case "not a terminal": with stdout redirected and no user, it exits non-zero, the stub log shows no PUT, and no password appears anywhere.
- AC5 (0013 R6, R15): case "re-run": the stub says all three parts exist and match. There is no PUT, the output says each part is in place and "password unchanged", no password is printed, the last line is `vault add: unchanged`, and it exits 0. Case "repair": the database and user exist but `_security` is the admin-only default. Exactly one PUT is made, to `/_security`, and the output says so.
- AC6 (0013 R7): each of these cases refuses, makes no PUT, and exits non-zero:
  - "foreign member": `_security` names member `alice`
  - "role grant": `_security` has `members.roles: ["staff"]`
  - "vault as db admin": `_security` has `admins.names: ["notes"]`
  - "not ours": the database exists with `doc_count` 3 and default `_security`, and there's no user
  - "user with role": the user has `roles: ["_admin"]`
  - "412 race": `PUT /notes` answers 412, and the re-read `_security` names `alice`
- AC7 (0013 R8): case "dry run" (global and per-command): only GETs are logged, the output names each step it would take, and no password appears. Case "dry run, not a terminal": the same with stdout redirected, on a fresh vault. It exits 0, prints "would refuse: not a terminal", and ends with `vault add: would refuse`.
- AC8 (0013 R9): case "list": the stub's `_all_dbs` returns `_users`, `_replicator`, `notes`, `notes-archive` (members archiver and replicator) and `other` (no members). The output lists only `notes` with its `doc_count`. A database `ghost` whose members are `["ghost"]` but which has no user isn't listed. Case "list empty" prints `no vaults` and exits 0.
- AC9 (0013 R10, R11): case "errors": a missing `couchdb.env`, `/_up` 401, and a 500 on the user PUT each exit non-zero with a message, and none prints a success line. Case "public URL": with `LIQUID_SYNC_PUBLIC_URL=https://example.invalid` the printed URL is that value.
- AC10 (0013 R3, R13, local-stack build step): against the local stack, `./liquid-sync vault add sync-check` run in a terminal, then as the member (credentials on stdin):
  - `GET /sync-check` returns 200
  - `PUT /sync-check/probe` returns 201
  - `PUT /sync-check/_design/x` returns 403 (or 401)
  - `GET /_all_dbs` returns 401
  - `GET /_node/_local/_config` returns 401
  - `GET /<another db>` returns 403
  - `GET /_session` as the member returns 200, and 401 with a wrong password
  - a second `vault add sync-check` makes no changes
  - `vault list` shows `sync-check`

  The results go in the PR, with no credentials.
- AC11 (0013 R12, R13, owner's gate): following `docs/runbooks/add-device.md` on fixture vaults only, after a fresh `vault add`:
  - the first device (Mac) joins as the member with a fixture copy that has notes, without Overwrite, Rebuild or Check server requirements, and its notes upload
  - every onboarding step the first device passes through (including any "Create or connect to database" step) succeeds as the member. Each step is ticked pass or fail, and any admin-only prompt reopens this spec.
  - a note created on it afterwards reaches the database
  - a second device (iPhone, a new empty vault, with the ID-key recovery code) receives them
  - edits sync both ways
  - `scripts/check-couchdb-config` still passes

  The owner records the ticked checklist in the PR, with no secrets.
- AC12 (all): `sdlc verify` ends with `verify: PASS` (shellcheck covers the new code, and `scripts/run-tests` runs `test/liquid-sync-vault.sh`).
- AC13 (0013 R5): `git diff main | grep -iE 'password|passphrase|ts\.net|sls-id-v'` shows only placeholder text, variable names and fake test values.
- AC14 (0013 R14, R15): cases in apply mode (`--password-stdin`, stdout redirected, no `script`):
  - "apply fresh": nothing exists. Three PUTs in AC3's order, and the user body carries the supplied password. No password is on stdout or stderr. The last line is `vault add: changed`.
  - "apply converged": everything exists, and the stub answers 200 to `GET /_session` as the user. No PUT, and the last line is `vault add: unchanged`.
  - "apply new password": the stub answers 401 to `/_session` as the user. Exactly one PUT, to the user document with its `_rev`, `roles: []` and the new password. The output says "password updated", and the last line is `vault add: changed`.
  - "apply bad password": an empty line, 15 bytes, a tab, a trailing CR, DEL, a non-ASCII byte, and a terminal on stdin each exit 2 with no stub calls. Exactly 16 printable bytes pass.
  - "apply exact line": a password with a leading and a trailing space, sent with no final newline, reaches the stub's body unchanged. A second stdin line is ignored.
  - "apply repair": the user exists, `_security` is the default, and the password differs. `/_session` gives 401; one PUT goes to `_security` and one to the user, and the last line is `vault add: changed`.
  - "apply lost database": the user exists and the database is missing. `/_session` gives 200; PUTs go to the database and `_security` only.
  - "apply lost user": the database holds documents with R3's `_security`, and the user is missing. One PUT, to the user.
  - "apply create race" and "apply update race": a 409 on the user PUT exits 1, prints no password and no R15 line, and doesn't retry.
  - "apply extra fields": the password differs and the user document has an extra field. It refuses with exit 2 and makes no PUT.
  - "apply quoting": a password holding `"` and `\` reaches the stub's body as valid JSON that decodes to the same string. It appears in no argv.
  - "apply dry run": with `--dry-run`, only GETs, and the last line is `vault add: would change` for a differing password. In interactive mode, a dry run without a terminal on a fresh vault ends `vault add: would refuse`.

## Open questions
- [x] What exactly does LiveSync write when it initialises a database (version document, `_local` milestone, design documents)? Can `vault add` write it with curl at the pinned LiveSync commit, or does it need the pinned LiveSync CLI? — answered from source, not by a run. I read the pinned plugin (`70899e2`, `manifest.json` 1.0.52, `package.json` → `@vrtmrz/livesync-commonlib` 0.7.0) and the commonlib 0.7.0 package source:
  - The milestone `_local/obsydian_livesync_milestone` is built and `put` by `ensureRemoteIsCompatible` when it's absent (`pouchdb/LiveSyncDBFunctions.js`: no `_rev`, so `writeMilestone` is true).
  - The security seed `_local/obsidian_livesync_sync_parameters` is created on not-found by `createSyncParamsHandler` (`replication/SyncParamsHandler.js`) from `getInitialSyncParameters` (`replication/couchdb/LiveSyncReplicator.js:237`).
  - The version document `obsydian_livesync_version` is put by `pouchdb/negotiation.js`.
  - No design documents are written.
  - `tryResetRemoteDatabase` (`LiveSyncReplicator.js:1512`) calls `db.destroy()`, and both rebuild paths in `serviceModules/Rebuilder.js` call it. `tryCreateRemoteDatabase` without a reset is commented out there.

  So there's nothing `vault add` must pre-write, and a member can write all of it. This doesn't cover the plugin's onboarding UI, the Concerns' second item, which AC11 proves.
- [x] When the first device turns E2EE on, does LiveSync need to write anything a member can't? 0003's member test ran on a database the admin had already initialised. — answered from source, with the same reading as above: E2EE adds the security seed (a `_local` document) and encrypted ordinary documents, and both are member-writable. 0003 already saw `_local` and `_bulk_docs` writes return 201 as a member. The settings the first device chooses (E2EE, obfuscation, ID derivation) are recorded in the milestone's `tweak_values` as the preferred set, which later devices must match. That's why the ID-key recovery step is in R12. AC11 confirms it end to end.
- [x] What's the server URL that `vault add` prints: the stable Tailscale name on a host and `http://127.0.0.1:5984` locally? Where does it get that name? — `LIQUID_SYNC_PUBLIC_URL` if it's set, else `COUCHDB_URL` (R11). On the Pi, the owner sets it in the shell or the host tool's environment. It isn't a secret, so it doesn't go in `couchdb.env`. No machine or tailnet name enters the repo.
- [x] Does `vault list` need a marker on each database to tell liquid-sync vaults apart from others, such as `<vault>-archive` mirrors once 0021 lands? — no marker document. A vault is a database whose only member is a user of the same name (R9). 0021's mirrors have the archiver and replicator users as members and a reserved `-archive` suffix (R2), so they never match.

## Standards applied
- sdlc:security-baseline:
  - 1, secrets: the password is printed only to a terminal in interactive mode and never in apply mode; never in argv, the environment, logs or files
  - 3, input: the name regex is checked before any URL or JSON is built; no string-built shell
  - 7, permissions: the per-vault user and its grant are listed under Areas of concern
  - 8, fail closed: refuse before writes, and no success on an unexpected status
- CLAUDE.md:
  - bash with `set -euo pipefail`, shellcheck, idempotent, `--help`, `--dry-run`
  - one database per vault
  - secrets in env files and never printed in logs
  - tests in their own temp dir with fake credentials, never the stack
  - "clients are sacred" (fixture notes only on the first device until `migrate in`, no Overwrite)
  - "boring tech" (bash and curl only, no jq or Python)
- Stack: `generic`, so there's no stack skill. There are no repo-local skills.
