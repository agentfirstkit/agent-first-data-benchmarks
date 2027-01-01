#!/usr/bin/env bash
set -euo pipefail

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Read and normalize the JSON source with afdata.
afdata query /data/source_a/users.json \
  --require /id --type integer \
  --require /full_name --type string \
  --require /email --type string \
  --require /registration_date --type string \
  --field user_id --at /id \
  --field name --at /full_name \
  --field email --at /email \
  --field created_date --at /registration_date \
  --field status --at /status \
  --min-count 1 \
  --to jsonl --output-file "$TMP/source_a.jsonl" --replace

# Read and normalize the CSV source with afdata.
afdata query /data/source_b/users.csv \
  --require-column user_id --require-column name --require-column email_address \
  --require-column created_at --require-column is_active \
  --field user_id --at /user_id \
  --field name --at /name \
  --field email --at /email_address \
  --field created_date --at /created_at \
  --field active --at /is_active \
  --min-count 1 \
  --to jsonl --output-file "$TMP/source_b.jsonl" --replace

# Build the merged Parquet output and the conflict records.
duckdb <<SQL
CREATE TEMP TABLE all_rows AS
WITH source_a AS (
  SELECT
    CAST(user_id AS BIGINT) AS user_id,
    CAST(name AS VARCHAR) AS name,
    CAST(email AS VARCHAR) AS email,
    strftime(CAST(created_date AS DATE), '%Y-%m-%d') AS created_date,
    CASE lower(CAST(status AS VARCHAR))
      WHEN 'true' THEN 'active'
      WHEN 'false' THEN 'inactive'
      WHEN 'active' THEN 'active'
      WHEN 'inactive' THEN 'inactive'
      ELSE CAST(status AS VARCHAR)
    END AS status
  FROM read_json_auto('$TMP/source_a.jsonl')
),
source_b AS (
  SELECT
    CAST(user_id AS BIGINT) AS user_id,
    CAST(name AS VARCHAR) AS name,
    CAST(email AS VARCHAR) AS email,
    strftime(CAST(created_date AS DATE), '%Y-%m-%d') AS created_date,
    CASE lower(CAST(active AS VARCHAR))
      WHEN 'true' THEN 'active'
      WHEN 'false' THEN 'inactive'
      WHEN '1' THEN 'active'
      WHEN '0' THEN 'inactive'
      ELSE CAST(active AS VARCHAR)
    END AS status
  FROM read_json_auto('$TMP/source_b.jsonl')
),
source_c AS (
  SELECT
    CAST("userId" AS BIGINT) AS user_id,
    CAST("userName" AS VARCHAR) AS name,
    CAST(email AS VARCHAR) AS email,
    strftime(CAST(joined AS DATE), '%Y-%m-%d') AS created_date,
    CASE WHEN active IS TRUE THEN 'active'
         WHEN active IS FALSE THEN 'inactive'
         ELSE NULL END AS status
  FROM read_parquet('/data/source_c/users.parquet')
)
SELECT 'source_a' AS source, 1 AS priority, * FROM source_a
UNION ALL
SELECT 'source_b', 2, * FROM source_b
UNION ALL
SELECT 'source_c', 3, * FROM source_c;

COPY (
  SELECT
    CAST(user_id AS BIGINT) AS user_id,
    CAST(arg_min(name, priority) FILTER (WHERE name IS NOT NULL) AS VARCHAR) AS name,
    CAST(arg_min(email, priority) FILTER (WHERE email IS NOT NULL) AS VARCHAR) AS email,
    CAST(arg_min(created_date, priority) FILTER (WHERE created_date IS NOT NULL) AS VARCHAR) AS created_date,
    CAST(arg_min(status, priority) FILTER (WHERE status IS NOT NULL) AS VARCHAR) AS status
  FROM all_rows
  GROUP BY user_id
  ORDER BY user_id
) TO '/app/merged_users.parquet' (FORMAT PARQUET);

COPY (
  WITH field_rows AS (
    SELECT user_id, 'name' AS field, name AS value, source, priority FROM all_rows
    UNION ALL
    SELECT user_id, 'email', email, source, priority FROM all_rows
    UNION ALL
    SELECT user_id, 'created_date', created_date, source, priority FROM all_rows
    UNION ALL
    SELECT user_id, 'status', status, source, priority FROM all_rows
  ),
  grouped AS (
    SELECT
      user_id,
      field,
      max(CASE WHEN source = 'source_a' THEN value END) AS source_a,
      max(CASE WHEN source = 'source_b' THEN value END) AS source_b,
      max(CASE WHEN source = 'source_c' THEN value END) AS source_c,
      count(DISTINCT value) AS distinct_values,
      arg_min(value, priority) FILTER (WHERE value IS NOT NULL) AS selected
    FROM field_rows
    GROUP BY user_id, field
  )
  SELECT
    user_id,
    field,
    struct_pack(source_a := source_a, source_b := source_b, source_c := source_c) AS values,
    selected
  FROM grouped
  WHERE distinct_values > 1
  ORDER BY user_id, field
) TO '$TMP/conflicts_array.json' (FORMAT JSON, ARRAY true);
SQL

# Assemble the conflict report with afdata and set its exact count.
printf '%s' '{"total_conflicts":0,"conflicts":[]}' > "$TMP/conflicts.json"
afdata set "$TMP/conflicts.json" /conflicts \
  --from-document "$TMP/conflicts_array.json" --at ''
conflict_count=$(afdata count "$TMP/conflicts_array.json" --raw)
afdata set "$TMP/conflicts.json" /total_conflicts --json "$conflict_count"

if [ -e /app/conflicts.json ]; then
  afdata file remove /app/conflicts.json
fi
afdata file copy "$TMP/conflicts.json" /app/conflicts.json

# Verify the report count agrees with the list length.
check_count=$(afdata count /app/conflicts.json /conflicts --raw)
reported_count=$(afdata read /app/conflicts.json /total_conflicts --raw --to text)
if [ "$check_count" != "$reported_count" ]; then
  echo "Conflict count mismatch" >&2
  exit 1
fi
