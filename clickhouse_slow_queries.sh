#!/usr/bin/env bash
# Show the 10 slowest ClickHouse queries in the last 24 hours
#
# Usage: ./scripts/slow-queries.sh [clickhouse-host]
# Default host: 127.0.0.1:8123

HOST="${1:-127.0.0.1:8123}"

clickhouse-client --host "${HOST%%:*}" --port "${HOST##*:}" --query "
SELECT
    query_duration_ms / 1000 AS duration_sec,
    formatReadableSize(memory_usage) AS peak_memory,
    formatReadableSize(read_bytes) AS read_data,
    read_rows,
    type,
    query_id,
    replaceRegexpAll(query, '\n', ' ') AS query_short
FROM system.query_log
WHERE event_time > now() - INTERVAL 24 HOUR
  AND type IN ('QueryFinish', 'ExceptionWhileProcessing')
  AND is_initial_query = 1
  AND query NOT LIKE '%system.query_log%'
ORDER BY query_duration_ms DESC
LIMIT 10
FORMAT PrettyCompactMonoBlock
"
