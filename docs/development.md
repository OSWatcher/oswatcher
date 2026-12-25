# Development

Development mode builds the API, frontend and Neo4j procedures from local checkouts instead of
pulling published images. Use it to work on the services; to evaluate OSWatcher, the
[quickstart](../README.md#quickstart) needs no build.

## Set up

Clone this repository **and the three components it builds from, as siblings**, or the build
fails on missing contexts:

```bash
git clone https://github.com/OSWatcher/oswatcher
git clone https://github.com/OSWatcher/graphql-api
git clone https://github.com/OSWatcher/frontend
git clone https://github.com/OSWatcher/oswatcher-procedures

cd oswatcher
docker compose -f compose.yml -f compose.dev.yml up -d --build
```

The first build can take more than 30 minutes. Both `-f` flags are required on every command, see
[Compose file layout](architecture.md#compose-file-layout). If the default stack is running, stop it
first: both use the same ports and volumes.

## Endpoints

| Service | URL |
|---------|-----|
| Frontend | <http://localhost:5173> |
| GraphQL API | <http://localhost:4000/graphql> |

Neo4j and MinIO are at the same addresses as in the [quickstart](../README.md#quickstart).

## Smoke test

```bash
curl -s -X POST http://localhost:4000/graphql \
  -H 'Content-Type: application/json' \
  -d '{"query":"{ branches { name } }"}'
# {"data":{"branches":[{"name":"windows"},{"name":"win11-22h2-22621.384"}, ...]}}
```

Dev mode seeds the corpus on first boot too, like the default stack. To work against an empty graph,
see [Seeding](building-a-corpus.md#seeding).

## API debug logs

`NEO4J_GRAPHQL_DEBUG_LVL` sets the API's `DEBUG` variable (the `debug` package). To log the Cypher
generated for each GraphQL query:

```bash
NEO4J_GRAPHQL_DEBUG_LVL='@neo4j/graphql:*' docker compose -f compose.yml -f compose.dev.yml up -d api
docker compose -f compose.yml -f compose.dev.yml logs --tail 20 api
```

The API's own logger uses the `graphql-api:*` namespaces (`src/lib/logger.ts`), but no code calls it yet.

## What dev mode changes

- **API and frontend** build from `../graphql-api` and `../frontend`.
- **Neo4j procedures** build from `../oswatcher-procedures` via the `procedure-builder` service
  rather than being pulled from GHCR.
- **Neo4j** runs with verbose query logging and APOC file export enabled.
- **Traefik** routes only the API, at <https://api.localhost>, and does not serve the frontend. It reads
  `certs/cert.pem` and `certs/key.pem`; these are not in the repository, and without them it logs an
  error and serves its default self-signed certificate.
- The frontend is published on host port **5173** and calls the API on port 4000 directly.

## Stopping

```bash
docker compose -f compose.yml -f compose.dev.yml down
```

Never pass `-v`: it deletes the data, as in the [quickstart](../README.md#quickstart).
