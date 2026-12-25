#!/bin/bash

# Offline Neo4j restore with docker compose
BACKUP_FILE="$1"
PROD_DEV="${2:-prod}"
COMPOSE_CMD="docker compose -f compose.yml -f compose.${PROD_DEV}.yml"

if [ -z "$BACKUP_FILE" ]; then
    echo "Usage: $0 <backup_file> [prod|dev]   (default: prod)"
    echo "Example: $0 neo4j-backup.dump"
    exit 1
fi

if [ ! -f "$BACKUP_FILE" ]; then
    echo "Error: Backup file '$BACKUP_FILE' not found"
    exit 1
fi

set -eu

# Stop Neo4j service
echo "Stopping Neo4j..."
$COMPOSE_CMD stop neo4j

# db-seed has the server's Neo4j version and the data volume
echo "Restoring backup from $BACKUP_FILE to neo4j database..."
$COMPOSE_CMD run --rm --no-deps -T \
  -v "$(realpath "$BACKUP_FILE")":/backup/neo4j.dump:ro \
  --entrypoint bash db-seed -c \
  "neo4j-admin database load --from-path=/backup neo4j --overwrite-destination --verbose && echo restored > /data/.oswatcher-seed-version"

# Start Neo4j service
echo "Starting Neo4j..."
$COMPOSE_CMD up -d --wait neo4j

echo "Testing restored database..."
$COMPOSE_CMD exec -T neo4j sh -c 'cypher-shell -u "${NEO4J_AUTH%%/*}" -p "${NEO4J_AUTH#*/}" "SHOW DATABASES; MATCH (n) RETURN count(*);"'

echo "Restore completed!"
