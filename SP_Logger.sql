/*=============================================================================
  COCOWATCH — SP_LOGGER_REFRESH
  Centralized pipeline logging procedure.
  Handles STARTED / SUCCESS / FAILED statuses, captures failed SQL,
  and sends styled HTML email alerts on failure via SYSTEM$SEND_EMAIL.
=============================================================================*/

CREATE OR REPLACE PROCEDURE COCOWATCH_DB.PIPELINE_SCHEMA.SP_LOGGER_REFRESH(
    "P_PROC"        VARCHAR,
    "P_DATABASE"    VARCHAR,
    "P_SCHEMA"      VARCHAR,
    "P_TASK"        VARCHAR,
    "P_STATUS"      VARCHAR,
    "P_MSG"         VARCHAR,
    "P_LOG_ID"      NUMBER(38,0),
    "P_REPORT_TYPE" VARCHAR DEFAULT NULL
)
RETURNS NUMBER(38,0)
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    V_FAILED_SQL STRING;
    V_QID        STRING;
    V_SUBJECT    STRING;
    V_BODY       STRING;
    V_NEW_ID     INT;
BEGIN
    BEGIN 
        V_QID := NVL(LAST_QUERY_ID(), 'N/A');
    EXCEPTION WHEN OTHER THEN 
        V_QID := 'CONTEXT_RESTRICTED';
    END;

    IF (:P_STATUS = 'STARTED') THEN
        LET V_START_TS TIMESTAMP_NTZ := CURRENT_TIMESTAMP();
        LET V_SESSION_ID STRING := CURRENT_SESSION();
        LET V_UNIQUE_KEY STRING := :V_SESSION_ID || '_' || TO_VARCHAR(:V_START_TS, 'YYYY-MM-DD HH24:MI:SS.FF9');
        
        INSERT INTO COCOWATCH_DB.PIPELINE_SCHEMA.PIPELINE_AUDIT_LOGS 
        (PROC_NAME, DATABASE_NAME, SCHEMA_NAME, TASK_NAME, STATUS, MESSAGE, QUERY_ID, START_TIME, REPORT_TYPE)
        VALUES (:P_PROC, :P_DATABASE, :P_SCHEMA, :P_TASK, :P_STATUS, :P_MSG, :V_UNIQUE_KEY, :V_START_TS, :P_REPORT_TYPE);
        
        SELECT LOG_ID INTO :V_NEW_ID 
        FROM COCOWATCH_DB.PIPELINE_SCHEMA.PIPELINE_AUDIT_LOGS
        WHERE QUERY_ID = :V_UNIQUE_KEY;
        
        RETURN :V_NEW_ID;

    ELSE
        IF (:P_STATUS = 'FAILED') THEN
            BEGIN
                SELECT QUERY_TEXT INTO :V_FAILED_SQL
                FROM TABLE(COCOWATCH_DB.INFORMATION_SCHEMA.QUERY_HISTORY_BY_SESSION())
                WHERE EXECUTION_STATUS = 'FAILED_WITH_ERROR' 
                ORDER BY START_TIME DESC LIMIT 1;
            EXCEPTION WHEN OTHER THEN 
                V_FAILED_SQL := 'SQL Capture Restricted in OWNER context';
            END;

            V_SUBJECT := '⚠️ PIPELINE ALERT: Failure in ' || :P_PROC;
            V_BODY := '<!DOCTYPE html>
<html>
<head>
    <style>
        body { font-family: Arial, sans-serif; background-color: #f4f4f4; padding: 20px; }
        .container { background-color: #ffffff; border-radius: 8px; padding: 25px; max-width: 600px; margin: 0 auto; box-shadow: 0 2px 10px rgba(0,0,0,0.1); }
        .header { background: linear-gradient(135deg, #dc3545, #c82333); color: white; padding: 20px; border-radius: 8px 8px 0 0; margin: -25px -25px 20px -25px; text-align: center; }
        .header h2 { margin: 0; font-size: 22px; }
        .alert-icon { font-size: 40px; margin-bottom: 10px; }
        .detail-row { padding: 12px 0; border-bottom: 1px solid #eee; }
        .detail-row:last-child { border-bottom: none; }
        .label { font-weight: bold; color: #29B5E8; display: inline-block; width: 120px; }
        .value { color: #333; }
        .error-box { background-color: #fff3cd; border-left: 4px solid #ffc107; padding: 15px; margin: 15px 0; border-radius: 4px; }
        .sql-box { background-color: #f8f9fa; border: 1px solid #dee2e6; padding: 15px; margin: 15px 0; border-radius: 4px; font-family: monospace; font-size: 12px; overflow-x: auto; white-space: pre-wrap; word-wrap: break-word; }
        .footer { text-align: center; margin-top: 20px; padding-top: 15px; border-top: 1px solid #eee; color: #666; font-size: 12px; }
        .snowflake-logo { color: #29B5E8; font-weight: bold; }
    </style>
</head>
<body>
    <div class="container">
        <div class="header">
            <div class="alert-icon">⚠️</div>
            <h2>Pipeline Failure Alert</h2>
        </div>
        <p>Hello Team,</p>
        <p>A failure has been detected in the Snowflake data pipeline. Please review the details below:</p>
        <div class="detail-row"><span class="label">DATABASE:</span> <span class="value">' || :P_DATABASE || '</span></div>
        <div class="detail-row"><span class="label">SCHEMA:</span> <span class="value">' || :P_SCHEMA || '</span></div>
        <div class="detail-row"><span class="label">TASK:</span> <span class="value">' || :P_TASK || '</span></div>
        <div class="detail-row"><span class="label">PROCEDURE:</span> <span class="value">' || :P_PROC || '</span></div>
        <div class="detail-row"><span class="label">QUERY ID:</span> <span class="value">' || :V_QID || '</span></div>
        <div class="error-box">
            <strong>⛔ Error Message:</strong><br/>' || :P_MSG || '
        </div>
        <div class="sql-box">
            <strong>Failed SQL:</strong><br/>' || NVL(:V_FAILED_SQL, 'Not Captured') || '
        </div>
        <div class="footer">
            <p>Please check <strong>COCOWATCH_DB.PIPELINE_SCHEMA.PIPELINE_AUDIT_LOGS</strong> for more details.</p>
            <p class="snowflake-logo">❄️ COCOWATCH PIPELINE MONITORING</p>
        </div>
    </div>
</body>
</html>';

            CALL SYSTEM$SEND_EMAIL(
                'GM_EMAIL_ALERTS', 
                'sahil.j.adlakha@kipi.ai,nawaz20khan30@gmail.com', 
                :V_SUBJECT, 
                :V_BODY,
                'text/html'
            );
        END IF;

        UPDATE COCOWATCH_DB.PIPELINE_SCHEMA.PIPELINE_AUDIT_LOGS
        SET STATUS = :P_STATUS,
            MESSAGE = :P_MSG,
            FAILED_SQL = :V_FAILED_SQL,
            QUERY_ID = :V_QID,
            END_TIME = CURRENT_TIMESTAMP(),
            TOTAL_DURATION_SECONDS = DATEDIFF('SECOND', START_TIME, CURRENT_TIMESTAMP())
        WHERE LOG_ID = :P_LOG_ID;
        
        RETURN :P_LOG_ID;
    END IF;
END;
$$;
