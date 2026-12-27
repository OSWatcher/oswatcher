# AGENTS.md

Entry point of the OSWatcher project: the Docker Compose stack that runs the platform (Neo4j, MinIO,
GraphQL API, frontend, Traefik), plus the project README and docs. Service code lives in the
[sibling repositories](#sibling-repositories).

## Rules

- **Never run `docker compose down -v`.** It deletes the database and blobs, and also the 2.6 GB seed
  cache and the Neo4j plugin volume.
- Do not rewrite git history or drop the `v0-legacy` tag: they preserve the original 2016 framework.
- `.env` is committed on purpose, with localhost-only credentials. Do not put real secrets in it.

## Default stack (published images)

```bash
docker compose up -d         # ~6 s once seeded; API and frontend answer a few seconds later
docker compose restart api   # ~12 s
docker compose down          # ~40 s, keeps the data
```

- The first `up -d` blocks ~4 min: 2.57 GB download, then load (~15 GB on disk). Use a long timeout.
- Seeding progress: `docker compose logs --tail 3 db-seed`. **Always tail**: the first boot writes ~50,000 lines.

## Dev stack (API, frontend and procedures built from `../`)

```bash
docker compose -f compose.yml -f compose.dev.yml up -d --build
docker compose -f compose.yml -f compose.dev.yml down
```

- A cold build can exceed 30 min (npm, Maven); set the timeout accordingly. With cached layers: ~40 s.
- Every Compose command for this stack needs both `-f` flags; without them it targets the default stack.
- Both stacks share ports, project name and volumes: `down` one before starting the other. No re-seed.

## URLs

| Surface | Default | Dev |
|---|---|---|
| Frontend | <http://localhost> (Traefik only, no host port) | <http://localhost:5173> |
| GraphQL | <http://localhost:4000/graphql>, <http://api.localhost/graphql> | <http://localhost:4000/graphql> |
| Neo4j | <http://localhost:7474>, `bolt://localhost:7687`, no login | same |
| MinIO console | <http://localhost:9001>, `minioadmin` / `oswatcher-local` | same |
| MinIO S3 | <http://localhost:9000>; read-only user `api-blob-download` / `oswatcher-local-api` | same |

## Smoke tests

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://localhost/          # 200 (dev: http://localhost:5173/)
curl -s http://localhost:4000/graphql -H 'Content-Type: application/json' \
  -d '{"query":"{ branches { name } }"}'                            # {"data":{"branches":[{"name":"windows"},...
docker compose exec -T neo4j cypher-shell 'MATCH (n) RETURN count(n);'                  # 6960880
docker compose exec -T neo4j cypher-shell 'MATCH (b:Branch) RETURN count(b);'           # 72
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:9000/minio/health/live   # 200
```

Counts are for `SEED_DB_VERSION=2026-09-09`. The API has no `/health` route.

UI routes are `/`, `/inspect/<commit>`, `/inspect/<base>/vs/<diffee>`, `/heatmap`, `/compare`, `/timeline`
and `/provenance`. Deep links into the seeded corpus, relative to the frontend URL (parameters and UI
limits: `../frontend/AGENTS.md`):

| Open | Expect |
|---|---|
| `/?branch=windows` | `win11-25h2-26100.265` at the top of the graph |
| `/inspect/2e861a977030cdc24d663f9ea418f8de0f9883e6?branch=ubuntu-server&at=/etc/ssh&select=sshd_config` | `/etc/ssh`, `sshd_config` highlighted |
| `/inspect/cc0fb1689e650b3a4339de8b1ffd8bcad894b61d?branch=windows&at=/Windows/System32/ntoskrnl.exe::HAS_SYMBOL&select=NtCreateFile&filter=NtCreateFile` | `NtCreateFile 0x00000000008EE4A0` |
| `/inspect/4b244798e292430d8d90998a4a96d442c5f2a50b/vs/9709f7f3c2a997a4e56c001e985dc36842db42ae?branch=windows&at=/Windows/System32/ntoskrnl.exe::HAS_STRUCT&open=_EPROCESS&filter=_EPROCESS` | `_EPROCESS`, Modified, `0xB80 → 0x840` |
| `/heatmap?branch=windows&at=/Windows/System32&set=STABLE` | 139 rows, the same in the 27 commits that have the directory |
| `/compare?commit=cc0fb1689e650b3a4339de8b1ffd8bcad894b61d&commit=7b3a20c066fb6e91fa87faf95821dd6cf1b10507` | Windows 11 25H2 and Ubuntu 25.04 side by side: 39 rows, all in Unique |
| `/timeline?branch=windows&at=/Windows/System32/ntoskrnl.exe::HAS_STRUCT/_EPROCESS/Token` | 6 changes, from `0x208` to `0x248` |
| `/provenance?kind=Blob&hash=52119ad521fc7a152ba90b758b327a71e08ca707&at=/etc/ssh/sshd_config` | All 42 places of this `sshd_config`, in 3 branches |

## Gotchas

- **Downloads:** MinIO starts empty, without an `objects` bucket, so `/blob/<hash>` returns 502. Only
  Windows PE files that Winbindex knows download, through `/blob/<hash>?filename=<name>`.
- **Registry:** every value in the seeded corpus is `[REDACTED]`. That is the data, not a bug.
- **Published images:** API and frontend have only a `:latest` tag, built from `master`; a sibling checkout on
  another branch does not match it. Every default `up` contacts ghcr.io (`pull_policy: always`).
- **Dev Traefik** routes only the API, on `https://api.localhost`, with Traefik's default certificate
  (`curl -k`): `certs/cert.pem` and `key.pem` are gitignored and absent, hence its `Unable to parse
  certificate` log errors. Use port 4000. The Traefik dashboard is not reachable in either stack.
- **`.env`:** `HTTP_SCHEME` is also the Traefik entrypoint name, so only `http` or `https` work.
  `NEO4J_HEAP_*` and `NEO4J_PAGECACHE_SIZE` have no effect in dev. The MinIO password check rejects only
  `minioadmin`, not the committed `oswatcher-local`.

## Backup and restore

Run from the repository root. The last argument is the stack, `prod` (default) or `dev`.

```bash
./scripts/neo4j-backup.sh                             # stops Neo4j ~5 min, writes 2.6 GB to backups/
./scripts/minio-backup.sh                             # needs network (apt-get in a container)
./scripts/restore-neo4j-volume.sh <backup.tar.gz>     # overwrites the database with a neo4j-backup.sh archive
./scripts/restore-backup-offline.sh <file.dump>       # overwrites the database with a neo4j-admin dump
```

`db-seed` never overwrites a restored database, even when `SEED_DB_VERSION` changes.

## Sibling repositories

Checked out next to this one. Each has its own `AGENTS.md`; read it before working there.

- Run by the stack: `../graphql-api` (GraphQL and blobs), `../frontend` (Vue UI), `../oswatcher-procedures`
  (Neo4j tree-diff JAR).
- Build a corpus: `../osw-builder`, which holds `osw-builder/` (captures OS images), `oswatcher-plugins/`
  (extracts symbols, structs and registry) and `neogit/` (stores both in the graph).

## Where the rest lives

| File | Covers |
|---|---|
| [README.md](README.md) | Project overview, example Cypher queries, graph schema, all repositories |
| [docs/architecture.md](docs/architecture.md) | Pipeline, services, startup order, Compose file layout |
| [docs/development.md](docs/development.md) | Dev setup, what dev mode changes, API debug logs |
| [docs/building-a-corpus.md](docs/building-a-corpus.md) | Seeding rules, connecting osw-builder to this stack |
| [docs/deployment.md](docs/deployment.md) | Server `.env`, updates, rollback, troubleshooting |
| [ansible/README.md](ansible/README.md) | CI runners for osw-builder, unrelated to this stack |
