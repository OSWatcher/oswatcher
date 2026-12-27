# Architecture

OSWatcher is a pipeline. An OS image goes in at one end; a queryable graph comes out the other.

```
        ISO  /  cloud golden image  /  raw disk image
                          │
                          ▼
              ┌───────────────────────┐
              │      osw-builder      │  build the VM with Packer, install updates,
              │   (capture pipeline)  │  mount the disk offline via libguestfs
              └───────────┬───────────┘
                          │
              ┌───────────┴───────────┐
              ▼                       ▼
     ┌─────────────────┐   ┌────────────────────────┐
     │     neogit      │──▶│   oswatcher-plugins    │  extract symbols, parsed
     │ Merkle snapshot │   │       (analysis)       │  structs, registry hives
     └────────┬────────┘   └───────────┬────────────┘
              │                        │
              ▼                        ▼
     ┌──────────────────────────────────────────────┐
     │  Neo4j    commits, trees, blobs, enrichment  │
     │  + oswatcher-procedures (custom tree diff)   │
     │  MinIO / S3    file contents keyed by SHA-1  │
     └──────────────────────┬───────────────────────┘
                            ▼
              ┌───────────────────────────┐
              │  graphql-api  →  frontend │
              └───────────────────────────┘
                            ▲
              orchestrated by this repository
```

## The deployment stack

`docker compose up -d` in this repository brings up the following services:

| Service | Image | Role |
|---------|-------|------|
| **Neo4j** | `neo4j` + APOC | Graph database holding OS snapshots as Merkle trees |
| **db-seed** | `neo4j` | On first boot, downloads the corpus dump and loads it before the database starts. See [building-a-corpus.md](building-a-corpus.md) |
| **procedure-init** | `ghcr.io/oswatcher/oswatcher-procedures` | Installs the [custom Neo4j diff procedures](https://github.com/OSWatcher/oswatcher-procedures) JAR into Neo4j's plugin volume before the database starts. In development, **procedure-builder** builds the JAR instead |
| **minio-security-check** | `alpine` | Refuses to start MinIO with the password `minioadmin`. Not in development |
| **MinIO** | `pgsty/minio` | S3-compatible object storage for file blobs. Empty by default: the published corpus has no file contents |
| **minio-init** | `pgsty/mc` | Creates or updates the read-only user the API downloads blobs with, and makes the `objects` bucket private if it exists |
| **API** | `ghcr.io/oswatcher/graphql-api` | GraphQL API over the graph, and blob downloads |
| **Traefik** | `traefik` | Reverse proxy. Terminates TLS when `HTTP_SCHEME=https`; the local default is plain HTTP |
| **Frontend** | `ghcr.io/oswatcher/frontend` | Vue 3 web UI |

The `ghcr.io/oswatcher` images are replaced by local builds in development.

Startup order:

1. `db-seed` and `procedure-init` must finish before Neo4j starts.
2. `minio-security-check` must pass before MinIO starts. `minio-init` runs once MinIO is healthy.
3. The API starts after `minio-init` finishes and Neo4j has started. It does not wait for Neo4j to be healthy.
4. Traefik starts last.

## Compose file layout

The stack is a base file plus one overlay:

| File | Purpose |
|------|---------|
| `compose.yml` | Base service definitions. Not runnable on its own: the `api` service has no image or build context until an overlay supplies one. |
| `compose.prod.yml` | Runs published images from GHCR. Selected by the committed `.env`, both for local evaluation and on a server. |
| `compose.dev.yml` | Builds the API, frontend and Neo4j procedures from sibling checkouts. See [development.md](development.md). |

The committed `.env` sets `COMPOSE_FILE=compose.yml:compose.prod.yml`, so plain `docker compose`
commands use the production overlay. Development needs `-f compose.yml -f compose.dev.yml` on every
command.

## Why a graph

Git already content-addresses a filesystem snapshot: identical files share a blob, identical
subtrees share a tree object. OSWatcher keeps that model but moves the object graph into Neo4j so
that:

- traversal works in **both** directions (a blob can enumerate every commit that contains it), and
- analysis output (symbols, structs, registry values) attaches to the same graph as first-class
  nodes, deduplicated and diffable exactly like file bytes.

[neogit](https://github.com/OSWatcher/osw-builder/tree/master/neogit) is the library that implements this. Its
[Why neogit?](https://github.com/OSWatcher/osw-builder/blob/master/neogit/docs/explanation/why-neogit.md)
document is the ten-minute version of the idea.
