# 0019 spike log

Raw results from the hand run on the production Pi, 2026-11-29. Step 5
turns these into ADR 0002's measured results. No secrets, no tailnet name.

## Step 1: image

- `ghcr.io/vrtmrz/livesync-cli:1.0.52-cli@sha256:cf9c28ca544e5e84e8825185a81032559c5503ad812c6cd66be4a714bca78a4f`
- Pulled on the Pi: `arm64 linux`, 301,526,773 bytes uncompressed (the ADR's
  92 MB is the compressed size), digest matches the pin.
- Host: 7.6 GiB RAM, about 6.7 GiB available. No `git` on the host, so the
  commit loop runs `docker.io/alpine/git:2.54.0` (multi-arch).

## Step 2: settings and one fetch

- Layout: `/tmp/ls0019/{db,vault,archive.git}`, mode 0700. The CLI runs as
  the owner's user on the `systemd-liquid-sync` network, reaching
  `http://liquid-sync-couchdb:5984` as `livesync-test`.
- Settings: `init-settings`, then a node patch inside the image with the
  secrets on stdin: remote fields, `encrypt`, `passphrase`,
  `usePathObfuscation: true` ("Obfuscate Properties"), `idDerivationVersion: 1`.
- **Finding:** a plain `idDerivationKey` in `settings.json` makes the CLI fail
  at load with only "Self-hosted LiveSync cannot be initialised, exiting
  loading." (even with `--verbose`). With `idDerivationVersion: 1` commonlib
  0.7.0 requires `encryptedIdDerivationKey`, encrypted with the configuration
  passphrase. With `configPassphraseStore: ""` that passphrase is the fixed
  `"*"` (`SettingService.getPassphrase`), so the key is obfuscated, not
  protected: `settings.json` stays a 0600 secret. Fix used:
  `encryptWithEphemeralSalt(key, "*" + SALT_OF_PASSPHRASE)` from the image's
  own `octagonal-wheels`, with `idDerivationKey: ""`. Reproduced and
  confirmed on the Mac with fake values first.
- Baseline (clients closed): `update_seq` 169, `doc_count` 104,
  `doc_del_count` 0. `_local` docs: six replication checkpoints,
  `obsidian_livesync_sync_parameters` 0-2, `obsydian_livesync_milestone`
  0-38 (0-36 at the first reading; the Mac's Obsidian wrote it twice while
  still open).
- `fetch --force` into an empty folder: "↑0 ↓11", "7 files processed (7
  completed, 0 skipped, 0 failed)". Output: all 7 fixture files, names
  intact, including `Recettes/Crème brûlée.md`, `Ideas 💡.md`, the nested
  `Notes/Garden/Seed Library/Tomato varieties.md`, a PNG and a PDF.
- After: `update_seq` 169, `doc_count` 104 (no ordinary document written).
  `_local`: milestone 0-38 → 0-41 (three PUTs from the CLI), plus a new
  replication checkpoint `_local/nx0O…` 0-2 (two PUTs). The CLI's other
  requests were reads (`_changes`, `_bulk_get`, `_all_docs`).
- First line of output: "Migrating existing remote configuration to sls+
  format" — the CLI moved the legacy `couchDB_*` fields into
  `remoteConfigurations` in memory (not written: no `--write-settings`).

## Step 3: daemon, commit loop, phone edit

- Archive repo: `GIT_DIR=/repo` (`/tmp/ls0019/archive.git`) with
  `GIT_WORK_TREE=/vault` mounted read-only (`:ro,z`), so git never writes
  into the CLI's output folder. The vault is mounted `:z` (shared label) in
  both containers, `db` and `repo` `:Z`. Both work rootless under SELinux
  enforcing (a bind mount, not the named volume ADR 0002 plans).
- Commit loop: `alpine/git:2.54.0` running `git add -A` and a commit when
  the index differs, every 10 s.
- `daemon` start: initial replication, then "LiveSync active". Nothing else
  logged at default verbosity, including when changes arrive.
- First commit `5217432`: the 7 fetched files, 135 lines, PNG and PDF as
  binaries.
- Phone edit to `README.md` → commits `2b54629` (+2 lines) and `27000cf`
  (1 line changed) at 21:07:47Z and 21:07:57Z: one edit typed across two
  loop ticks. No debounce in the spike; that's the archiver item's job.
- Memory at idle after start (`podman stats --no-stream`): `ls0019-cli`
  72.1 MB, `ls0019-git` 0.55 MB, `liquid-sync-couchdb` 88.3 MB of its
  536.9 MB limit. CPU 5.9 % / 0.2 % / 2.7 %.

## Step 4: checks

- **Writes since the fetch** (phone README edit, daemon start): `update_seq`
  169 → 181, `doc_count` 104 → 111 (the phone's new chunks and Metadata
  revision). Every CLI request (from `10.89.0.6`) other than a read was a
  `_local` PUT: the milestone (0-41 → 0-45) and two replication checkpoints
  (`nx0O…` 0-2 → 0-7, new `klUp…` 0-13), the checkpoints rewritten every
  couple of seconds while changes flowed.
- **No ordinary writes:** CouchDB's log holds 0 `_bulk_docs` POSTs and 0
  non-`_local` PUTs from the CLI's address in the hour covering the daemon
  run; the fetch's own writes, listed in step 2, were `_local` only.
- **`diff -r`** (Mac vault against an `scp -r` copy of the Pi's output,
  excluding `.obsidian` and `.DS_Store`): only
  `.liquid-sync-fixture-copy`, the hidden marker `scripts/fixture-vault`
  writes, which LiveSync doesn't sync. Clean otherwise, including the
  non-ASCII names.
- **Delete** of `Notes/Garden/Seed Library/Tomato varieties.md` in the Mac's
  Obsidian: the daemon removed it from the output folder; its now-empty
  folders stayed, as on the Mac. Commit `fc451f0` (14 deletions).
  `update_seq` 181 → 182, `doc_count` 111, `doc_del_count` 0: LiveSync
  marks the Metadata deleted rather than deleting the CouchDB document.
  `diff -r` after the delete: clean (same marker only).
- **Memory after the activity**: `ls0019-cli` 84.0 MB, `ls0019-git`
  0.83 MB, `liquid-sync-couchdb` 88.4 MB of 536.9 MB.
- **Milestone and checkpoints after the delete**: milestone 0-47,
  `klUp…` 0-14, `nx0O…` 0-8. The clients' own checkpoints moved too.

## Step 6: teardown

Decided 2026-11-29: keep 0005's stack (CouchDB, `svc:liquid-sync`, test
vault) as the archiver item's test bed; remove the spike's containers,
images and `/tmp/ls0019`. The Mac's `/tmp/ls0019-vault` copy was removed.
- Pi teardown done: `podman rm -f` both containers, `podman rmi` both
  images, `rm -rf /tmp/ls0019`. Only `liquid-sync-couchdb` remains. The git
  loop (`sh` as PID 1, no trap) ignored SIGTERM and was SIGKILLed after
  10 s: the committer needs a trap or `--init`.
