# Runbook: local LiveSync test against the dev stack

Sets up a throwaway CouchDB database and a non-admin user for it, then walks
through syncing a copy of the fixture vault from Obsidian with Self-hosted
LiveSync. Use it to prove `config/20-livesync.ini` works before changing it or
upgrading the plugin. Never point it at a real vault.

The setup uses `./liquid-sync vault add`. To join devices the way a real
vault does, with the vault's own login from the start, follow
[add-device.md](add-device.md) instead of the manual checklist here.

The same steps work against a real host over HTTPS. [Over HTTPS through
svc:liquid-sync](#over-https-through-svcliquid-sync) lists what changes, and
[Hand install on a host](#hand-install-on-a-host) is how the host got its
stack before the host tool could install it.

## Before you start

- The stack is up and its config checks clean: run `./liquid-sync init`
  (see the README's "Run locally"). It ends with `init: done`.
- Run the shell steps below in **bash**. zsh's `read -p` does something else.
- Pick a throwaway secret for the test user, 16 or more characters. You'll
  type it into Obsidian, so avoid `"` and `\` (the helpers below don't escape
  them).

## Setup

Enter the credentials once per shell. `read -rs` keeps them out of your
history and off the screen.

```bash
COUCH=http://127.0.0.1:5984
read -rp 'CouchDB admin user: ' ADMIN_USER
read -rsp 'CouchDB admin password (COUCHDB_PASSWORD in couchdb.env): ' ADMIN_PASS; echo
read -rsp 'New password for livesync-test: ' TEST_PASS; echo
read -rsp 'New E2EE passphrase for livesync-test: ' TEST_PHRASE; echo
```

Against a host over HTTPS, use [its credentials block](#credentials-on-the-mac)
instead of the one above, and carry on from here.

### Helpers

```bash
# Credentials go to curl on stdin (--config -), never in argv.
as_admin()  { printf 'user = "%s:%s"\n' "$ADMIN_USER" "$ADMIN_PASS" | curl -sS --config - -w '\nHTTP %{http_code}\n' "$@"; }
as_tester() { printf 'user = "livesync-test:%s"\n' "$TEST_PASS" | curl -sS --config - -w '\nHTTP %{http_code}\n' "$@"; }
```

Then create the database, the user, and the database's member list, and set
it up for LiveSync, with `vault add`. It reads `couchdb.env` itself and takes
the test user's password and the E2EE passphrase on stdin, so nothing secret
is printed or in argv. Run it again and it reports each part as in place.

```bash
printf '%s\n%s\n' "$TEST_PASS" "$TEST_PHRASE" | ./liquid-sync vault add livesync-test --password-stdin
```

The manual checklist below overwrites the server as the admin (step 7), which
replaces that setup with the device's own; that's the point of this config
test, and why it isn't how a real vault joins.

`vault add` reads `couchdb.env` from its own checkout. A host installed by hand
keeps its `couchdb.env` beside the quadlets and has no checkout, so against a
host over HTTPS, use the host tool's `vault add` once it runs one; until
then this runbook's HTTPS path isn't covered by `vault add`.

### Check the user is confined to its database

```bash
as_admin -X PUT "$COUCH/other-test"                # a second database to probe; 201, or 412 if it exists
as_tester "$COUCH/livesync-test"                   # 200
as_tester "$COUCH/_all_dbs"                        # 401 "You are not a server admin."
as_tester "$COUCH/other-test"                      # 403 "You are not allowed to access this db."
as_tester -X PUT "$COUCH/other-test/probe" -d '{}' # 403
as_tester "$COUCH/_node/_local/_config"            # 401 "You are not a server admin."
```

`other-test` is created with no `_security` members, which in CouchDB 3 means
only admins can read it. CouchDB answers the server-wide endpoints with `401`
even though the user is signed in: that's its "not a server admin" response.
The `200` on `livesync-test` shows the credentials themselves work.

### If LiveSync needs more than membership

In 0003's test (LiveSync at the pinned commit), `members` was enough for
syncing, and this fallback wasn't needed. It's kept in case a later plugin
version writes design documents.

Database members can't write design documents. If LiveSync fails on a
`_design/` write, make the user an admin of **this database only** (still not
a server admin), and note it in the PR:

```bash
as_admin -X PUT "$COUCH/livesync-test/_security" \
  -H 'Content-Type: application/json' \
  -d '{"admins":{"names":["livesync-test"],"roles":[]},"members":{"names":["livesync-test"],"roles":[]}}'
```

## Manual checklist (Obsidian on the Mac)

For E2EE, use a `<throwaway passphrase>`. Never reuse a real one, and never
paste it anywhere.

1. Make a copy of the fixture vault: `scripts/fixture-vault --to <dir>` (a path
   outside the repo that doesn't exist yet).
2. Open `<dir>` as a vault in Obsidian, and install and enable
   **Self-hosted LiveSync**.
3. Open onboarding from the **Welcome to Self-hosted LiveSync** notice. These
   labels follow LiveSync's [quick setup, "Configure CouchDB manually on the
   first device"](https://github.com/vrtmrz/obsidian-livesync/blob/70899e2fd44277e564173d2c45ee7fde6f499185/docs/quick_setup.md#configure-couchdb-manually-on-the-first-device)
   at the pinned commit.
   - Choose **I am setting this up for the first time**, and confirm.
   - On **Connection Method**, choose **Configure a remote manually**, then
     **Proceed with manual configuration**. Don't choose "Use a Setup URI".
     That wants an `obsidian://setuplivesync?settings=…` link, and there isn't
     one here.
4. On **End-to-End Encryption**, turn it on with a `<throwaway passphrase>`.
   **Obfuscate Properties** is optional; on is closer to real use.
5. On **Choose a synchronisation remote**, choose **CouchDB**, then
   **Continue to CouchDB setup**, and enter:
   - URL `http://127.0.0.1:5984`
   - the **server admin** login for now (`$COUCHDB_USER` and
     `$COUCHDB_PASSWORD` from `couchdb.env`). Steps 6 and 7 need it, and
     step 9 switches to `livesync-test`.
   - database `livesync-test`

   LiveSync's [own server guide](https://github.com/vrtmrz/obsidian-livesync/blob/70899e2fd44277e564173d2c45ee7fde6f499185/docs/setup_own_server.md)
   splits the same way: provisioning uses the admin, and LiveSync stores a
   routine login with access to the one database.
6. Run **Check server requirements**. It reads the whole server config
   (`/_node/_local/_config`), which only a server admin can read. As
   `livesync-test` it stops with "Access forbidden." It's read-only until you
   confirm a change.
   - [ ] It reports nothing to change.
   - If it offers to change a setting, **decline**, and note the key. With the
     admin login a fix button really would write the setting. A change it
     offers means `config/20-livesync.ini` is wrong, so fix the ini there.
     Accepting would write the setting into `local.d/docker.ini`, outside the
     repo, and `scripts/check-couchdb-config` would then report drift.
7. Choose **Create or connect to database and continue**, then **Restart and
   Initialise Server**, then **I Understand, Overwrite Server**. That's safe
   here: the database is new and the vault is a fixture copy. If **No
   Synchronisation Settings Found** appears, choose **Use this device's
   settings**.
   - [ ] The initial sync completes without errors.

   "Overwrite Server" deletes the database and creates it again
   (`tryResetRemoteDatabase` in LiveSync's CouchDB library), and deleting a
   database needs a server admin. A members-only user, or even an admin of
   just that database, can't do it. The new database comes back with the
   default admin-only `_security`, so the test user has lost its access.
8. Give `livesync-test` its access back by re-running the setup's `vault add`.
   It sees the admin-only `_security` that Overwrite left, and puts the member
   back.
9. In LiveSync's settings, change the remote login to `livesync-test` and its
   secret. Keep the URL and the database.
   - If it offers to rebuild, fetch or overwrite, **decline**. The database is
     already initialised, and an overwrite would need the admin again.
   - Don't run **Check server requirements** again. As `livesync-test` it
     always stops with "Access forbidden" (see step 6), which says nothing
     about the login.
   - Sync can stay paused after a settings change. Run **Self-hosted
     LiveSync: Sync now** from the command palette, and check that **Sync
     Mode** is `LiveSync`.
10. Edit a note or two and let them sync. Then check, as the admin:

    ```bash
    as_admin "$COUCH/livesync-test/_changes?descending=true&limit=5"
    # On the machine that runs CouchDB (the host, when testing over HTTPS).
    # CouchDB logs to stderr, hence 2>&1. Set --since to cover only the time
    # since step 9, so step 6's expected 401 isn't counted.
    podman logs --since 10m liquid-sync-couchdb 2>&1 | grep ' livesync-test ' | grep -cE '(POST /livesync-test/_bulk_docs|PUT /livesync-test/[^ ]*) 201 '
    podman logs --since 10m liquid-sync-couchdb 2>&1 | grep ' livesync-test ' | grep -E ' (401|403) '
    ```

    - [ ] New changes appear at the top of `_changes` (a higher sequence).
      With E2EE and Obfuscate Properties the ids are hashes (`f:…`, `h:…`),
      so look for new entries rather than the note's file name.
    - [ ] The log shows writes as `livesync-test` (a count above 0), and the
      last command prints nothing (no 401 or 403).
11. Record what each step needed:
    - [ ] Syncing: `members` was enough, or the database `admins` fallback was
      needed (and what failed without it).
    - [ ] Initialising: needed the server admin.
12. Re-run `scripts/check-couchdb-config`.
    - [ ] It still passes, so nothing wrote to the server config.

Record the ticked list in the PR. Leave out every credential, and the
`<throwaway passphrase>` too.

## Teardown

```bash
as_admin -X DELETE "$COUCH/livesync-test"
as_admin -X DELETE "$COUCH/other-test"
rev=$(as_admin "$COUCH/_users/org.couchdb.user:livesync-test" | sed -n 's/.*"_rev":"\([^"]*\)".*/\1/p')
as_admin -X DELETE "$COUCH/_users/org.couchdb.user:livesync-test?rev=$rev"
unset ADMIN_PASS TEST_PASS TEST_PHRASE COUCHDB_PASSWORD COUCHDB_USER
```

Then close the vault in Obsidian and delete its copy. Or drop everything at
once with `podman compose down -v`, which also deletes the data volume.

## Over HTTPS through svc:liquid-sync

The same test against a host that serves CouchDB as the Tailscale Service
`svc:liquid-sync` (first run in work item 0005, against the production Pi).
Everything above applies, with these changes.

### Before you start (HTTPS)

- The host runs the stack and advertises the Service. See [Hand install on a
  host](#hand-install-on-a-host) until the host tool installs it.
- The Mac and the phone are on the tailnet, and the tailnet policy grants them
  `svc:liquid-sync` on 443.

### Credentials on the Mac

The admin password lives only in the host's `couchdb.env`. Read it over SSH
straight into the shell, so it never shows on screen or in history. Replace
`<host>` with your SSH name for the host:

```bash
export COUCHDB_USER=admin COUCHDB_PASSWORD="$(ssh <host> "sed -n 's/^COUCHDB_PASSWORD=//p' .config/containers/systemd/couchdb.env")"
[ -n "$COUCHDB_PASSWORD" ] && echo "loaded (${#COUCHDB_PASSWORD} chars)" || echo "NOT LOADED: stop and check the ssh"
COUCH=https://liquid-sync.<tailnet>.ts.net
ADMIN_USER=$COUCHDB_USER; ADMIN_PASS=$COUCHDB_PASSWORD
read -rsp 'New password for livesync-test: ' TEST_PASS; echo
read -rsp 'New E2EE passphrase for livesync-test: ' TEST_PHRASE; echo
```

Then paste the [Helpers](#helpers) block. Skip Setup's credentials block,
because it would reset `COUCH` to the local stack and ask for a different
login. If Obsidian wants the admin password, `printf %s "$COUCHDB_PASSWORD" | pbcopy`
copies it without showing it. Universal Clipboard can carry it to a nearby
phone, so afterwards clear the Mac's clipboard with `pbcopy </dev/null` and
copy some other text on the phone.

### Check the Service

```bash
curl -sSv -w '\nHTTP %{http_code}\n' "$COUCH/_up" 2>&1 \
  | grep -E 'subject:|issuer:|SSL certificate verify|HTTP [0-9]'     # verify ok, then 401
as_admin "$COUCH/_up"                                                # {"status":"ok"}, 200
nc -vz -G 5 "$(tailscale ip -4 <host>)" 5984                         # timed out or refused
nc -vz -G 5 liquid-sync.<tailnet>.ts.net 5984                        # timed out or refused
COUCHDB_URL="$COUCH" scripts/check-couchdb-config                    # every setting ok
```

- The certificate is a Let's Encrypt one for `liquid-sync.<tailnet>.ts.net`.
- The port checks pass only on "timed out" or "connection refused". A
  name-lookup error, or `tailscale ip` printing nothing, means the probe never
  reached the host. Here `<host>` is the host's Tailscale machine name, which
  may not match your SSH alias.
- In 0005, port 5984 **timed out** rather than being refused, because the
  tailnet policy drops it before it reaches the host. On the host itself,
  `ss -ltn 'sport = :5984'` shows `127.0.0.1:5984` only.

### Then

- Run Setup from [Helpers](#helpers) onwards, skipping its credentials block.
  Then run the [Manual checklist](#manual-checklist-obsidian-on-the-mac)
  with URL `https://liquid-sync.<tailnet>.ts.net`, on a fresh fixture copy.
  Don't reuse a vault that synced to another server.
- Run step 10's `podman logs` checks on the host.
- On **End-to-End Encryption**, note the throwaway passphrase and your
  **Obfuscate Properties** choice. The phone needs both.
- Set **Sync Mode** to `LiveSync` on every device. It holds one long-poll
  `_changes` request open per device, which costs the server little. "On
  events" waits for the next local event before it pulls, so the other
  device's edits show up late, and concurrent edits have longer to conflict.
  If the phone's battery suffers, "On events and periodically" is the fallback
  for the phone alone. iOS suspends Obsidian in the background anyway.
- After switching a device to `LiveSync`, turn off **Sync on Save** and **Sync
  on Startup** under Sync Settings. If a device started on "On events", they
  stay on. Each edit then fires a one-off sync while the live one is running,
  and the log shows "Replication is already in progress" followed by
  "Replication failed on an unattended path." The edit still syncs, so the
  line is noise. In 0005, edits arrived within about a second each way.

## iPhone (a second device)

The phone gets a **new, empty** vault and only fetches from the server, so
nothing on it can be lost and it can't overwrite the server.

1. Connect the Tailscale app. In Safari, `https://liquid-sync.<tailnet>.ts.net/_up`
   should ask for a login or answer `unauthorized`.
2. In Obsidian, **Create new vault**, stored on the device, with **iCloud off**.
   iCloud and LiveSync would both sync the same files.
3. Turn on community plugins, then install and enable **Self-hosted LiveSync**.
4. Onboard as a device **joining an existing setup** (not "setting this up for
   the first time"), and **Configure a remote manually**.
   - E2EE on, with the same passphrase and the same **Obfuscate Properties**
     choice as the Mac.
   - CouchDB: URL `https://liquid-sync.<tailnet>.ts.net`, login
     `livesync-test`, database `livesync-test`. The phone never needs the
     admin login.
   - Don't run **Check server requirements** ("Access forbidden" is expected).
   - When asked how to start, take the option that fetches from the remote.
     **Never** choose Overwrite Server, Rebuild or Initialise.
   - When onboarding says to restart, it means the whole app: quit Obsidian
     and reopen it. Its settings are kept.
5. **Give the phone the Mac's ID key.** With E2EE and Obfuscate Properties on,
   LiveSync (1.0.52 in 0005) names documents with a hash keyed by an *ID key*.
   The first device generates a random one, and a device set up manually gets
   its own. Every sync then fails with "The remote document IDs do not match
   the configured ID key." The check runs before any data moves, so nothing is
   written. To fix it:
   - **Mac:** in LiveSync's End-to-End Encryption settings, keep **ID
     generation** on **Keep current configuration**. Choose **Show current
     recovery code**, then **Copy recovery code**, and close the dialog
     without saving.
   - **Phone:** in the same settings, choose **Set an ID key**, then **Import
     an ID recovery code**. Paste the code (it starts `sls-id-v`; Universal
     Clipboard carries it across) and save. Then **Reset synchronisation on
     this device** (fetch from remote), and **Sync now**.
   - The recovery code is a secret, like the passphrase. Never put it in a
     note, a file or a PR. Clear both clipboards afterwards.

   A setup URI from the Mac would carry the key too, but it is a secret, and
   `setup-uri` isn't built yet.
6. Check:
   - [ ] The fixture notes, including the Mac's edits, appear on the phone.
   - [ ] An edit on the phone appears on the Mac.
   - [ ] An edit on the Mac appears on the phone.

## Hand install on a host

Before the host tool installs the bundle, it can be installed by hand. Work
item 0005 did this once on the production Pi (Fedora IoT, arm64, SELinux
enforcing, Podman 5.8, Tailscale 1.102), as the owner's own user. That user is
a deliberate, recorded exception to "no pets": test data only, with every
piece of state listed below with its teardown. Never put a real vault on it.

### Pre-flight

On the host, as the user who will run the stack:

```bash
podman --version                                   # 5.5 or later
grep "^$(id -un):" /etc/subuid /etc/subgid         # both have a range
loginctl show-user "$(id -un)" -p Linger           # Linger=yes, or enable it below
cat "/sys/fs/cgroup/user.slice/user-$(id -u).slice/user@$(id -u).service/cgroup.controllers"  # includes memory
ss -ltn 'sport = :5984'                            # nothing listening
tailscale serve status                             # note any existing config
```

### Install

```bash
loginctl enable-linger
mkdir -p ~/.config/containers/systemd
```

From a checkout on the Mac, copy the bundle's **contents** (not a nested
`quadlets/` directory):

```bash
scp -r deploy/quadlets/* <host>:.config/containers/systemd/
```

On the host, write `couchdb.env` with a random hex password. `printf` is a
shell builtin, so the password never appears in argv, on screen or in history:

```bash
cd ~/.config/containers/systemd
(umask 077; { grep -v '^COUCHDB_PASSWORD=' couchdb.env.example; printf 'COUCHDB_PASSWORD=%s\n' "$(od -An -tx1 -N24 /dev/urandom | tr -d ' \n')"; } > couchdb.env)
stat -c '%a %n' couchdb.env                        # 600
```

Pull the image first, because a slow pull can outlast the unit's start
timeout. Then start the unit. Don't `systemctl enable` it: Quadlet starts it
through its `[Install]` section.

```bash
podman pull docker.io/library/couchdb:3.5
/usr/libexec/podman/quadlet -dryrun -user >/dev/null && echo ok
systemctl --user daemon-reload
systemctl --user start couchdb.service
ss -ltn 'sport = :5984'                            # 127.0.0.1:5984 only
curl -sS -w '\nHTTP %{http_code}\n' http://127.0.0.1:5984/_up   # 401
podman exec liquid-sync-couchdb sh -c 'printf "user = \"%s:%s\"\n" "$COUCHDB_USER" "$COUCHDB_PASSWORD" | curl -sS --config - http://127.0.0.1:5984/_up'  # ok
```

### Publish

1. In the Tailscale admin console, under **Services**, define `liquid-sync`
   with endpoint `tcp:443`. A Service the host advertises before it's defined
   has nowhere to go. In 0005 it needed no tag, because the policy grants
   `svc:liquid-sync` by name, and no separate approval, because an admin
   defined it.
2. On the host, as root. The serve config belongs to tailscaled. Don't use
   `tailscale set --operator`, which would let the user change every Tailscale
   setting.

   ```bash
   sudo tailscale serve --service=svc:liquid-sync --https=443 http://127.0.0.1:5984
   tailscale serve status
   ```

   With `--service`, it runs in the background and persists across reboots.

### Host state and teardown

| State | Created by | Remove with |
|---|---|---|
| Serve config for `svc:liquid-sync` | `sudo tailscale serve --service=…` | `sudo tailscale serve drain svc:liquid-sync`, then `sudo tailscale serve clear svc:liquid-sync` |
| Service `svc:liquid-sync` in the admin console | defined by hand | delete it under Services, unless the host tool now owns it |
| Test databases and user (`livesync-test`, `other-test`, `org.couchdb.user:livesync-test`) | [Setup](#setup) | [Teardown](#teardown) above, or with the volume |
| Running units `couchdb.service` (container `liquid-sync-couchdb`) and `liquid-sync-network.service` | `systemctl --user start` | `systemctl --user stop couchdb.service liquid-sync-network.service` |
| Volume `couchdb-data` (all CouchDB data) | first start | `podman volume rm couchdb-data` (after the stop) |
| Network `systemd-liquid-sync` | first start | `podman network rm systemd-liquid-sync` |
| Image `docker.io/library/couchdb:3.5` | `podman pull` | `podman rmi docker.io/library/couchdb:3.5` |
| Quadlet files in `~/.config/containers/systemd/`: `couchdb.container`, `liquid-sync.network`, `couchdb.env.example`, `config/` | `scp` | the owner runs `cd ~/.config/containers/systemd && rm -r couchdb.container liquid-sync.network couchdb.env.example couchdb.env config`, then `systemctl --user daemon-reload`. This is the one hand `rm` outside `/tmp` that the teardown needs, and an agent never runs it. |
| `~/.config/containers/systemd/couchdb.env` (admin password) | the `printf` above | deleted with the quadlet files |
| Lingering for the user | `loginctl enable-linger` | `loginctl disable-linger`, if nothing else needs it |
| Client vaults (Mac fixture copy, the phone's test vault) | the checklists | close and delete them in Obsidian |

Stop both units before removing the quadlet files. Then `daemon-reload`
removes the generated units, and no container is left running.
