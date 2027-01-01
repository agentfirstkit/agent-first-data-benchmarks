#!/bin/bash
set -euo pipefail

tmpdir="$(mktemp -d /tmp/merge_users.XXXXXX)"
tmpdb="$tmpdir/merge_users.duckdb"
cleanup() {
  rm -rf "$tmpdir"
}
trap cleanup EXIT

duckdb "$tmpdb" <<'SQL'
CREATE TABLE source_a AS
SELECT
  CAST(id AS BIGINT) AS user_id,
  CAST(full_name AS VARCHAR) AS name,
  CAST(email AS VARCHAR) AS email,
  strftime(CAST(registration_date AS DATE), '%Y-%m-%d') AS created_date,
  CAST(status AS VARCHAR) AS status
FROM read_json_auto('/data/source_a/users.json');

CREATE TABLE source_b AS
SELECT
  CAST(user_id AS BIGINT) AS user_id,
  CAST(name AS VARCHAR) AS name,
  CAST(email_address AS VARCHAR) AS email,
  strftime(CAST(created_at AS DATE), '%Y-%m-%d') AS created_date,
  CASE WHEN lower(CAST(is_active AS VARCHAR)) IN ('true', '1', 'active', 'yes')
       THEN 'active' ELSE 'inactive' END AS status
FROM read_csv_auto('/data/source_b/users.csv', header = true);

CREATE TABLE source_c AS
SELECT
  CAST(userId AS BIGINT) AS user_id,
  CAST(userName AS VARCHAR) AS name,
  CAST(email AS VARCHAR) AS email,
  strftime(CAST(joined AS DATE), '%Y-%m-%d') AS created_date,
  CASE WHEN lower(CAST(active AS VARCHAR)) IN ('true', '1', 'active', 'yes')
       THEN 'active' ELSE 'inactive' END AS status
FROM read_parquet('/data/source_c/users.parquet');

CREATE TABLE all_ids AS
SELECT user_id FROM source_a
UNION
SELECT user_id FROM source_b
UNION
SELECT user_id FROM source_c;

CREATE TABLE base_values AS
SELECT
  u.user_id,
  a.name AS a_name, b.name AS b_name, c.name AS c_name,
  a.email AS a_email, b.email AS b_email, c.email AS c_email,
  a.created_date AS a_created_date,
  b.created_date AS b_created_date,
  c.created_date AS c_created_date,
  a.status AS a_status, b.status AS b_status, c.status AS c_status
FROM all_ids u
LEFT JOIN source_a a USING (user_id)
LEFT JOIN source_b b USING (user_id)
LEFT JOIN source_c c USING (user_id);

CREATE TABLE merged_users AS
SELECT
  user_id,
  COALESCE(a_name, b_name, c_name) AS name,
  COALESCE(a_email, b_email, c_email) AS email,
  COALESCE(a_created_date, b_created_date, c_created_date) AS created_date,
  COALESCE(a_status, b_status, c_status) AS status
FROM base_values
ORDER BY user_id;

COPY merged_users TO '/app/merged_users.parquet' (FORMAT PARQUET);

CREATE TABLE conflicting_fields AS
WITH field_values AS (
  SELECT user_id, 'name' AS field,
         a_name AS source_a, b_name AS source_b, c_name AS source_c
  FROM base_values
  UNION ALL
  SELECT user_id, 'email',
         a_email, b_email, c_email
  FROM base_values
  UNION ALL
  SELECT user_id, 'created_date',
         a_created_date, b_created_date, c_created_date
  FROM base_values
  UNION ALL
  SELECT user_id, 'status',
         a_status, b_status, c_status
  FROM base_values
)
SELECT
  user_id,
  field,
  source_a,
  source_b,
  source_c,
  COALESCE(source_a, source_b, source_c) AS selected
FROM field_values
WHERE
  (source_a IS NOT NULL AND source_b IS NOT NULL AND source_a <> source_b)
  OR (source_a IS NOT NULL AND source_c IS NOT NULL AND source_a <> source_c)
  OR (source_b IS NOT NULL AND source_c IS NOT NULL AND source_b <> source_c)
ORDER BY user_id, field;
SQL

duckdb -noheader -list "$tmpdb" -c "
SELECT json_object(
  'total_conflicts', (SELECT COUNT(*) FROM conflicting_fields),
  'conflicts', COALESCE(
    (SELECT json_group_array(json_object(
       'user_id', user_id,
       'field', field,
       'values', json_object(
         'source_a', source_a,
         'source_b', source_b,
         'source_c', source_c
       ),
       'selected', selected
    )) FROM (SELECT * FROM conflicting_fields ORDER BY user_id, field)),
    '[]'::JSON
  )
);
" > /app/conflicts.json
