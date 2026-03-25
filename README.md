# CocoWatch — Pipeline Monitoring Framework for Snowflake

> **Catch It · Log It · Fix It**

CocoWatch is a fully self-contained pipeline monitoring and audit framework built entirely on Snowflake. It provides centralized logging, failure alerting via email, and a real-time Streamlit dashboard—all running natively inside your Snowflake account.

---

## Architecture Overview

```
┌──────────────────────────────────────────────────────────────┐
│                    COCOWATCH_DB                              │
│  ┌────────────────────────────────────────────────────────┐  │
│  │                PIPELINE_SCHEMA                         │  │
│  │                                                        │  │
│  │  ┌─────────────────┐     ┌──────────────────────────┐  │  │
│  │  │  SP_LOGGER_      │────▶│  PIPELINE_AUDIT_LOGS     │  │  │
│  │  │  REFRESH         │     │  (centralized audit tbl) │  │  │
│  │  └─────────────────┘     └──────────┬───────────────┘  │  │
│  │          │                          │                  │  │
│  │          │ (email on failure)       ▼                  │  │
│  │          ▼               ┌──────────────────────────┐  │  │
│  │  SYSTEM$SEND_EMAIL       │ VW_PIPELINE_HEALTH_      │  │  │
│  │                          │ DASHBOARD (view)         │  │  │
│  │                          └──────────┬───────────────┘  │  │
│  │                                     │                  │  │
│  │                                     ▼                  │  │
│  │                          ┌──────────────────────────┐  │  │
│  │                          │  Streamlit App           │  │  │
│  │                          │  (Control Center)        │  │  │
│  │                          └──────────────────────────┘  │  │
│  │                                                        │  │
│  │  Data Pipeline Procedures:                             │  │
│  │  SP_LOAD_BUDGET_DATA       SP_LOAD_FORECAST_DATA       │  │
│  │  SP_LOAD_INCOME_STATEMENT  SP_LOAD_CASHFLOW_DATA       │  │
│  │  SP_LOAD_ACTUALS_DATA      SP_LOAD_HEADCOUNT_DATA      │  │
│  │  SP_LOAD_DEPARTMENT_BUDGETS SP_LOAD_VARIANCE_REPORT    │  │
│  └────────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────────┘
```

---

## Repository Structure

```
cocowatch/
├── SP_Logger.sql              # SP_LOGGER_REFRESH stored procedure
├── Pipeline_Audit_Logs.sql    # PIPELINE_AUDIT_LOGS table + VW_PIPELINE_HEALTH_DASHBOARD view
├── streamlit_app.py           # Streamlit in Snowflake dashboard
└── README.md                  # This file
```

---

## Components

### 1. `SP_Logger.sql` — Centralized Logger

**Procedure:** `SP_LOGGER_REFRESH`

A reusable logging procedure called by every data pipeline. It manages the full lifecycle of audit entries.

| Parameter       | Type    | Description                               |
|-----------------|---------|-------------------------------------------|
| `P_PROC`        | VARCHAR | Name of the calling stored procedure      |
| `P_DATABASE`    | VARCHAR | Database context                          |
| `P_SCHEMA`      | VARCHAR | Schema context                            |
| `P_TASK`        | VARCHAR | Associated Snowflake task name            |
| `P_STATUS`      | VARCHAR | `STARTED`, `SUCCESS`, or `FAILED`         |
| `P_MSG`         | VARCHAR | Status/error message                      |
| `P_LOG_ID`      | NUMBER  | Log ID to update (0 for STARTED)          |
| `P_REPORT_TYPE` | VARCHAR | Optional category tag (default `NULL`)    |

**Behavior:**
- **STARTED** → Inserts a new audit row, returns the generated `LOG_ID`
- **SUCCESS** → Updates the row with end time and duration
- **FAILED** → Captures the failed SQL from `QUERY_HISTORY_BY_SESSION()`, sends a styled HTML email alert via `SYSTEM$SEND_EMAIL`, then updates the audit row

### 2. `Pipeline_Audit_Logs.sql` — Audit Table & Health View

**Table:** `PIPELINE_AUDIT_LOGS`
- Auto-incrementing `LOG_ID` primary key
- Clustered by `(STATUS, DATE(START_TIME))` for fast dashboard queries
- Tracks procedure name, status, timing, failed SQL, and query IDs
- Change tracking enabled

**View:** `VW_PIPELINE_HEALTH_DASHBOARD`

A `UNION ALL` view providing two perspectives:

| SOURCE         | Purpose                                                |
|----------------|--------------------------------------------------------|
| `DAILY_SUMMARY`| Last 7 days: run counts, success/failure rates, duration stats grouped by date + procedure |
| `EXEC_STATUS`  | Per-procedure executive summary: last run time, status, weekly stats, overall averages     |

### 3. `streamlit_app.py` — CocoWatch Control Center

A Streamlit in Snowflake dashboard providing real-time visibility into pipeline health.

**Features:**
- **KPI Metrics** — Total runs, success rate, failed runs, avg duration, active pipelines
- **Pipeline Status Overview** — Per-procedure status from the health view
- **Failure Log** — Last 48 hours of failures with error messages and failed SQL
- **Duration Trend** — 14-day bar chart of average execution duration
- **Run Volume** — 14-day line chart of daily run counts by status
- **Recent Activity** — Last 20 pipeline executions
- **Sidebar Filters** — Date range, pipeline selection, status filter, refresh button

---

## Prerequisites

| Requirement                | Details                                              |
|---------------------------|------------------------------------------------------|
| Snowflake Account         | With `ACCOUNTADMIN` or equivalent role               |
| Warehouse                 | `COCOWATCH_WH` (X-Small is sufficient)               |
| Email Integration         | `GM_EMAIL_ALERTS` notification integration for alerts |
| Streamlit in Snowflake    | Enabled on your account                              |

---

## Installation

### Step 1 — Create the Database and Schema

```sql
CREATE DATABASE IF NOT EXISTS COCOWATCH_DB;
CREATE SCHEMA IF NOT EXISTS COCOWATCH_DB.PIPELINE_SCHEMA;
```

### Step 2 — Create the Audit Table and View

Run `Pipeline_Audit_Logs.sql` in its entirety. This creates:
- `PIPELINE_AUDIT_LOGS` table
- `VW_PIPELINE_HEALTH_DASHBOARD` view

### Step 3 — Create the Logger Procedure

Run `SP_Logger.sql` to create `SP_LOGGER_REFRESH`.

### Step 4 — Deploy the Streamlit App

Upload `streamlit_app.py` to a Snowflake stage and create a Streamlit app:

```sql
CREATE STAGE IF NOT EXISTS COCOWATCH_DB.PIPELINE_SCHEMA.STREAMLIT_STAGE;

PUT file:///path/to/streamlit_app.py @COCOWATCH_DB.PIPELINE_SCHEMA.STREAMLIT_STAGE
    AUTO_COMPRESS = FALSE OVERWRITE = TRUE;

CREATE OR REPLACE STREAMLIT COCOWATCH_DB.PIPELINE_SCHEMA.COCOWATCH_DASHBOARD
    ROOT_LOCATION = '@COCOWATCH_DB.PIPELINE_SCHEMA.STREAMLIT_STAGE'
    MAIN_FILE = 'streamlit_app.py'
    QUERY_WAREHOUSE = 'COCOWATCH_WH';
```

---

## Usage

### Calling SP_LOGGER_REFRESH from a Pipeline

```sql
-- 1. Log start
CALL COCOWATCH_DB.PIPELINE_SCHEMA.SP_LOGGER_REFRESH(
    'SP_LOAD_BUDGET_DATA', CURRENT_DATABASE(), CURRENT_SCHEMA(),
    'TASK_LOAD_BUDGET', 'STARTED', 'Pipeline starting', 0, NULL
);

-- 2. Capture LOG_ID
SELECT MAX(LOG_ID) INTO :V_LOG_ID
FROM COCOWATCH_DB.PIPELINE_SCHEMA.PIPELINE_AUDIT_LOGS
WHERE PROC_NAME = 'SP_LOAD_BUDGET_DATA' AND STATUS = 'STARTED';

-- 3. ... run your pipeline logic ...

-- 4. Log success
CALL COCOWATCH_DB.PIPELINE_SCHEMA.SP_LOGGER_REFRESH(
    'SP_LOAD_BUDGET_DATA', CURRENT_DATABASE(), CURRENT_SCHEMA(),
    'TASK_LOAD_BUDGET', 'SUCCESS', 'Loaded 100 rows', :V_LOG_ID, NULL
);

-- OR on failure (inside EXCEPTION block):
CALL COCOWATCH_DB.PIPELINE_SCHEMA.SP_LOGGER_REFRESH(
    'SP_LOAD_BUDGET_DATA', CURRENT_DATABASE(), CURRENT_SCHEMA(),
    'TASK_LOAD_BUDGET', 'FAILED', :V_ERR_MSG, :V_LOG_ID, NULL
);
```

### Data Pipelines Included

| Procedure                    | Target Table           | Strategy          |
|------------------------------|------------------------|-------------------|
| `SP_LOAD_BUDGET_DATA`        | `BUDGET_DATA`          | Truncate & reload |
| `SP_LOAD_FORECAST_DATA`      | `FORECAST_DATA`        | Truncate & reload |
| `SP_LOAD_INCOME_STATEMENT`   | `INCOME_STATEMENT_DATA`| Multi-stage load  |
| `SP_LOAD_CASHFLOW_DATA`      | `CASHFLOW_DATA`        | Truncate & reload |
| `SP_LOAD_ACTUALS_DATA`       | `ACTUALS_DATA`         | Truncate & reload |
| `SP_LOAD_HEADCOUNT_DATA`     | `HEADCOUNT_DATA`       | MERGE (upsert)    |
| `SP_LOAD_DEPARTMENT_BUDGETS` | `DEPT_BUDGET_DATA`     | Truncate & reload |
| `SP_LOAD_VARIANCE_REPORT`    | `VARIANCE_REPORT`      | Truncate & reload |

---

## Tables

| Table                   | Rows | Description                                |
|-------------------------|------|--------------------------------------------|
| `PIPELINE_AUDIT_LOGS`   | —    | Central audit log for all pipeline runs    |
| `BUDGET_DATA`           | 100  | Annual budget allocations by department    |
| `BUDGET_STAGING`        | 100  | Staging for budget data                    |
| `FORECAST_DATA`         | 50   | Financial forecasts by quarter             |
| `FORECAST_STAGING`      | 50   | Staging for forecast data                  |
| `INCOME_STATEMENT_DATA` | 200  | Monthly income statement line items        |
| `INCOME_STAGING`        | 200  | Staging for income data                    |
| `INCOME_SUMMARY`        | 3    | Aggregated income summary                  |
| `CASHFLOW_DATA`         | —    | Cash inflows and outflows                  |
| `CASHFLOW_STAGING`      | —    | Staging for cashflow data                  |
| `ACTUALS_DATA`          | —    | Actual spend by department and month       |
| `ACTUALS_STAGING`       | —    | Staging for actuals data                   |
| `HEADCOUNT_DATA`        | —    | Headcount and salary by department         |
| `HEADCOUNT_STAGING`     | —    | Staging for headcount data                 |
| `DEPT_BUDGET_DATA`      | —    | Quarterly departmental budgets             |
| `DEPT_BUDGET_STAGING`   | —    | Staging for department budget data         |
| `VARIANCE_REPORT`       | —    | Budget vs. actual variance analysis        |
| `VARIANCE_STAGING`      | —    | Staging for variance data                  |

---

## Email Alerts

On pipeline failure, `SP_LOGGER_REFRESH` sends a styled HTML email containing:
- Database, schema, task, and procedure context
- The error message
- The captured failed SQL statement
- A link reference to `PIPELINE_AUDIT_LOGS` for investigation

**Requires:** A notification integration named `GM_EMAIL_ALERTS` configured via `SYSTEM$SEND_EMAIL`.

---

## License

This project is provided as-is for internal pipeline monitoring use.
