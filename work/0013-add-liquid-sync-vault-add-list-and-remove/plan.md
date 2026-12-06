---
id: 0013
title: Add liquid-sync vault add and list
stage: plan
from: spec.md
---
# Plan: Add liquid-sync vault add and list

## Files that change
- `lib/common.sh` (edit): adds the shared CouchDB and JSON helpers that `vault` needs:
  - `couch_req`: any method, body and status, credentials on stdin
  - `load_admin_env`: reads `couchdb.env`
  - small field extractors for CouchDB's compact JSON
  - `json_escape`
  - `security_class`: sorts a `_security` object into ours, default or foreign
- `liquid-sync` (edit): the `vault` dispatch, `cmd_vault`, `vault add` (interactive and apply modes), `vault list`, their help texts, and `vault` in the top-level usage. `cmd_init` switches to `load_admin_env`, which takes a message prefix, so `init`'s messages keep their `init:` wording.
- `test/liquid-sync-vault.sh` (new, executable: `chmod +x`, or `scripts/run-tests` refuses it): every stubbed case for 0013 AC1 to AC9 and AC14. A stub `curl` is generated in the test's temp dir, and `script(1)` provides the terminal cases.
- `docs/runbooks/add-device.md` (new): joining a device by hand (0013 R12): the first device, later devices with the ID-key recovery code, and setting or rotating a password with `--password-stdin`. A rotated password means re-entering it on every device.
- `docs/runbooks/local-sync-test.md` (edit): the setup's database and user curl steps become `./liquid-sync vault add livesync-test`. The confinement probes and the teardown stay.
- `README.md` (edit): `vault add` and `vault list` move from "planned" to "available", with one line each on interactive and `--password-stdin` use.

## Order of work
Each step leaves `sdlc verify` green. Tests land with the code they prove.

**Local-stack safety.** Steps 1 and 8 cite this; anything that touches a running CouchDB does all of it first:
- Refuse to go on unless `COUCHDB_URL` is unset or `http://127.0.0.1:5984`, and `podman ps` shows `liquid-sync-couchdb` from this checkout's compose project.
- Bring the stack up with `./liquid-sync init`. Never point at the production Pi, or at a stack that holds real vaults.
- Set a `trap` that deletes every throwaway database and user the step creates, so they go even if a probe fails.
- Admin credentials reach curl on stdin. Use `podman exec` with the container's `$COUCHDB_*` if the secrets hook blocks reading `couchdb.env`.

- [x] 1. **Shared helpers in `lib/common.sh`, and `init` on them.**
  - First, settle the one fact the classifier depends on. Following **Local-stack safety** above (its `trap` deletes `shape-probe`), `PUT /shape-probe`, then `GET /shape-probe/_security`, then `DELETE /shape-probe`, all as the admin with credentials on stdin. Record CouchDB 3.5's default `_security` body in this plan. If the stack can't run, keep both shapes below and treat step 8 as the rework point.
  - Recorded (2026-12-06, local stack, `couchdb:3.5`): a new database's `_security` is `{"members":{"roles":["_admin"]},"admins":{"roles":["_admin"]}}`. After a PUT of 0013 R3's body, GET returns it admins-first, exactly as written. Also captured for the stub's fixtures: `PUT` on an existing database is `412 {"error":"file_exists",…}`; a user document comes back as `{"_id","_rev","password_scheme","pbkdf2_prf","salt","iterations","derived_key","name","roles","type"}` in that order; `GET /_session` as a member is 200 with the right password and `401 {"error":"unauthorized",…}` with a wrong one; `GET /<db>` holds `doc_del_count` and nested `sizes`, `props` and `cluster` objects, so `json_num` anchors on the quoted key.
  - `couch_req AUTH_LINE METHOD URL PATH [EXTRA_CONFIG]`:
    - takes the curl `user = "…"` line as an explicit argument, so the admin's line (`$COUCH_AUTH`) or a member's line built inside a function in a `local` variable can be passed without exporting anything. No password ever enters curl's environment.
    - writes `AUTH_LINE`, then `EXTRA_CONFIG` (for example a `data-binary = "…"` line and `header = "Content-Type: application/json"`), to curl with `printf` on `--config -`
    - runs `curl -sS --max-time 10 -X METHOD -w '\n%{http_code}' --config - URL/PATH`. It never uses `-f`, so error bodies are kept.
    - prints the response body, then the HTTP status on its own last line (the pattern `check-couchdb-config` uses)
    - returns non-zero when curl itself fails. Callers then split off the last line, and anything that isn't three digits is a failure: they `die`. A missing status is never read as success.
  - `load_admin_env ROOT PREFIX`: sets `ADMIN_USER` and `COUCH_AUTH` (shell variables, not exported) from `couchdb.env` through `env_value`. It fails like `init` does today on a missing file or empty values, with `PREFIX` (`init:`, `vault add:`) in the message, and makes no request.
  - Extractors, all on CouchDB's compact one-line JSON, printing nothing when the field is absent:
    - `json_num FIELD` (`doc_count`)
    - `json_str FIELD` (`_rev`)
    - `json_list OBJ LIST` (for example `members` `names`) prints the list's raw inner text
  - `json_escape` (backslash first, then `"`), used before `escape` for curl.
  - `random_password`, `init`'s generator moved here in this step rather than step 4, so `init` switches to it in the same refactor.
  - `user_no_roles BODY` and `user_extra_keys BODY` for the user document (a flat object with exactly one `"roles":[]`; the 0013 R7 key check), here beside the other extractors rather than in `liquid-sync`.
  - `security_class VAULT BODY` prints `ours`, `default` or `foreign`:
    - first, the whole body must match a strict shape: an object of at most `admins` and `members` (each at most once), each an object of at most `names` and `roles` (each at most once), each an array of plain strings with no `\`. Anything else, including any other key, means `foreign`. (Built as an anchored whole-body regex rather than the key scan first planned: it also refuses duplicate keys and nested values, which a key scan misses.)
    - `ours`: exactly 0013 R3's lists, where a missing list (or a missing `admins`, or `{}`) counts as `[]`
    - `default`: every `names` list is empty and every `roles` list is `[]` or `["_admin"]`. That covers both `{}` and CouchDB 3's `{"members":{"roles":["_admin"]},"admins":{"roles":["_admin"]}}`.
    - anything else is `foreign`. That includes a body with a `\` or nested braces the extractor can't read: unparseable fails closed.
  - Replace `cmd_init`'s inline credential block with `load_admin_env`. `test/liquid-sync-init.sh` must pass unchanged.
- [x] 2. **Dispatch, help and names (0013 AC1, AC2).**
  - `main` gains `vault)`. `cmd_vault` handles `add`, `list`, `--help`, and no argument (usage, exit 0).
  - Add `usage_vault`, `usage_vault_add` (documents `--dry-run`, `--password-stdin`, `COUCHDB_URL` and `LIQUID_SYNC_PUBLIC_URL`) and `usage_vault_list`.
  - `vault_name_ok NAME`, a predicate that returns 0 or 1 and prints nothing: R2's regex through bash `[[ =~ ]]` under `local LC_ALL=C`, plus the reserved names and suffixes. `vault_check_name` wraps it and exits 2 with a message. `vault list` uses the predicate.
  - The `COUCHDB_USER` comparison runs after `load_admin_env`, before any request.
  - Write `test/liquid-sync-vault.sh` and `chmod +x` it. It has `new_tree` like the init test, plus a fake `couchdb.env` (`COUCHDB_USER=admin`, a canary password). The stub `curl` script:
    - reads its argv (`-X`, the URL) and all of stdin
    - logs one line per call to `calls.log`: method, path, the user from the `user =` line, and whether a Content-Type header was present
    - appends its complete argv to `argv.log` and its whole inherited environment (`env`) to `env.log`, so the tests can grep both for every password: generated, supplied and the fake admin's (0013 R5)
    - keeps the raw stdin in `stdin.log` and the decoded body in `bodies.log`
    - answers from `$STUB_DIR`: files named after the method and path (with `@user` added for a non-admin login), each holding a status line and a body. Numbered variants (`.1`, `.2`) answer successive calls, so the 412 race can be scripted.
    - falls back to `404 {"error":"not_found"}`
    - answers 415 to a body sent without the JSON content type
    - prints body, newline, status, as `-w '\n%{http_code}'` would
  - Cases "help and dispatch" and "names".
- [x] 3. **`vault add` reads, decision and dry run (0013 AC6, AC7).**
  - Steps 1 to 5 of the spec's Design, as separate functions, starting with `vault_up`: `GET /_up` as the admin, where anything but 200 fails (0013 R10). `vault list` calls it too.
    - `vault_add_read_db`, `vault_add_read_security`, `vault_add_read_user`
    - `vault_add_decide`, which sets `want_db`, `want_security`, `want_user` and `want_password` and refuses per 0013 R7 with exit 2
    - `vault_add_report_dry_run`
  - The user document's key check for 0013 R7's last bullet strips the allowed keys (`_id`, `_rev`, `name`, `type`, `roles`, `password_scheme`, `iterations`, `derived_key`, `salt`, `pbkdf2_prf`) and refuses if any `"[^"]*":` remains, so a key with digits or hyphens can't slip through. It's only needed when the password must change.
  - `--dry-run` is accepted globally and after `add`.
  - The writes don't exist yet. Until step 4, a non-dry-run call that reaches the write phase dies with "not implemented", and no test reaches it.
  - Cases: every AC6 refusal (except the 412 race, which needs step 4), and AC7's dry-run cases, including "dry run, not a terminal" and its `vault add: would refuse` line.
- [x] 4. **Interactive writes (0013 AC3, AC4, AC5, AC9).**
  - `vault_add_write_db`: on 412, re-read and re-run `vault_add_decide`; a refusal there exits 1.
  - `vault_add_write_security`.
  - `vault_add_write_user`. It runs last, and its password comes from the `init` generator, moved into `lib/common.sh` as `random_password`.
  - The terminal check (`[ -t 1 ]`) comes just before the first write, only when a user will be created.
  - The join details use `LIQUID_SYNC_PUBLIC_URL`, else `COUCHDB_URL`. They're printed straight after the user PUT succeeds.
  - Then R15's final line.
  - Cases:
    - "fresh add" under `script(1)`. A helper `in_tty CMD…` runs `bash -c 'exec "$@" 2>"$ERR"' _ CMD…` inside the pty, so stderr goes to its own file and "nothing on stderr" can still be checked.
      - Darwin: `script -q /dev/null …`. Elsewhere: util-linux's `script -qec "$(printf '%q ' …)" /dev/null`.
      - `script`'s stdin must not hit EOF before the command ends. Feed it from a FIFO that the test holds open (`exec 9>fifo`) and closes only after `script` exits (`script … <fifo & wait $!; exec 9>&-`), so a slow runner can't truncate output.
      - While writing this step, run the case once on macOS and once under util-linux (in a container). If macOS's `script` rejects a FIFO stdin, run it with the test's inherited stdin instead. If neither works, the test fails with a clear message: no Python `pty` fallback without an ADR.
      - Done (2026-12-06): macOS's `script` rejects a FIFO on stdin ("tcgetattr/ioctl: Operation not supported on socket"), so on Darwin it gets `/dev/null`, and still waits for the command. util-linux keeps the held-open FIFO. The whole suite passed under util-linux 2.41.5 and bash 5.2 in a throwaway `couchdb:3.5` container (`--network none`, repo mounted read-only); Fedora's base image has no `script`, and there the terminal cases failed as designed rather than skipping. The in-pty wrapper writes the exit code to a file, and the test picks its UTF-8 locale from `locale -a`.
      - The output has `\r` stripped.
      - If `script` is missing, or is a variant without these options (busybox), the test fails, naming the need for BSD or util-linux `script`.
    - "no secrets in argv or stderr", "not a terminal", "re-run", "repair", the AC6 "412 race", "errors" and "public URL".
- [x] 5. **Apply mode (0013 AC14).**
  - `--password-stdin`: refuse when `[ -t 0 ]`. Read with `IFS= read -r pw || [ -n "$pw" ]` (a final line with no newline still counts). In a function with `local LC_ALL=C`, refuse `${#pw} -lt 16` and `*[!\ -~]*`. Bash's `read` drops NUL bytes, so a password containing NUL would be taken truncated. The runbook says the host tool's secret must be printable ASCII, which a generated secret always is.
  - The variable is never exported, the script never sets `-x`, and the password reaches curl only as an escaped config line.
  - Add `vault_add_read_session`: it builds the member's line with `curl_auth_line` into a `local` variable and passes it to `couch_req` as `AUTH_LINE` for `GET /_session`. 200 means a match, 401 means it differs, and anything else is a failure.
  - Add `vault_add_write_password`: `PUT` the user document with its `_rev`, `name`, `type`, `roles: []` and `password`. A 409 exits 1.
  - Apply mode prints "user created" or "password updated" and never the password.
  - Cases: every AC14 item, including the terminal-on-stdin refusal run under `script(1)`.
- [x] 6. **`vault list` (0013 AC8).**
  - Steps 2 to 6 landed as one commit: the step 2 test helpers only pass shellcheck once later cases use them, and the code was written in one pass. `vault_up` and the `--password-stdin` read arrived in step 2 rather than 3 and 5, since the name cases need a request to prove a name passed. Added beyond the Proof list: "apply session names no user" (a 200 from `/_session` whose `userCtx.name` isn't the vault is a failure, never a match: it's what an unapplied login returns) and AC9's "unreadable database body".
  - `vault_up`, then `GET /_all_dbs`. Split on `,` and keep only names that pass `vault_name_ok`, which drops `_users` and `_replicator`.
  - For each: `security_class` must be `ours`, the user must exist with `roles` `[]`, and `doc_count` comes from `GET /<db>`.
  - It prints a `vault<TAB>docs` header and rows, or `no vaults`.
  - Cases "list" (including `ghost` and `notes-archive`) and "list empty".
- [x] 7. **Docs.**
  - Write `docs/runbooks/add-device.md`, built from `local-sync-test.md`'s Mac checklist and iPhone section, changed to 0013's flow:
    - the first device uses the member login, with fixture notes only, and never Overwrite, Rebuild or Check server requirements
    - later devices start from a new empty vault, fetch, and import the ID-key recovery code
    - passwords: `--password-stdin` sets or rotates one, and a rotation means re-entering it on every device
    - the warning: run interactive `vault add` in your own terminal, never through an agent
  - Edit `local-sync-test.md`'s setup to use `vault add`.
  - Update README's CLI block.
  - Check: placeholders only (`<tailnet>`, `<password>`), no machine names.
- [x] 8. **Local-stack check (0013 AC10).**
  - Follow **Local-stack safety** above. Its `trap` covers both throwaway vaults.
  - Generate a throwaway password into a shell variable, never printed, and run `printf '%s\n' "$pw" | ./liquid-sync vault add sync-check --password-stdin`. The build runs without a terminal, so apply mode is the way in. Interactive mode's terminal output is covered by AC3 and by the owner's `vault add` in step 9.
  - Create a second throwaway vault, `sync-check-2`, the same way, for the "another database" probe (403). Run AC10's probes as the member with credentials on stdin, then a second `vault add` (`unchanged`), `vault list`, and `vault add sync-check --dry-run`.
  - Record the statuses in the PR. Confirm the default `_security` shape that step 1's `security_class` assumes, and fix the classifier and its test if CouchDB 3.5 differs.
  - Tear down both vaults (databases and users) with the admin curl steps.
  - Done (2026-12-06, local stack from this worktree, `couchdb:3.5`; `sync-check`'s password held `"`, `\`, and a leading and a trailing space). As the member of `sync-check`: `GET /sync-check` 200, `PUT /sync-check/probe` 201, `PUT /sync-check/_design/x` 403, `GET /_all_dbs` 401, `GET /_node/_local/_config` 401, `GET /sync-check-2` 403, `DELETE /sync-check` 401, `GET /_session` 200 (401 with a wrong password). A second apply-mode `vault add` reported every part in place and `vault add: unchanged`, and so did interactive mode with no terminal and `--dry-run`. `vault list` showed both vaults with their counts (1 and 0). Beyond AC10: with `sync-check-2`'s `_security` reset to CouchDB's default, the member got 403, and `vault add` restored it (one write, then 200); a new password through `--password-stdin` said "password updated" and logged in; a `_security` naming `alice` was refused with exit 2. `scripts/check-couchdb-config` still matched all 10 settings, and the teardown left only `_replicator` and `_users`. The default `_security` matched step 1.
  - This found a bug the stub had hidden: CouchDB ends every body with a newline, so the anchored shape checks saw `}\n` and a re-run refused its own vault as foreign. `req_as` now strips that newline, and the stub now ends its bodies with one, as CouchDB does. The "in place" lines now print in step order rather than after the writes.
- Before the gate (2026-12-06), from a review of steps 1 to 8:
  - `liquid-sync` starts with `unset -v` on every name that ever holds a password (`pw`, `pass`, `doc`, `auth`, `extra`, `s`, `resp`, `COUCH_AUTH`, `ADMIN_USER`). A name the caller exported stays exported when assigned, even as a function's local, so curl would inherit it. Case "R5 exported names" exports decoys of all of them and greps curl's environment; it fails without the `unset`.
  - A dry run that hits a refusal the reads found (0013 R7) prints `would refuse: <reason>`, ends `vault add: would refuse` and exits 0, reading 0013 R15's dry-run line as covering every refusal a real run would make. Case "AC7 dry run, refusal". Refusals before any request (name, password) still exit 2 in a dry run.
  - `add-device.md` gains pass/fail boxes that mirror 0013 AC11 one for one, and a run-in-bash note. `local-sync-test.md` no longer claims `vault add` works against a hand-installed host, which has no checkout.
- [ ] 9. **Owner's gate (0013 AC11). Pause here.**
  - The owner runs `./liquid-sync vault add <fixture vault>` in their own terminal, against the local stack or the production Pi, then follows `docs/runbooks/add-device.md` with a fixture copy that has notes.
  - The owner ticks every onboarding step pass or fail, as the member.
  - If any admin-only prompt appears, stop. The spec's fallback reopens 0013 and isn't built here.
  - The owner pastes the ticked checklist into the PR, with no secrets.
  - **Result (2026-12-06, the production Pi, LiveSync 1.0.54 from the community store, a fixture copy on the Mac): failed at `add-device.md` step 8, so 0013 reopens per the spec's fallback.** Steps 4 to 7 passed as the vault's user: the remote was reachable, and LiveSync created and stored its sync parameters as the member. It then reported `milestone-missing`, and the first-device flow offered no way on except overwriting the server from the local files (behind confirm checkboxes). The owner confirmed it. LiveSync reset its local database, scanned the 7 fixture files, then ran `Remote Database Destroy` and got `401 You are not a server admin`: "Error during vault initialisation process." Nothing was lost. The member couldn't destroy the database, which kept its `_security`, and the files on the Mac were untouched. `vault list` showed `fixture-test` with 1 document (likely LiveSync's version document) and no notes uploaded. The iPhone steps weren't reached. `fixture-test` stays on the Pi for the redesign.
- [ ] 10. **Finish.** Run `sdlc verify` (must end `verify: PASS`) and AC13's grep over `git diff main`, and record both in the PR.

## Risks
- **The riskiest step is 9, the owner's gate.** The spec's whole member-only design rests on LiveSync's onboarding letting a first device with notes join an empty database without an admin-only prompt. The source shows the writes work, but not the UI. It's the last step on purpose: everything before it is useful whatever it shows, and a failure reopens the spec instead of becoming a quiet workaround.
- **Parsing JSON in bash.** CouchDB's responses are compact and their shapes are known. The extractors only read fields from our own vault, user and `_security` documents, and every unreadable shape classifies as `foreign` or fails, never as `ours`. The stub tests feed CouchDB's real response shapes, and step 8 checks them against a live CouchDB 3.5. Rejected: jq or Python, which CLAUDE.md's boring-tech rule would need an ADR for, and the Pi doesn't guarantee.
- **The default `_security` shape.** CouchDB 3 may return `{}` or the `_admin`-roles form for a new database. Treating `["_admin"]` roles as "default" matters: otherwise every fresh database would look foreign, and the R6 repair would never fire. Step 1 covers both shapes, and step 8 confirms which one 3.5 returns.
- **`script(1)` portability.** The BSD (macOS) and util-linux syntaxes differ, so the helper switches on `uname`. A pty adds `\r`, which the test strips. Stderr is redirected inside the pty so it stays separate, and stdin is a held-open pipe for CI. If `script` is missing or unsuited, the test fails rather than skips.
- **Passwords in curl's environment.** `couch_req` takes the auth line as an argument and nothing is exported, so no password can reach curl through the environment. The stub's `env.log` and `argv.log` prove it on every case.
- **Two users of stdin.** In apply mode the script reads stdin itself, and curl reads its own config from stdin. Each `couch_req` pipes a fresh `printf` into curl, so curl never sees the script's stdin. The password is read once, before any request.
- **Changing `lib/common.sh` touches `init` and `check-couchdb-config`.** The helpers are additions. `couch_get` stays as it is, so `check-couchdb-config` is untouched. `cmd_init`'s switch to `load_admin_env` is the only refactor, and `test/liquid-sync-init.sh` guards it.
- **Auth cache after a password update.** CouchDB may accept the old password briefly. The spec makes the check point-in-time, so nothing re-verifies after writing.
- **History.** `liquid-sync` and `lib/common.sh` were last shaped by 0012, whose patterns this follows: credentials on stdin, a stub binary in a temp dir, `ok`/`FAIL` cases. The runbook carries 0003's and 0005's flows.
- **Overlaps.** `sdlc dep 0013 --check` found none on 2026-12-06. 0021 has no plan yet, but it will extend `vault add` and depends on this item. When 0021 is planned, `sdlc dep 0021 --on 0013` records that order.
- **Rejected:**
  - a separate `scripts/vault` file: the CLI is one entry point by design (the project plan's component 3)
  - storing the password: the owner decided against it
  - a `vault remove`: it's out of scope

## Proof
- AC1, AC2: `test/liquid-sync-vault.sh`, cases "help and dispatch" and "names".
- AC3: `test/liquid-sync-vault.sh`, case "fresh add" (under `script(1)`).
- AC4: `test/liquid-sync-vault.sh`, cases "no secrets in argv or stderr" and "not a terminal". Each greps `argv.log`, `env.log` and stderr for the generated and fake admin passwords.
- AC5: `test/liquid-sync-vault.sh`, cases "re-run" and "repair".
- AC6: `test/liquid-sync-vault.sh`, cases "foreign member", "role grant", "vault as db admin", "not ours", "user with role", "412 race" and "extra _security key" (a top-level `"cluster":{}`, classified `foreign`).
- AC7: `test/liquid-sync-vault.sh`, cases "dry run" and "dry run, not a terminal".
- AC8: `test/liquid-sync-vault.sh`, cases "list" and "list empty".
- AC9: `test/liquid-sync-vault.sh`, cases "errors" and "public URL".
- AC14: `test/liquid-sync-vault.sh`, every "apply …" case (plus "apply session names no user"), with the same `argv.log` and `env.log` grep for the supplied password. "apply extra fields" includes a key with a digit and a hyphen (`"foo-1"`).
- AC10: step 8's commands against `./liquid-sync init`'s local stack, with the statuses recorded in the PR. This departs from AC10's "in a terminal": the build has no terminal, so the vault is created with `--password-stdin`. The interactive terminal path is proved by AC3's stubbed `script(1)` case and, against a real CouchDB, by the owner's run in AC11.
- AC11: step 9, the owner's ticked checklist from `docs/runbooks/add-device.md`, pasted in the PR.
- AC13: `git diff main | grep -iE 'password|passphrase|ts\.net|sls-id-v'` shows only placeholders, variable names and the tests' fake values.
- AC12: `sdlc verify` ends with `verify: PASS`.
