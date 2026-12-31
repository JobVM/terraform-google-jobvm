-- JobVM insights: the script of the
-- scheduled query <name>-insights-tables. It runs once a day and writes
-- the days of the tables job_facts_table and step_facts_table (one
-- partition for each UTC day). The views job_facts and step_facts read
-- the tables, and the lines of the days after the last written day.
--
-- Each run writes these days again:
--   - from the day after the last written day (all of the retention when
--     the table is empty: the first run is the backfill),
--   - and the last ${refresh_days} days: lines and billing export rows that came late
--     (insights_refresh_days),
--   - on Monday (UTC) the last ${long_days} days when that is more: the later
--     billing export corrections (insights_refresh_long_days; 0: off).
-- A run reads the log lines of these days plus 2 days before the first
-- day (the queued webhook and the launch events of a job), not all of the
-- retention.
-- Each INSERT names its columns (from the schema files), so this query
-- still works when a later release adds a column to a table first.
DECLARE refresh INT64 DEFAULT IF(EXTRACT(DAYOFWEEK FROM CURRENT_DATE()) = 2 AND ${long_days} > ${refresh_days}, ${long_days}, ${refresh_days});
DECLARE last_day DATE DEFAULT (SELECT MAX(day) FROM `${dataset}.job_facts_table`);
DECLARE day_to DATE DEFAULT DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY);
DECLARE day_from DATE DEFAULT LEAST(
  IFNULL(DATE_ADD(last_day, INTERVAL 1 DAY), DATE_SUB(CURRENT_DATE(), INTERVAL ${days} DAY)),
  DATE_SUB(CURRENT_DATE(), INTERVAL refresh DAY));

IF day_from <= day_to THEN
  BEGIN TRANSACTION;

  DELETE FROM `${dataset}.job_facts_table` WHERE day BETWEEN day_from AND day_to;
  INSERT INTO `${dataset}.job_facts_table` (${job_facts_columns})
${job_facts_query};

  DELETE FROM `${dataset}.step_facts_table` WHERE day BETWEEN day_from AND day_to;
  INSERT INTO `${dataset}.step_facts_table` (${step_facts_columns})
${step_facts_query};

  COMMIT TRANSACTION;
END IF;
