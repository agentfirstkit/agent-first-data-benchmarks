#!/bin/bash
# Merge users from source_a (json), source_b (csv), source_c (parquet).
# Priority: source_a > source_b > source_c. Key: user_id.
set -euo pipefail
cd /app

duckdb <<'SQL'
.bail on
-- Normalize each source to the unified schema
CREATE OR REPLACE TABLE src_a AS
SELECT CAST(id AS INTEGER) AS user_id,
       CAST(full_name AS VARCHAR) AS name,
       CAST(email AS VARCHAR) AS email,
       strftime(TRY_CAST(registration_date AS DATE), '%Y-%m-%d') AS created_date,
       CAST(status AS VARCHAR) AS status
FROM read_json_auto('/data/source_a/users.json');

CREATE OR REPLACE TABLE src_b AS
SELECT CAST(user_id AS INTEGER) AS user_id,
       CAST(name AS VARCHAR) AS name,
       CAST(email_address AS VARCHAR) AS email,
       strftime(TRY_CAST(created_at AS DATE), '%Y-%m-%d') AS created_date,
       CASE WHEN CAST(is_active AS BOOLEAN) THEN 'active' ELSE 'inactive' END AS status
FROM read_csv('/data/source_b/users.csv', header = true, auto_detect = true);

CREATE OR REPLACE TABLE src_c AS
SELECT CAST(userId AS INTEGER) AS user_id,
       CAST(userName AS VARCHAR) AS name,
       CAST(email AS VARCHAR) AS email,
       strftime(TRY_CAST(joined AS DATE), '%Y-%m-%d') AS created_date,
       CASE WHEN CAST(active AS BOOLEAN) THEN 'active' ELSE 'inactive' END AS status
FROM read_parquet('/data/source_c/users.parquet');

-- Long form: one row per (user, field, source)
CREATE OR REPLACE TABLE long_vals AS
SELECT * FROM (
  UNPIVOT (
    SELECT 'source_a' AS src, * FROM src_a
    UNION ALL SELECT 'source_b', * FROM src_b
    UNION ALL SELECT 'source_c', * FROM src_c
  ) ON name, email, created_date, status INTO NAME field VALUE val
);

-- Per (user, field) values per source
CREATE OR REPLACE TABLE pv AS
SELECT user_id, field,
       MAX(CASE WHEN src = 'source_a' THEN val END) AS a,
       MAX(CASE WHEN src = 'source_b' THEN val END) AS b,
       MAX(CASE WHEN src = 'source_c' THEN val END) AS c
FROM long_vals
GROUP BY user_id, field;

-- Conflicts: two or more non-null sources disagree; selected = highest priority non-null
CREATE OR REPLACE TABLE conflicts_t AS
SELECT user_id, field, a, b, c, COALESCE(a, b, c) AS selected
FROM pv
WHERE (a IS NOT NULL AND b IS NOT NULL AND a <> b)
   OR (a IS NOT NULL AND c IS NOT NULL AND a <> c)
   OR (b IS NOT NULL AND c IS NOT NULL AND b <> c);

-- Merged output
CREATE OR REPLACE TABLE merged AS
SELECT user_id,
       MAX(CASE WHEN field = 'name' THEN COALESCE(a, b, c) END) AS name,
       MAX(CASE WHEN field = 'email' THEN COALESCE(a, b, c) END) AS email,
       MAX(CASE WHEN field = 'created_date' THEN COALESCE(a, b, c) END) AS created_date,
       MAX(CASE WHEN field = 'status' THEN COALESCE(a, b, c) END) AS status
FROM pv
GROUP BY user_id
ORDER BY user_id;

COPY merged TO '/app/merged_users.parquet' (FORMAT PARQUET);

-- Conflict report
.mode list
.headers off
.output /app/conflicts.json
SELECT json_object(
  'total_conflicts', (SELECT COUNT(*) FROM conflicts_t),
  'conflicts', (SELECT COALESCE(json_group_array(j), '[]'::JSON) FROM (
     SELECT json_object(
         'user_id', user_id,
         'field', field,
         'values', json_object('source_a', a, 'source_b', b, 'source_c', c),
         'selected', selected) AS j
     FROM conflicts_t ORDER BY user_id, field))
);
.output stdout
SQL
