# Building a corpus

By default the stack downloads a ready-to-use corpus on first boot (see the
[quickstart](../README.md#quickstart)). To build OS history yourself instead,
[start from an empty graph](#seeding); [osw-builder](https://github.com/OSWatcher/osw-builder)
ships the recipes to rebuild each release from installation media and commit it into the graph. You can also point osw-builder at a
seeded graph to extend it with your own captures.

```bash
osw-builder capture_os win10-22h2-19045.2006
osw-builder capture_os ubuntu-22.04
```

Each capture builds the VM with Packer, installs the updates in order, mounts the resulting disk
offline with libguestfs, and writes a commit into Neo4j. Run a series and you have the timeline.

Because you build from installation media rather than downloading someone else's database, you
control the editions, the update chain and the exact builds you care about, and you can verify
every step.

## Seeding

The `db-seed` service runs before Neo4j on every `up`, in both stacks. These [`.env`](../.env)
variables control it:

| Variable | Effect |
|----------|--------|
| `SEED_DB` | `false` starts with an empty graph. Set it before the first `up -d` |
| `SEED_DB_URL` | The dump to download. Empty also disables seeding |
| `SEED_DB_VERSION` | Version recorded after loading; the same version is never loaded twice. Change it to load a refreshed dump |

**Changing `SEED_DB_VERSION` on a seeded database replaces the whole database**, including captures
you added to it. A database restored with `scripts/restore-*.sh` is never replaced. To go back to the
published corpus, run `docker compose down`, then `docker volume rm oswatcher_neo4j_data`, which deletes
the restored database.

## What it costs

This is the expensive path by design. A single capture needs:

- **KVM, libvirt, Vagrant and Packer** on the build host
- **Your own installation media** (ISOs, product keys where applicable)
- **Tens of gigabytes** of disk per release, for the ISO plus the VM disk

See [osw-builder](https://github.com/OSWatcher/osw-builder) for the full prerequisites and the
[first-capture tutorial](https://oswatcher.github.io/osw-builder/tutorials/first-capture.html),
which goes from zero to a captured Ubuntu image with a single Neo4j container and no product
keys.

## Pointing osw-builder at this stack

osw-builder writes through neogit, which reads its connection settings from environment variables.

**Neo4j:** the default, `bolt://localhost:7687` without credentials, already matches this stack. For
another instance, set `NEOGIT_NEO4J__HOST`, `NEOGIT_NEO4J__PORT`, `NEOGIT_NEO4J__USER` and
`NEOGIT_NEO4J__PASSWORD`. This stack's Neo4j and MinIO ports accept only local connections: to capture from
another host, set [`INTERNAL_BIND_ADDRESS`](deployment.md#initial-server-setup) on the server, and use that
address for `NEOGIT_NEO4J__HOST` and `NEOGIT_OBJECT__HOST`.

**MinIO (optional):** by default neogit stores file contents on the local filesystem, where the API
cannot read them. To serve them through the API and frontend, write them to this stack's MinIO:

```bash
export NEOGIT_OBJECT__PROVIDER=minio
export NEOGIT_OBJECT__HOST=127.0.0.1
export NEOGIT_OBJECT__PORT=9000
export NEOGIT_OBJECT__SECURE=false
export NEOGIT_OBJECT__KEY=minioadmin              # MINIO_ROOT_USER in .env
export NEOGIT_OBJECT__SECRET_KEY=oswatcher-local  # MINIO_ROOT_PASSWORD in .env
```

Use the root credentials: the `MINIO_ACCESS_KEY` user in `.env` is read-only. The `objects` bucket is
created by the first capture.
