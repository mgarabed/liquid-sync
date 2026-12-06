# Runbook: add a vault and join devices by hand

Creates a vault with `./liquid-sync vault add`, then joins devices to it with
Self-hosted LiveSync, using the vault's own login. The admin login never goes
on a device. Until `setup-uri` exists, joining is by hand.

**Test with a fixture copy, never a real vault.** Bringing a real vault in,
with a backup and a check that nothing was lost, is `migrate in`'s job, and
that isn't built yet.

Run the shell steps in **bash**: zsh's `read -p` does something else.

## What `vault add` makes

For a vault called `<vault>`:

- a CouchDB database `<vault>`
- a CouchDB user `<vault>`, with no roles, so it isn't a server admin
- the database's `_security`: `<vault>` is its only member, with no admins

The user can read and write that database's notes and nothing else. It can't
read other databases, list them, read the server config, delete the
database, or write design documents. LiveSync's own bookkeeping (its
milestone, sync parameters and version documents) is written by the first
device as that user, so `vault add` writes no documents.

## Create the vault

On the machine with the stack and `couchdb.env` (the host, or your Mac for
the local stack), in **your own terminal**:

```bash
./liquid-sync vault add <vault>
```

It prints the server URL, the database, the username and a new random
password, once. The password is stored nowhere: put it straight into your
password manager. Never run this through an agent, a pipe or anything that
records output (including Claude Code's `!` prefix). With stdout that isn't a
terminal it refuses before changing anything.

On the host, set `LIQUID_SYNC_PUBLIC_URL` to the stable Tailscale URL
(`https://liquid-sync.<tailnet>.ts.net`) so the printed URL is the one devices
use. Without it, it prints `COUCHDB_URL`, which is `http://127.0.0.1:5984`
locally.

Running it again is safe. It reports each part as in place and never changes
an existing user's password. `./liquid-sync vault add <vault> --dry-run`
shows what it would do, and `./liquid-sync vault list` lists the vaults.

## Setting or changing a password

Interactive `vault add` prints a password only when it creates the user. To
set one yourself (a lost password, or a rotation), give it on stdin:

```bash
read -rsp 'New password for <vault>: ' VPW; echo
printf '%s\n' "$VPW" | ./liquid-sync vault add <vault> --password-stdin
unset VPW
```

The password must be one line of 16 or more printable ASCII characters. It
says `password updated` when it changed it. The host tool runs it the same way
from its secret store, so a host install converges to that secret.

**Changing the password locks out every joined device** until you enter the
new one in each device's LiveSync settings (the remote's password). Nothing
on the devices is lost: they sync again once they have it.

## The first device

The first device creates the vault's LiveSync setup. It may bring notes (a
fixture copy), which it uploads.

For E2EE, use a `<passphrase>` you keep in your password manager (a throwaway
one for a test). Never paste it anywhere else.

1. Make a fixture copy: `scripts/fixture-vault --to <dir>` (a path outside the
   repo that doesn't exist yet).
2. Open `<dir>` as a vault in Obsidian, and install and enable **Self-hosted
   LiveSync**.
3. Before joining, note the vault's document count: `./liquid-sync vault
   list` (0 for a new vault).
4. Open onboarding from the **Welcome to Self-hosted LiveSync** notice.
   - Choose **I am setting this up for the first time**, and confirm.
   - On **Connection Method**, choose **Configure a remote manually**, then
     **Proceed with manual configuration**.
   - [ ] Passed as the vault's user, with no admin-only prompt.
5. On **End-to-End Encryption**, turn it on with the `<passphrase>`. Turn
   **Obfuscate Properties** on. Under **ID generation**, choose **Generate a
   random ID key**, not "Keep current configuration", which falls back to
   legacy IDs derived from the passphrase. Note these choices: later devices
   need the same passphrase and Obfuscate setting, and they import this ID
   key (see [Later devices](#later-devices), step 5).
   - [ ] Passed.
6. On **Choose a synchronisation remote**, choose **CouchDB**, then
   **Continue to CouchDB setup**, and enter what `vault add` printed:
   - URL: the server URL
   - username and password: the vault's user (never the admin)
   - database: `<vault>`
   - [ ] Accepted the vault's user.
7. **Don't run Check server requirements.** It reads the server config,
   which only an admin can, so as the vault's user it always stops with
   "Access forbidden". That says nothing about the login.
   - [ ] Not run, and onboarding went on without it.
8. Choose the option that creates or connects to the database and continues.
   **Never** choose **Overwrite Server**, **Rebuild** or **Initialise
   Server**: they delete the database and create it again, which needs the
   admin. If **No Synchronisation Settings Found** appears, choose **Use this
   device's settings**.
   - [ ] "Create or connect to database" (or whatever this step is called)
     succeeded as the vault's user.
   - [ ] Nothing offered only Overwrite Server, Rebuild or Initialise as the
     way on.
9. Let the first sync finish. Run **Self-hosted LiveSync: Sync now** from the
   command palette if it stays paused, and set **Sync Mode** to `LiveSync`.
   - [ ] The first sync completed without errors, and `./liquid-sync vault
     list` shows a higher document count: the fixture notes uploaded.
10. Create a new note, let it sync, and run `./liquid-sync vault list` again.
    - [ ] The count went up: the new note reached the database.

Tick every box pass or fail. If any step asks for something only an admin can
do, stop and don't work around it with the admin login: note the step. (In
0013 that would reopen the design.)

If a device's Overwrite Server ever does run, the vault's user loses access
(the new database has admin-only `_security`). Run `./liquid-sync vault add
<vault>` again: it puts the member back, and says so.

## Later devices

A later device starts from a **new, empty** vault and only fetches, so
nothing on it can be lost and it can't overwrite the server.

1. On a phone, connect Tailscale. In Safari, the server URL plus `/_up`
   should ask for a login or answer `unauthorized`.
2. In Obsidian, **Create new vault**, stored on the device. On iOS, turn
   **iCloud off**: iCloud and LiveSync would both sync the same files.
3. Turn on community plugins, then install and enable **Self-hosted
   LiveSync**.
4. Onboard as a device **joining an existing setup** (not "setting this up
   for the first time"), and **Configure a remote manually**:
   - E2EE on, with the same `<passphrase>` and the same **Obfuscate
     Properties** choice as the first device.
   - CouchDB: the same URL, the vault's user and password, database
     `<vault>`.
   - Don't run **Check server requirements**.
   - When asked how to start, take the option that fetches from the remote.
     **Never** choose Overwrite Server, Rebuild or Initialise.
   - When onboarding says to restart, restart the whole app.
5. **Import the first device's ID key.** With E2EE and Obfuscate Properties
   on, LiveSync names documents with a hash keyed by an ID key that the first
   device generated. Until this device has it, every sync fails with "The
   remote document IDs do not match the configured ID key", before any data
   moves.
   - **First device:** in LiveSync's End-to-End Encryption settings, keep
     **ID generation** on **Keep current configuration**. Choose **Show
     current recovery code**, then **Copy recovery code**, and close the
     dialog without saving.
   - **This device:** in the same settings, choose **Set an ID key**, then
     **Import an ID recovery code**. Paste the code (it starts `sls-id-v`)
     and save. Then **Reset synchronisation on this device** (fetch from
     remote), and **Sync now**.
   - The recovery code is a secret, like the passphrase. Never put it in a
     note, a file or a PR. Clear both clipboards afterwards.
6. Set **Sync Mode** to `LiveSync`, then turn off **Sync on Save** and **Sync
   on Startup** under Sync Settings.

## Check

- [ ] The admin login was never entered on a device.
- [ ] The first device's notes, and the note created afterwards, appear on
  the later device (after its ID key is imported).
- [ ] An edit on the later device appears on the first.
- [ ] An edit on the first device appears on the later one.
- [ ] `scripts/check-couchdb-config` still passes, so nothing wrote to the
  server config.

Record the ticked list where it's needed (a PR), with no URL, password,
passphrase or recovery code.

## Removing a test vault

There's no `vault remove`. For a test vault, as the admin (see
[the local sync test's helpers](local-sync-test.md#helpers)):

```bash
as_admin -X DELETE "$COUCH/<vault>"
rev=$(as_admin "$COUCH/_users/org.couchdb.user:<vault>" | sed -n 's/.*"_rev":"\([^"]*\)".*/\1/p')
as_admin -X DELETE "$COUCH/_users/org.couchdb.user:<vault>?rev=$rev"
```

Then close the vault on each device and delete its copy.
