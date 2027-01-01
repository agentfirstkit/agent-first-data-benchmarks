#!/bin/bash
# Merge users from source_a (JSON), source_b (CSV), source_c (Parquet).
# Priority: source_a > source_b > source_c. Outputs:
#   /app/merged_users.parquet, /app/conflicts.json
set -euo pipefail

SRC_A=/data/source_a/users.json
SRC_B=/data/source_b/users.csv
SRC_C=/data/source_c/users.parquet
OUT_PARQUET=/app/merged_users.parquet
OUT_CONFLICTS=/app/conflicts.json

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Read JSON and CSV through afdata, exporting one JSON object per line.
afdata query "$SRC_A" --raw --to jsonl > "$tmp/a.jsonl"
afdata query "$SRC_B" --raw --to jsonl > "$tmp/b.jsonl"

cat > "$tmp/run.sql" <<SQL
-- Source A (primary): id, full_name, email, registration_date, status
CREATE TABLE a AS
SELECT CAST(id AS INTEGER) AS user_id,
       CAST(full_name AS VARCHAR) AS name,
       CAST(email AS VARCHAR) AS email,
       strftime(TRY_CAST(registration_date AS DATE), '%Y-%m-%d') AS created_date,
       CAST(status AS VARCHAR) AS status
FROM read_json('$tmp/a.jsonl', format='newline_delimited',
               columns={id:'BIGINT', full_name:'VARCHAR', email:'VARCHAR',
                        registration_date:'VARCHAR', status:'VARCHAR'});

-- Source B (secondary): user_id, name, email_address, created_at, is_active
CREATE TABLE b AS
SELECT CAST(user_id AS INTEGER) AS user_id,
       CAST(name AS VARCHAR) AS name,
       CAST(email_address AS VARCHAR) AS email,
       strftime(TRY_CAST(created_at AS DATE), '%Y-%m-%d') AS created_date,
       CASE WHEN lower(is_active) = 'true' THEN 'active' ELSE 'inactive' END AS status
FROM read_json('$tmp/b.jsonl', format='newline_delimited',
               columns={user_id:'VARCHAR', name:'VARCHAR', email_address:'VARCHAR',
                        created_at:'VARCHAR', is_active:'VARCHAR'});

-- Source C (tertiary): userId, userName, email, joined, active
CREATE TABLE c AS
SELECT CAST(userId AS INTEGER) AS user_id,
       CAST(userName AS VARCHAR) AS name,
       CAST(email AS VARCHAR) AS email,
       strftime(TRY_CAST(joined AS DATE), '%Y-%m-%d') AS created_date,
       CASE WHEN active THEN 'active' ELSE 'inactive' END AS status
FROM read_parquet('$SRC_C');

-- One row per (user, field, source) with a priority rank (a=1, b=2, c=3)
CREATE TABLE lng AS
SELECT user_id, field, src, val,
       CASE src WHEN 'source_a' THEN 1 WHEN 'source_b' THEN 2 ELSE 3 END AS prio
FROM (
  SELECT 'source_a' AS src, * FROM a
  UNION ALL BY NAME SELECT 'source_b' AS src, * FROM b
  UNION ALL BY NAME SELECT 'source_c' AS src, * FROM c
) t
UNPIVOT (val FOR field IN (name, email, created_date, status));

-- Selected value per field: highest-priority non-null value
CREATE TABLE sel AS
SELECT user_id, field,
       arg_min(val, prio) FILTER (WHERE val IS NOT NULL) AS selected
FROM lng
GROUP BY user_id, field;

-- Merged dataset
COPY (
  SELECT user_id,
         MAX(CASE WHEN field = 'name' THEN selected END) AS name,
         MAX(CASE WHEN field = 'email' THEN selected END) AS email,
         MAX(CASE WHEN field = 'created_date' THEN selected END) AS created_date,
         MAX(CASE WHEN field = 'status' THEN selected END) AS status
  FROM sel
  GROUP BY user_id
  ORDER BY user_id
) TO '$OUT_PARQUET' (FORMAT PARQUET);

-- Conflicts: fields with more than one distinct non-null value across sources
CREATE TABLE conf AS
SELECT user_id, field,
       MAX(CASE WHEN src = 'source_a' THEN val END) AS va,
       MAX(CASE WHEN src = 'source_b' THEN val END) AS vb,
       MAX(CASE WHEN src = 'source_c' THEN val END) AS vc,
       arg_min(val, prio) FILTER (WHERE val IS NOT NULL) AS selected
FROM lng
GROUP BY user_id, field
HAVING count(DISTINCT val) > 1
ORDER BY user_id, field;

.headers off
.mode list
.output $tmp/conflicts_raw.json
SELECT json_object(
         'total_conflicts', (SELECT count(*) FROM conf),
         'conflicts', COALESCE((SELECT json_group_array(json_object(
             'user_id', user_id,
             'field', field,
             'values', json_object('source_a', va, 'source_b', vb, 'source_c', vc),
             'selected', selected))
           FROM (SELECT * FROM conf ORDER BY user_id, field)), '[]'::JSON));
.output stdout
SQL

duckdb < "$tmp/run.sql" > /dev/null

# Re-format the conflict report through afdata so it is valid, pretty JSON.
afdata read "$tmp/conflicts_raw.json" "" --raw --to json > "$OUT_CONFLICTS"

echo "merged rows: $(duckdb -noheader -list -c "SELECT count(*) FROM read_parquet('$OUT_PARQUET')")"
total=$(afdata read "$OUT_CONFLICTS" /total_conflicts --raw) || exit 1
echo "conflicts:   $total"
