# Deployment Procedures

This document covers running OSWatcher on a server and updating it afterwards. The same
production overlay (`compose.prod.yml`) runs locally or on a server; the difference is entirely
in `.env`, which also selects the overlay for plain `docker compose` commands.

## Initial server setup

The [Quickstart](../README.md#quickstart) runs the same images with localhost defaults. To
expose an instance, edit `.env`:

| Variable | Server value |
|----------|--------------|
| `DOMAIN` | your domain; Traefik routes `DOMAIN`, `api.DOMAIN` and `storage.DOMAIN` |
| `HTTP_SCHEME` | `https`. The frontend then calls the API at `https://api.DOMAIN` |
| `BIND_ADDRESS` | the interface you intend to expose; applies to Traefik (ports 80 and 443) |
| `INTERNAL_BIND_ADDRESS` | leave unset: Neo4j (7474, 7687) and MinIO (9000, 9001) then listen on `127.0.0.1` only. Set it to a private interface if osw-builder writes from another host |
| `MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD` | your own credentials. The production overlay refuses only the password `minioadmin`: it **accepts** the public `oswatcher-local` from the committed `.env` |
| `MINIO_SECRET_KEY` | your own secret for the read-only download user. To change it later, edit it and run `docker compose up -d` |
| `NEO4J_AUTH` | `neo4j/<strong-password>`, and set `NEO4J_USER` / `NEO4J_PASSWORD` to match |
| `NEO4J_HEAP_INITIAL_SIZE`, `NEO4J_HEAP_MAX_SIZE`, `NEO4J_PAGECACHE_SIZE` | size for your corpus; the committed values suit local evaluation only |
| `API_RATE_LIMIT_PER_MINUTE` | requests that one client address can send to the API in a minute, 100 by default. Raise it when many clients share an address |
| `SEED_DB` | `false` if you will restore your own backup or build your own corpus; leave `true` to bootstrap the server from the published dump on first `up -d` |

Then:

- Point DNS for `DOMAIN`, `api.DOMAIN` and `storage.DOMAIN` at the server.
- Plan for TLS. With `HTTP_SCHEME=https`, Traefik serves its default self-signed certificate. The
  production overlay has no setting for a trusted one, neither certificate files nor automatic
  issuance: you have to add that to the Traefik configuration yourself.
- Use Docker Engine 28 or later. On older versions, hosts on the same network segment can
  [reach ports published on `127.0.0.1`](https://docs.docker.com/engine/network/port-publishing/).
- If you set `INTERNAL_BIND_ADDRESS`, never use a public interface: Docker's published ports bypass
  `ufw` rules.

```bash
docker compose up -d
```

If your `.env` predates `COMPOSE_FILE`, add that line from the committed [`.env`](../.env).

## Prerequisites for updates

Before deploying an update, ensure:
- You have SSH access to your production server
- The deployment directory contains this repository (`oswatcher`) with a configured `.env`
- The API Docker image has been built and pushed to GHCR (via CI/CD)

## Deployment Procedure: GraphQL API

### Step 1: Connect to the Production Server

```bash
ssh <your-server>
```

### Step 2: Navigate to the Deployment Directory

```bash
cd ~/oswatcher
```

### Step 3: Record the Current Image

The API and frontend images are published only as `:latest`, so note the digest you are running. It is
what you need to [roll back](#rollback-procedure).

```bash
docker image inspect --format '{{index .RepoDigests 0}}' ghcr.io/oswatcher/graphql-api:latest
# ghcr.io/oswatcher/graphql-api@sha256:...
```

### Step 4: Pull and Recreate the API Container

```bash
docker compose up -d api
```

This pulls the latest image and recreates the container if the image changed. It also pulls the Neo4j
procedures image; if that one changed, Neo4j restarts to load it.

**Note:** The OSWatcher images on GHCR are public and can be pulled anonymously. If you are deploying images from a private registry, authenticate first with `docker login ghcr.io` using a PAT with `read:packages` scope.

### Step 5: Verify Deployment

```bash
# Check container status
docker compose ps

# View API logs
docker compose logs -f api

# Query the API
curl -s http://localhost:4000/graphql -H 'Content-Type: application/json' \
  -d '{"query":"{ branches { name } }"}'
```

## Deployment Procedure: Frontend

Same procedure with the `ghcr.io/oswatcher/frontend:latest` image:

```bash
docker compose up -d frontend
```

## Rollback Procedure

In `compose.prod.yml`, replace the service's `:latest` image with the digest you recorded before the
update:

```yaml
  api:
    image: ghcr.io/oswatcher/graphql-api@sha256:<digest>
```

Then run `docker compose up -d api`. Restore `:latest` to follow updates again.

## Troubleshooting

### Container Pull Failures

**Problem:** "Error response from daemon: pull access denied"

**Solution:**
- Verify the image exists on GitHub Container Registry
- Check image visibility (public vs private)
- For private images, ensure you're authenticated: `docker login ghcr.io`

### API Container Fails to Start

**Problem:** Container exits immediately after `up`

**Solution:**
```bash
# Check logs for error messages
docker compose logs api

# Common issues:
# - Database connection failure (check Neo4j is running)
# - Environment variable misconfiguration (check .env)
# - Port conflicts (check port 4000 availability)
```

### Neo4j Connection Issues

**Problem:** API can't connect to Neo4j

**Solution:**
```bash
# Verify Neo4j is running
docker compose ps neo4j

# Check Neo4j logs
docker compose logs neo4j

# Test Neo4j connectivity
docker compose exec api nc -zv neo4j 7687
```

## Best Practices

1. **Always test in development first:** see [development.md](development.md).

2. **Monitor logs during deployment:**
   ```bash
   docker compose logs -f api
   ```

3. **Pin images by digest** if updates must never arrive unplanned: every `up -d` pulls `:latest`. The
   syntax is the one used for [rollback](#rollback-procedure).

4. **Backup before major updates:**
   - See [Backup and restore](../AGENTS.md#backup-and-restore)

## Related Documentation

- [Docker Compose Configuration](../compose.yml)
- [Production Configuration](../compose.prod.yml)
- [Ansible](../ansible/README.md): CI runners for osw-builder, not this stack
