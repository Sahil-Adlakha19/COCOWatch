/*=============================================================================
  COCOWATCH — PIPELINE_AUDIT_LOGS
  Centralized audit table and health-dashboard view.
  Single source of truth for all pipeline execution data.
=============================================================================*/

-- ============================================================================
-- 1. PIPELINE_AUDIT_LOGS TABLE
-- ============================================================================
CREATE OR REPLACE TABLE COCOWATCH_DB.PIPELINE_SCHEMA.PIPELINE_AUDIT_LOGS
    CLUSTER BY (STATUS, DATE(START_TIME))
(
    LOG_ID                 NUMBER(38,0) NOT NULL AUTOINCREMENT START 1 INCREMENT 1 NOORDER,
    PROC_NAME              VARCHAR(255) NOT NULL  COMMENT 'Name of the stored procedure being logged',
    DATABASE_NAME          VARCHAR(255) NOT NULL  COMMENT 'Source database context',
    SCHEMA_NAME            VARCHAR(255) NOT NULL  COMMENT 'Source schema context',
    TASK_NAME              VARCHAR(255)           COMMENT 'Associated Snowflake task name',
    STATUS                 VARCHAR(50)  NOT NULL  COMMENT 'Execution status: STARTED, SUCCESS, or FAILED',
    MESSAGE                VARCHAR(4000)          COMMENT 'Human-readable status or error message',
    FAILED_SQL             VARCHAR(4000)          COMMENT 'Exact SQL or error that caused failure',
    QUERY_ID               VARCHAR(255)           COMMENT 'Snowflake Query ID from LAST_QUERY_ID()',
    START_TIME             TIMESTAMP_NTZ(9) NOT NULL DEFAULT CURRENT_TIMESTAMP()
                                                  COMMENT 'Execution start timestamp',
    END_TIME               TIMESTAMP_NTZ(9)       COMMENT 'Execution end timestamp (null until complete)',
    TOTAL_DURATION_SECONDS FLOAT                  COMMENT 'DATEDIFF(second, START_TIME, END_TIME)',
    CREATED_AT             TIMESTAMP_NTZ(9) DEFAULT CURRENT_TIMESTAMP()
                                                  COMMENT 'Row creation timestamp',
    REPORT_TYPE            VARCHAR(10)            COMMENT 'Optional report category tag',
    PRIMARY KEY (LOG_ID)
)
COMMENT = 'CocoWatch centralized audit table — single source of truth for all pipeline execution data';


-- ============================================================================
-- 2. VW_PIPELINE_HEALTH_DASHBOARD VIEW
-- ============================================================================
CREATE OR REPLACE VIEW COCOWATCH_DB.PIPELINE_SCHEMA.VW_PIPELINE_HEALTH_DASHBOARD
(
    SOURCE,
    RUN_DATE,
    PROC_NAME,
    TOTAL_RUNS,
    SUCCESSES,
    FAILURES,
    AVG_DURATION_SEC,
    MAX_DURATION_SEC,
    SUCCESS_RATE_PCT,
    LAST_RUN_TIME,
    LAST_STATUS,
    LAST_DURATION_SEC,
    RUNS_THIS_WEEK,
    FAILURES_THIS_WEEK,
    WEEK_SUCCESS_RATE_PCT,
    OVERALL_AVG_DURATION
)
COMMENT = 'CocoWatch unified health dashboard combining daily pipeline summary and executive system status'
AS
SELECT 'DAILY_SUMMARY' AS SOURCE,
       DATE(START_TIME) AS RUN_DATE,
       PROC_NAME,
       COUNT(*)                                                           AS TOTAL_RUNS,
       SUM(CASE WHEN STATUS = 'SUCCESS' THEN 1 ELSE 0 END)              AS SUCCESSES,
       SUM(CASE WHEN STATUS = 'FAILED'  THEN 1 ELSE 0 END)              AS FAILURES,
       ROUND(AVG(TOTAL_DURATION_SECONDS), 2)                             AS AVG_DURATION_SEC,
       ROUND(MAX(TOTAL_DURATION_SECONDS), 2)                             AS MAX_DURATION_SEC,
       ROUND(SUM(CASE WHEN STATUS = 'SUCCESS' THEN 1 ELSE 0 END)
             / NULLIF(COUNT(*), 0) * 100, 1)                             AS SUCCESS_RATE_PCT,
       NULL AS LAST_RUN_TIME,
       NULL AS LAST_STATUS,
       NULL AS LAST_DURATION_SEC,
       NULL AS RUNS_THIS_WEEK,
       NULL AS FAILURES_THIS_WEEK,
       NULL AS WEEK_SUCCESS_RATE_PCT,
       NULL AS OVERALL_AVG_DURATION
FROM COCOWATCH_DB.PIPELINE_SCHEMA.PIPELINE_AUDIT_LOGS
WHERE START_TIME >= DATEADD(DAY, -7, CURRENT_DATE())
  AND STATUS != 'STARTED'
GROUP BY DATE(START_TIME), PROC_NAME

UNION ALL

SELECT 'EXEC_STATUS' AS SOURCE,
       NULL,
       p.PROC_NAME,
       NULL, NULL, NULL, NULL, NULL, NULL,
       p.LAST_RUN_TIME,
       p.LAST_STATUS,
       p.LAST_DURATION_SEC,
       p.RUNS_THIS_WEEK,
       p.FAILURES_THIS_WEEK,
       p.WEEK_SUCCESS_RATE_PCT,
       p.OVERALL_AVG_DURATION
FROM (
    SELECT PROC_NAME,
           MAX(START_TIME)                        AS LAST_RUN_TIME,
           MAX_BY(STATUS, START_TIME)             AS LAST_STATUS,
           MAX_BY(TOTAL_DURATION_SECONDS, START_TIME) AS LAST_DURATION_SEC,
           COUNT(CASE WHEN START_TIME >= DATE_TRUNC('WEEK', CURRENT_DATE()) THEN 1 END)
                                                  AS RUNS_THIS_WEEK,
           COUNT(CASE WHEN STATUS = 'FAILED'
                       AND START_TIME >= DATE_TRUNC('WEEK', CURRENT_DATE()) THEN 1 END)
                                                  AS FAILURES_THIS_WEEK,
           ROUND(
               COUNT(CASE WHEN STATUS = 'SUCCESS'
                           AND START_TIME >= DATE_TRUNC('WEEK', CURRENT_DATE()) THEN 1 END)
               / NULLIF(
                   COUNT(CASE WHEN START_TIME >= DATE_TRUNC('WEEK', CURRENT_DATE()) THEN 1 END), 0
               ) * 100, 1
           )                                      AS WEEK_SUCCESS_RATE_PCT,
           ROUND(AVG(TOTAL_DURATION_SECONDS), 2)  AS OVERALL_AVG_DURATION
    FROM COCOWATCH_DB.PIPELINE_SCHEMA.PIPELINE_AUDIT_LOGS
    WHERE STATUS != 'STARTED'
    GROUP BY PROC_NAME
) p;
