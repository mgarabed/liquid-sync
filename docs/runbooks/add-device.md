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
- LiveSync's setup in the database, with E2EE and Obfuscate Properties on.
  The pinned LiveSync CLI writes it, in a container on the host, as the
  vault's user: its milestone, its sync parameters and its version document.
  It writes no notes.

The user can read and write that database's notes and nothing else. It can't
read other databases, list them, read the server config, delete the
database, or write design documents. Because the host has set the vault up,
**every device, the first included, joins an existing setup**. No device
ever needs to create, overwrite or rebuild the server.

The vault's **ID key** isn't made by `vault add`. With E2EE and Obfuscate
Properties on, LiveSync names documents with a hash keyed by an ID key. The
first device to join generates it, and every later device imports its
recovery code.

## Create the vault

On the machine with the stack and `couchdb.env` (the host, or your Mac for
the local stack), in **your own terminal**:

```bash
./liquid-sync vault add <vault>
```

It needs podman, and the stack running: the setup runs in a container on the
stack's network. The first time, it pulls the LiveSync CLI image (about
300 MB).

It prints the server URL, the database, the username, a new random password
and a new random E2EE passphrase, once. They're stored nowhere: **put the
password and the passphrase into your password manager before you close the
terminal.** Never run this through an agent, a pipe or anything that records
output (including Claude Code's `!` prefix). With stdout that isn't a
terminal it refuses before changing anything.

If it fails after it has used them, it still prints them, marked `PARTIAL`.
Store them, then finish the job with
[apply mode](#setting-or-changing-a-password): the password on line 1, the
passphrase on line 2.

On the host, set `LIQUID_SYNC_PUBLIC_URL` to the stable Tailscale URL
(`https://liquid-sync.<tailnet>.ts.net`) so the printed URL is the one devices
use. Without it, it prints `COUCHDB_URL`, which is `http://127.0.0.1:5984`
locally.

Running it again is safe. It reports each part as in place, never changes an
existing user's password, and never sets up a vault again once its
milestone exists. `./liquid-sync vault add <vault> --dry-run` shows what it
would do, and `./liquid-sync vault list` lists the vaults.

## Setting or changing a password

Interactive `vault add` prints a password only when it creates the user. To
set one yourself (a lost password, a rotation, or finishing a `PARTIAL` run),
give it on stdin:

```bash
read -rsp 'Password for <vault>: ' VPW; echo
read -rsp 'E2EE passphrase for <vault> (only if it still needs setting up): ' VPP; echo
printf '%s\n%s\n' "$VPW" "$VPP" | ./liquid-sync vault add <vault> --password-stdin
unset VPW VPP
```

Each line must be 16 or more printable ASCII characters. Line 2 is read
only when the vault still needs setting up for LiveSync; otherwise it's
ignored, and a set-up vault's passphrase never changes. It says `password
updated` when it changed the password. The host tool runs it the same way
from its secret store, so a host install converges to that secret.

**Changing the password locks out every joined device** until you enter the
new one in each device's LiveSync settings (the remote's password). Nothing
on the devices is lost: they sync again once they have it.

## Join a device

Do this on **every** device, the first one included. A device starts from a
**new, empty** vault and fetches, so nothing on it can be lost and it can't
overwrite the server. Notes go in afterwards ([Add notes](#add-notes)).

This was written against LiveSync 1.0.54 from the community plugin store;
the host's CLI is 1.0.52. If the plugin's screens differ, follow their
meaning, never an Overwrite.

1. On a phone, connect Tailscale. In Safari, the server URL plus `/_up`
   should ask for a login or answer `unauthorized`.
   - [ ] Reachable.
2. In Obsidian, **Create new vault**, stored on the device. On iOS, turn
   **iCloud off**: iCloud and LiveSync would both sync the same files.
3. Turn on community plugins, then install and enable **Self-hosted
   LiveSync**.
4. Onboard as a device **joining an existing setup** (not "setting this up
   for the first time"), and **Configure a remote manually**.
   - [ ] Passed, with no admin-only prompt.
5. **End-to-End Encryption** on, with the passphrase `vault add` printed.
   Turn **Obfuscate Properties** on. Then the **ID key**:
   - **The first device:** choose **Generate a random ID key** (not "Keep
     current configuration", which falls back to legacy IDs). Then choose
     **Show current recovery code** and **Copy recovery code**, and store
     the recovery code (it starts `sls-id-v`) in your password manager with
     the vault's other secrets. If onboarding doesn't show those two
     options, go on, and copy the code from this device's LiveSync settings
     before you join the next device.
   - **Every later device:** choose **Set an ID key**, then **Import an ID
     recovery code**, and paste the first device's code.
   - The recovery code is a secret, like the passphrase. Never put it in a
     note, a file or a PR. Clear the clipboard afterwards.
   - [ ] Passed.
6. **CouchDB**: the server URL, the vault's user and password (never the
   admin), database `<vault>`.
   - [ ] Accepted the vault's user.
7. **Don't run Check server requirements.** It reads the server config,
   which only an admin can, so as the vault's user it always stops with
   "Access forbidden". That says nothing about the login.
   - [ ] Not run, and onboarding went on without it.
8. When asked how to start, take the option that **fetches from the
   remote** (**Restart and fetch data**). **Never** choose **Overwrite
   Server**, **Rebuild** or **Initialise Server**: they delete the database
   and create it again, which needs the admin, and the vault is already set
   up. After the restart, two dialogs ask what to do with **this device's**
   files. Neither touches the server:
   - **Data retrieval scheduled**: choose **Overwrite all with remote
     files**. It overwrites the local files, and the vault is new and
     empty.
   - **How to handle extra existing local files?**: choose **Delete local
     files if not on remote**. It removes Obsidian's starter note, which
     would otherwise upload as the vault's first note. On a device that
     already has notes, this would delete them: that's why every device
     joins from a new, empty vault.

   Then a run of notices reports the fetch. "Older Self-hosted LiveSync
   versions detected: 1.0.52" is the host's setup run, which counts as a
   device in the vault's records. It's a warning only: ignore it, and
   remove nothing under **Review devices**.
   - [ ] The fetch completed as the vault's user.
   - [ ] Nothing offered only Overwrite Server, Rebuild or Initialise as the
     way on.
9. Set **Sync Mode** to `LiveSync`, then turn off **Sync on Save** and **Sync
   on Startup** under Sync Settings. Run **Self-hosted LiveSync: Sync now**
   from the command palette if sync stays paused. The fetch turns automatic
   sync off, so until this step nothing on the device uploads.

   `LiveSync` keeps a connection open and downloads other devices' edits
   as they happen (on iOS, while Obsidian is open). The "on events" modes
   sync only when something happens on this device, such as a save, so
   with **Sync on Save** on, its own edits go up every few seconds, but
   other devices' edits arrive only at its next event.

If any step asks for something only an admin can do, stop and don't work
around it with the admin login: note the step.

A later device whose ID key doesn't match fails every sync with "The remote
document IDs do not match the configured ID key", before any data moves.
Import the first device's recovery code (step 5) and sync again.

If a device's Overwrite Server ever does run, the vault's user loses access
(the new database has admin-only `_security`). Run `./liquid-sync vault add
<vault>` again: it puts the member back, and says so.

## Add notes

After the first device has joined, copy notes into its vault folder (in
Finder, or the Files app on iOS). LiveSync uploads them as new files. Until
`migrate in` exists, copy **fixture files only**:
`scripts/fixture-vault --to <dir>` makes a fixture copy to copy from.

1. Note the document count: `./liquid-sync vault list`.
2. Copy the fixture files into the device's vault folder, and let it sync.
   - [ ] `./liquid-sync vault list` shows a higher count: the notes uploaded.
3. Create a new note, let it sync, and check the count again.
   - [ ] The count went up.

## Check

- [ ] The admin login was never entered on a device.
- [ ] The copied notes, and the new note, appear on every later device.
- [ ] An edit on a later device appears on the first.
- [ ] An edit on the first device appears on the later ones.
- [ ] `scripts/check-couchdb-config` still passes, so nothing wrote to the
  server config.

Record the ticked list where it's needed (a PR), with no URL, password,
passphrase or recovery code.

## Removing a test vault

There's no `vault remove`. For a **test** vault, as the admin (see
[the local sync test's helpers](local-sync-test.md#helpers)), this teardown
deletes its database and user. It's also the remedy when `vault add`
refuses a half-set-up test vault (a milestone without sync parameters, or
documents without a milestone): tear it down, then run `vault add` again.

```bash
as_admin -X DELETE "$COUCH/<vault>"
rev=$(as_admin "$COUCH/_users/org.couchdb.user:<vault>" | sed -n 's/.*"_rev":"\([^"]*\)".*/\1/p')
as_admin -X DELETE "$COUCH/_users/org.couchdb.user:<vault>?rev=$rev"
```

Then close the vault on each device and delete its copy.
