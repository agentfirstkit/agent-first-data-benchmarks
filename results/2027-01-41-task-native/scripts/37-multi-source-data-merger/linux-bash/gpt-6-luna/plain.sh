#!/bin/bash
set -euo pipefail

cd /app

duckdb <<'SQL'
SET lambda_syntax = 'ENABLE_SINGLE_ARROW';
CREATE OR REPLACE TEMP TABLE normalized AS
WITH source_rows AS (
    SELECT 'source_a' AS source, 1 AS priority,
           json_extract_string(to_json(t), '$.user_id') AS id1,
           json_extract_string(to_json(t), '$.id') AS id2,
           json_extract_string(to_json(t), '$.userId') AS id3,
           json_extract_string(to_json(t), '$.email') AS email1,
           json_extract_string(to_json(t), '$.email_address') AS email2,
           json_extract_string(to_json(t), '$.full_name') AS name1,
           json_extract_string(to_json(t), '$.name') AS name2,
           json_extract_string(to_json(t), '$.userName') AS name3,
           json_extract_string(to_json(t), '$.registration_date') AS date1,
           json_extract_string(to_json(t), '$.created_at') AS date2,
           json_extract_string(to_json(t), '$.joined') AS date3,
           json_extract_string(to_json(t), '$.status') AS status1,
           json_extract_string(to_json(t), '$.is_active') AS status2,
           json_extract_string(to_json(t), '$.active') AS status3
    FROM read_json_auto('/data/source_a/users.json') AS t
    UNION ALL
    SELECT 'source_b', 2,
           json_extract_string(to_json(t), '$.user_id'),
           json_extract_string(to_json(t), '$.id'),
           json_extract_string(to_json(t), '$.userId'),
           json_extract_string(to_json(t), '$.email'),
           json_extract_string(to_json(t), '$.email_address'),
           json_extract_string(to_json(t), '$.full_name'),
           json_extract_string(to_json(t), '$.name'),
           json_extract_string(to_json(t), '$.userName'),
           json_extract_string(to_json(t), '$.registration_date'),
           json_extract_string(to_json(t), '$.created_at'),
           json_extract_string(to_json(t), '$.joined'),
           json_extract_string(to_json(t), '$.status'),
           json_extract_string(to_json(t), '$.is_active'),
           json_extract_string(to_json(t), '$.active')
    FROM read_csv_auto('/data/source_b/users.csv', header = true) AS t
    UNION ALL
    SELECT 'source_c', 3,
           json_extract_string(to_json(t), '$.user_id'),
           json_extract_string(to_json(t), '$.id'),
           json_extract_string(to_json(t), '$.userId'),
           json_extract_string(to_json(t), '$.email'),
           json_extract_string(to_json(t), '$.email_address'),
           json_extract_string(to_json(t), '$.full_name'),
           json_extract_string(to_json(t), '$.name'),
           json_extract_string(to_json(t), '$.userName'),
           json_extract_string(to_json(t), '$.registration_date'),
           json_extract_string(to_json(t), '$.created_at'),
           json_extract_string(to_json(t), '$.joined'),
           json_extract_string(to_json(t), '$.status'),
           json_extract_string(to_json(t), '$.is_active'),
           json_extract_string(to_json(t), '$.active')
    FROM read_parquet('/data/source_c/users.parquet') AS t
), mapped AS (
    SELECT source, priority,
           try_cast(coalesce(nullif(id1, ''), nullif(id2, ''), nullif(id3, '')) AS INTEGER) AS user_id,
           coalesce(nullif(email1, ''), nullif(email2, '')) AS email,
           coalesce(nullif(name1, ''), nullif(name2, ''), nullif(name3, '')) AS name,
           coalesce(nullif(date1, ''), nullif(date2, ''), nullif(date3, '')) AS raw_date,
           coalesce(nullif(status1, ''), nullif(status2, ''), nullif(status3, '')) AS raw_status
    FROM source_rows
)
SELECT source, priority, user_id, name, email,
       CASE WHEN try_cast(raw_date AS DATE) IS NOT NULL
            THEN strftime(try_cast(raw_date AS DATE), '%Y-%m-%d')
            ELSE NULL END AS created_date,
       CASE lower(raw_status)
            WHEN 'true' THEN 'active'
            WHEN 'false' THEN 'inactive'
            ELSE raw_status
       END AS status
FROM mapped
WHERE user_id IS NOT NULL;

COPY (
    SELECT user_id::INTEGER AS user_id,
           first(name ORDER BY priority) FILTER (WHERE name IS NOT NULL) AS name,
           first(email ORDER BY priority) FILTER (WHERE email IS NOT NULL) AS email,
           first(created_date ORDER BY priority) FILTER (WHERE created_date IS NOT NULL) AS created_date,
           first(status ORDER BY priority) FILTER (WHERE status IS NOT NULL) AS status
    FROM normalized
    GROUP BY user_id
    ORDER BY user_id
) TO '/app/merged_users.parquet' (FORMAT PARQUET);

CREATE OR REPLACE TEMP TABLE field_values AS
SELECT user_id, source, 'name' AS field, name AS value FROM normalized WHERE name IS NOT NULL
UNION ALL
SELECT user_id, source, 'email', email FROM normalized WHERE email IS NOT NULL
UNION ALL
SELECT user_id, source, 'created_date', created_date FROM normalized WHERE created_date IS NOT NULL
UNION ALL
SELECT user_id, source, 'status', status FROM normalized WHERE status IS NOT NULL;

COPY (
    WITH by_source AS (
        SELECT user_id, field,
               max(value) FILTER (WHERE source = 'source_a') AS source_a,
               max(value) FILTER (WHERE source = 'source_b') AS source_b,
               max(value) FILTER (WHERE source = 'source_c') AS source_c
        FROM field_values
        GROUP BY user_id, field
    ), conflicts AS (
        SELECT user_id, field, source_a, source_b, source_c,
               coalesce(source_a, source_b, source_c) AS selected
        FROM by_source
        WHERE (source_a IS NOT NULL AND source_b IS NOT NULL AND source_a <> source_b)
           OR (source_a IS NOT NULL AND source_c IS NOT NULL AND source_a <> source_c)
           OR (source_b IS NOT NULL AND source_c IS NOT NULL AND source_b <> source_c)
    ), report_rows AS (
        SELECT user_id, field,
               to_json(map_from_entries(list_filter(
                   [struct_pack(key := 'source_a', value := source_a),
                    struct_pack(key := 'source_b', value := source_b),
                    struct_pack(key := 'source_c', value := source_c)],
                   x -> x.value IS NOT NULL
               ))) AS values,
               selected
        FROM conflicts
    )
    SELECT count(*) AS total_conflicts,
           coalesce(json_group_array(json_object(
               'user_id', user_id,
               'field', field,
               'values', values,
               'selected', selected
           )), '[]'::JSON) AS conflicts
    FROM report_rows
) TO '/app/conflicts.json' (FORMAT JSON, ARRAY false);
SQL
