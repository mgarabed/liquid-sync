# liquid-sync

Self-hosted, low-maintenance sync and history for personal Obsidian vaults.

- **Live sync across devices** (macOS, iOS/iPadOS, Linux) using the
  [Self-hosted LiveSync](https://github.com/vrtmrz/obsidian-livesync) plugin
  backed by CouchDB.
- **Full history in git**: a server-side archiver writes each vault out as plain
  Markdown and commits on a schedule, so phones never touch git.
- **Private by default**: reachable only over Tailscale, with HTTPS from
  Tailscale certs and LiveSync end-to-end encryption.
- **Cattle, not a pet**: everything is containers plus config in this repo.
  Prototype locally, then move to a Raspberry Pi 4 (or anything else) by
  restoring data, with no client reconfiguration.

> Status: planning / prototype. See [docs/project-plan.md](docs/project-plan.md).

## Architecture

```
 iPhone / iPad / Mac / Linux
   Obsidian + Self-hosted LiveSync plugin
            │  HTTPS over Tailscale (Service svc:liquid-sync)
            ▼
 ┌──────────────────────────────── host (Pi 4) ────────┐
 │  tailscale serve ──► CouchDB (1 database per vault) │
 │                         │ _changes feed             │
 │                         ▼                           │
 │                     archiver ──► vault-as-files ──► git repo ──► private remote
 │  backup job ──► CouchDB snapshot                    │
 └─────────────────────────────────────────────────────┘
```

## Run locally

The stack so far is CouchDB alone, bound to `127.0.0.1:5984`. Local
development uses [Podman machine](https://docs.podman.io/en/stable/markdown/podman-machine-init.1.html)
(rootless); see [ADR 0001](docs/decisions/0001-container-runtime-and-deployment.md).
If `podman` isn't on your PATH, it's at `/opt/podman/bin/podman`.

```sh
./liquid-sync init                   # create couchdb.env if missing, start the stack, check it
podman compose down                  # add -v to delete the data volume too
```

The first `init` writes `couchdb.env` (git-ignored, mode 0600) from
`couchdb.env.example` with a random admin password, and never touches it
after that. The password lives only in that file; init never prints it.

CouchDB is configured for Self-hosted LiveSync by `config/20-livesync.ini`, and
`scripts/check-couchdb-config` checks that the running node still matches it.
To test syncing from Obsidian with a throwaway vault, follow
[the local sync test runbook](docs/runbooks/local-sync-test.md). To create a
vault and join devices to it, follow
[the add-device runbook](docs/runbooks/add-device.md).

After editing `compose.yaml`, regenerate the quadlets and review the diff:

```sh
scripts/check-quadlets --write
```

## CLI

All operations go through one bootstrap script. `init`, `vault add` and
`vault list` are available; the rest are planned. Every subcommand takes
`--help`, and changing ones take `--dry-run`.

```sh
./liquid-sync init                 # available: create couchdb.env if missing, start the
                                   # stack, wait for CouchDB, check its config for drift
./liquid-sync vault add <name>     # available: create the vault's database and its own
                                   # user, and set it up for LiveSync (needs podman),
                                   # printing a new password and passphrase once (own
                                   # terminal only)
./liquid-sync vault add <name> --password-stdin
                                   # available: the same with the password (line 1) and,
                                   # for a setup, the passphrase (line 2) from stdin,
                                   # printing neither; sets the password if it differs
./liquid-sync vault list           # available: list vaults and their document counts
./liquid-sync setup-uri <vault>    # print setup URI / QR code for a device
./liquid-sync migrate in <vault>   # guided import from Obsidian Sync / iCloud / git / folder
./liquid-sync migrate out <vault>  # export to plain files / git / another sync service
./liquid-sync backup | restore     # snapshot and restore server state
./liquid-sync doctor               # health checks (TLS, CouchDB config, archiver lag)
```

## Layout (planned)

```
liquid-sync              # bootstrap/CLI script (bash)
lib/common.sh            # helpers shared by the CLI and scripts/ (sourced)
compose.yaml             # CouchDB + archiver, docker or podman
config/                  # CouchDB *.ini (copied into local.d/), LiveSync presets
archiver/                # CouchDB → files → git service
deploy/quadlets/         # the host bundle (ADR 0003): quadlet units generated from
                         # compose.yaml, plus copies of config/*.ini and
                         # couchdb.env.example that scripts/check-quadlets keeps in sync
deploy/hooks/            # optional post-install, backup, restore hooks the host tool runs (planned)
docs/                    # plan, runbooks, decision records
```

## Requirements

- Docker or Podman with compose support
- Tailscale account with MagicDNS and HTTPS certificates on. The deployment is
  published as the Tailscale Service `svc:liquid-sync`
  (`https://liquid-sync.<tailnet>.ts.net`). The host's own `tailscale serve`
  forwards it to CouchDB, and the stack itself only binds CouchDB to
  `127.0.0.1:5984`. The host tool will own publishing. Until then, the
  runbook's [hand install](docs/runbooks/local-sync-test.md#hand-install-on-a-host)
  sets it up
- Obsidian 1.7.2+ with Self-hosted LiveSync on each device
