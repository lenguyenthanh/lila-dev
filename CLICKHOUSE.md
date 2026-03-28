# ClickHouse Setup for lila-search

ClickHouse has been added to the Docker Compose setup for local development and testing of the Elasticsearch → ClickHouse migration.

## Quick Start

### Start ClickHouse

```bash
# Start only ClickHouse
docker compose --profile clickhouse up -d

# Or start with all lila-search services
docker compose --profile lila-search up -d

# Or start everything
docker compose --profile all up -d
```

### Verify ClickHouse is Running

```bash
# Check container status
docker ps | grep clickhouse

# Test HTTP interface
curl http://localhost:8123/ping
# Should return: Ok.

# Check server version
docker exec -it lila_clickhouse clickhouse-client --query "SELECT version()"
```

## Accessing ClickHouse

### 1. Command Line Client

```bash
# Interactive SQL shell
docker exec -it lila_clickhouse clickhouse-client

# Run a single query
docker exec -it lila_clickhouse clickhouse-client --query "SHOW DATABASES"

# Query with formatting
docker exec -it lila_clickhouse clickhouse-client --query "SELECT * FROM system.databases FORMAT Pretty"
```

### 2. Web UI (Tabix)

Open your browser to: **http://localhost:8093**

- Server: `http://clickhouse:8123` (or `http://172.22.0.18:8123` for direct access)
- User: `default`
- Password: (leave empty)
- Database: `lichess`

### 3. HTTP API

```bash
# Simple query via HTTP
curl 'http://localhost:8123/?query=SELECT+1'

# Query with JSON output
curl 'http://localhost:8123/?query=SELECT+*+FROM+system.databases&default_format=JSON'

# Insert data (example)
echo "INSERT INTO lichess.game (id, status, turns) VALUES ('test1', 30, 50)" | \
  curl 'http://localhost:8123/' --data-binary @-
```

### 4. From Application Code (Doobie/JDBC)

```scala
// JDBC URL for Doobie
val url = "jdbc:clickhouse://localhost:9000/lichess"

// Or for Scala code running in Docker
val url = "jdbc:clickhouse://clickhouse:9000/lichess"
```

## Database Setup

### Create the lichess Database

```bash
docker exec -it lila_clickhouse clickhouse-client --query "CREATE DATABASE IF NOT EXISTS lichess"
```

### Create the Game Table

```bash
docker exec -it lila_clickhouse clickhouse-client --multiquery << 'EOF'
CREATE TABLE IF NOT EXISTS lichess.game
(
    id String,
    status UInt8,
    turns UInt16,
    rated UInt8,
    perf UInt8,
    uids Array(String),
    winner LowCardinality(String),
    loser LowCardinality(String),
    winnerColor UInt8,
    whiteUser LowCardinality(String),
    blackUser LowCardinality(String),
    averageRating Nullable(UInt16),
    ai Nullable(UInt8),
    date DateTime,
    duration Nullable(UInt32),
    clockInit Nullable(UInt32),
    clockInc Nullable(UInt16),
    analysed UInt8,
    source Nullable(UInt8),
    _version DateTime DEFAULT now()
)
ENGINE = ReplacingMergeTree(_version)
PARTITION BY toYYYYMM(date)
ORDER BY (perf, date, id)
SETTINGS index_granularity = 8192;

-- Add secondary indexes
ALTER TABLE lichess.game ADD INDEX IF NOT EXISTS idx_status status TYPE minmax GRANULARITY 4;
ALTER TABLE lichess.game ADD INDEX IF NOT EXISTS idx_users uids TYPE bloom_filter GRANULARITY 1;
ALTER TABLE lichess.game ADD INDEX IF NOT EXISTS idx_rating averageRating TYPE minmax GRANULARITY 4;
EOF
```

### Insert Test Data

```bash
docker exec -it lila_clickhouse clickhouse-client --multiquery << 'EOF'
INSERT INTO lichess.game
(id, status, turns, rated, perf, uids, winner, loser, winnerColor,
 whiteUser, blackUser, averageRating, date, analysed)
VALUES
('game1', 30, 42, 1, 1, ['alice', 'bob'], 'alice', 'bob', 1, 'alice', 'bob', 1600, now(), 0),
('game2', 30, 65, 1, 2, ['charlie', 'david'], 'charlie', 'david', 1, 'charlie', 'david', 1800, now(), 1),
('game3', 30, 28, 0, 1, ['eve', 'frank'], 'eve', 'frank', 1, 'eve', 'frank', 1500, now(), 0);
EOF
```

### Query Test Data

```bash
docker exec -it lila_clickhouse clickhouse-client --query "
SELECT id, winner, loser, turns, averageRating, date
FROM lichess.game
FORMAT Pretty"
```

## Monitoring & Troubleshooting

### Check ClickHouse Logs

```bash
# View logs
docker logs lila_clickhouse

# Follow logs
docker logs -f lila_clickhouse

# View error log
docker exec -it lila_clickhouse cat /var/log/clickhouse-server/clickhouse-server.err.log
```

### Monitor Query Performance

```bash
# View recent queries
docker exec -it lila_clickhouse clickhouse-client --query "
SELECT
    query_start_time,
    query_duration_ms,
    read_rows,
    result_rows,
    query
FROM system.query_log
WHERE type = 'QueryFinish'
ORDER BY query_start_time DESC
LIMIT 10
FORMAT Pretty"
```

### Check Disk Usage

```bash
# Table sizes
docker exec -it lila_clickhouse clickhouse-client --query "
SELECT
    table,
    formatReadableSize(sum(bytes)) as size,
    sum(rows) as rows
FROM system.parts
WHERE active AND database = 'lichess'
GROUP BY table
FORMAT Pretty"
```

## Backups

### Create Manual Backup

```bash
# Using BACKUP command (ClickHouse 22.8+)
docker exec -it lila_clickhouse clickhouse-client --query "
BACKUP DATABASE lichess TO Disk('backups', 'manual_backup_$(date +%Y%m%d_%H%M%S)')"

# Verify backup
ls -lh clickhouse-backups/
```

### Restore from Backup

```bash
# Stop writes first (if applicable)
# Then restore
docker exec -it lila_clickhouse clickhouse-client --query "
RESTORE DATABASE lichess FROM Disk('backups', 'manual_backup_20241225_120000')"
```

## Configuration

### Custom Settings

Edit `conf/clickhouse/custom-config.xml` to customize ClickHouse settings.

After editing, restart ClickHouse:
```bash
docker compose restart clickhouse
```

### Memory Limits

Adjust memory limits in `docker-compose.yml`:
```yaml
environment:
  - CLICKHOUSE_MAX_MEMORY_USAGE=10000000000  # 10GB
```

## Common Operations

### Drop and Recreate Table

```bash
docker exec -it lila_clickhouse clickhouse-client --multiquery << 'EOF'
DROP TABLE IF EXISTS lichess.game;
-- Then run CREATE TABLE again
EOF
```

### Optimize Table (Force Merge)

```bash
docker exec -it lila_clickhouse clickhouse-client --query "
OPTIMIZE TABLE lichess.game FINAL"
```

### Check Table Schema

```bash
docker exec -it lila_clickhouse clickhouse-client --query "
DESCRIBE TABLE lichess.game FORMAT Pretty"
```

## Integration with lila-search

### Connection String

When migrating lila-search to use ClickHouse, update environment variables:

```yaml
# In docker-compose.yml for lila-search services
environment:
  - CLICKHOUSE_URI=http://clickhouse:8123
  - CLICKHOUSE_DATABASE=lichess
  # Or for native protocol (Doobie/JDBC)
  - CLICKHOUSE_JDBC_URL=jdbc:clickhouse://clickhouse:9000/lichess
```

### Network Access

ClickHouse is on the `lila-network` with:
- **IP**: `172.22.0.18`
- **Hostname**: `clickhouse` or `clickhouse.localhost`
- **HTTP Port**: 8123
- **Native Port**: 9000

## Profiles

ClickHouse is available in these Docker Compose profiles:
- `clickhouse` - ClickHouse only
- `search` - All search-related services (ES + CH)
- `lila-search` - Full lila-search stack
- `all` - Everything

## Resources

- **ClickHouse Documentation**: https://clickhouse.com/docs
- **SQL Reference**: https://clickhouse.com/docs/en/sql-reference
- **JDBC Driver**: https://github.com/ClickHouse/clickhouse-java
- **Migration Plan**: See `../lila-search/CLICKHOUSE_MIGRATION_PLAN.md`

## Troubleshooting

### ClickHouse Won't Start

Check logs:
```bash
docker logs lila_clickhouse
```

Common issues:
- Port conflict (8123 or 9000 already in use)
- Insufficient ulimit (check `ulimit -n`)
- Memory issues (check available RAM)

### Connection Refused

Ensure ClickHouse is healthy:
```bash
docker ps | grep clickhouse
# Should show "healthy" status

# Test connection
curl http://localhost:8123/ping
```

### Queries are Slow

- Check if table has proper indexes
- Run `OPTIMIZE TABLE` to merge parts
- Check query logs in `system.query_log`
- Adjust `ORDER BY` key if needed

## Next Steps

1. ✅ ClickHouse is running
2. Create the game table schema (see above)
3. Insert test data
4. Start developing the Doobie query layer
5. Test batch ingestion from MongoDB

For the full migration plan, see:
**`../lila-search/CLICKHOUSE_MIGRATION_PLAN.md`**
