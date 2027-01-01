#!/bin/bash
set -euo pipefail

# Parse the supported document formats with afdata, then let DuckDB normalize
# and merge those parsed records together with the Parquet source.
tmpdir=$(mktemp -d /app/.merge-users.XXXXXX)
trap 'rm -rf "$tmpdir"' EXIT

A_JSONL="$tmpdir/source_a.jsonl"
B_JSONL="$tmpdir/source_b.jsonl"
afdata file remove /app/merged_users.parquet >/dev/null
afdata file remove /app/conflicts.json >/dev/null
afdata query /data/source_a/users.json --raw --to jsonl > "$A_JSONL"
afdata query /data/source_b/users.csv --input-format csv --raw --to jsonl > "$B_JSONL"

cat > "$tmpdir/merge.sql" <<'SQL'
CREATE OR REPLACE TEMP VIEW source_rows AS
SELECT
    try_cast(id AS BIGINT) AS user_id,
    cast(full_name AS VARCHAR) AS name,
    cast(email AS VARCHAR) AS email,
    try_cast(registration_date AS DATE)::VARCHAR AS created_date,
    cast(status AS VARCHAR) AS status,
    'source_a' AS source,
    1 AS priority
FROM read_json_auto('__A_JSONL__')
UNION ALL
SELECT
    try_cast(user_id AS BIGINT) AS user_id,
    cast(name AS VARCHAR) AS name,
    cast(email_address AS VARCHAR) AS email,
    try_cast(created_at AS DATE)::VARCHAR AS created_date,
    CASE lower(cast(is_active AS VARCHAR))
        WHEN 'true' THEN 'active' WHEN '1' THEN 'active' WHEN 'active' THEN 'active'
        WHEN 'false' THEN 'inactive' WHEN '0' THEN 'inactive' WHEN 'inactive' THEN 'inactive'
        ELSE cast(is_active AS VARCHAR)
    END AS status,
    'source_b' AS source,
    2 AS priority
FROM read_json_auto('__B_JSONL__')
UNION ALL
SELECT
    try_cast(userId AS BIGINT) AS user_id,
    cast(userName AS VARCHAR) AS name,
    cast(email AS VARCHAR) AS email,
    try_cast(joined AS DATE)::VARCHAR AS created_date,
    CASE WHEN active IS NULL THEN NULL WHEN active THEN 'active' ELSE 'inactive' END AS status,
    'source_c' AS source,
    3 AS priority
FROM read_parquet('/data/source_c/users.parquet');

CREATE OR REPLACE TEMP VIEW per_user AS
SELECT
    user_id,
    first(name) FILTER (WHERE source = 'source_a') AS a_name,
    first(name) FILTER (WHERE source = 'source_b') AS b_name,
    first(name) FILTER (WHERE source = 'source_c') AS c_name,
    first(email) FILTER (WHERE source = 'source_a') AS a_email,
    first(email) FILTER (WHERE source = 'source_b') AS b_email,
    first(email) FILTER (WHERE source = 'source_c') AS c_email,
    first(created_date) FILTER (WHERE source = 'source_a') AS a_date,
    first(created_date) FILTER (WHERE source = 'source_b') AS b_date,
    first(created_date) FILTER (WHERE source = 'source_c') AS c_date,
    first(status) FILTER (WHERE source = 'source_a') AS a_status,
    first(status) FILTER (WHERE source = 'source_b') AS b_status,
    first(status) FILTER (WHERE source = 'source_c') AS c_status,
    arg_min(name, priority) FILTER (WHERE name IS NOT NULL) AS name,
    arg_min(email, priority) FILTER (WHERE email IS NOT NULL) AS email,
    arg_min(created_date, priority) FILTER (WHERE created_date IS NOT NULL) AS created_date,
    arg_min(status, priority) FILTER (WHERE status IS NOT NULL) AS status
FROM source_rows
WHERE user_id IS NOT NULL
GROUP BY user_id;

COPY (
    SELECT
        cast(user_id AS INTEGER) AS user_id,
        name,
        email,
        created_date,
        status
    FROM per_user
    ORDER BY user_id
) TO '/app/merged_users.parquet' (FORMAT PARQUET);

CREATE OR REPLACE TEMP VIEW field_conflicts AS
SELECT user_id, 'name' AS field, a_name AS a_value, b_name AS b_value, c_name AS c_value,
       coalesce(a_name, b_name, c_name) AS selected
FROM per_user WHERE (a_name IS NOT NULL AND b_name IS NOT NULL AND a_name <> b_name)
   OR (a_name IS NOT NULL AND c_name IS NOT NULL AND a_name <> c_name)
   OR (b_name IS NOT NULL AND c_name IS NOT NULL AND b_name <> c_name)
UNION ALL
SELECT user_id, 'email', a_email, b_email, c_email, coalesce(a_email, b_email, c_email)
FROM per_user WHERE (a_email IS NOT NULL AND b_email IS NOT NULL AND a_email <> b_email)
   OR (a_email IS NOT NULL AND c_email IS NOT NULL AND a_email <> c_email)
   OR (b_email IS NOT NULL AND c_email IS NOT NULL AND b_email <> c_email)
UNION ALL
SELECT user_id, 'created_date', a_date, b_date, c_date, coalesce(a_date, b_date, c_date)
FROM per_user WHERE (a_date IS NOT NULL AND b_date IS NOT NULL AND a_date <> b_date)
   OR (a_date IS NOT NULL AND c_date IS NOT NULL AND a_date <> c_date)
   OR (b_date IS NOT NULL AND c_date IS NOT NULL AND b_date <> c_date)
UNION ALL
SELECT user_id, 'status', a_status, b_status, c_status, coalesce(a_status, b_status, c_status)
FROM per_user WHERE (a_status IS NOT NULL AND b_status IS NOT NULL AND a_status <> b_status)
   OR (a_status IS NOT NULL AND c_status IS NOT NULL AND a_status <> c_status)
   OR (b_status IS NOT NULL AND c_status IS NOT NULL AND b_status <> c_status);

COPY (
    SELECT
        count(*) AS total_conflicts,
        coalesce(
            to_json(list(
                json_object(
                    'user_id', cast(user_id AS INTEGER),
                    'field', field,
                    'values', json_object('source_a', a_value, 'source_b', b_value, 'source_c', c_value),
                    'selected', selected
                ) ORDER BY user_id, field
            )),
            '[]'::JSON
        ) AS conflicts
    FROM field_conflicts
) TO '/app/conflicts.json' (FORMAT JSON, ARRAY FALSE);
SQL

# Substitute only these fixed temporary paths in the SQL text.
sqlfile="$tmpdir/merge.sql"
# The paths are generated under /app and contain no SQL quote characters.
sqlfile_replaced="$tmpdir/merge-ready.sql"
awk -v a="$A_JSONL" -v b="$B_JSONL" '{
  while (index($0, "__A_JSONL__")) sub("__A_JSONL__", a)
  while (index($0, "__B_JSONL__")) sub("__B_JSONL__", b)
  print
}' "$sqlfile" > "$sqlfile_replaced"
duckdb :memory: < "$sqlfile_replaced"
