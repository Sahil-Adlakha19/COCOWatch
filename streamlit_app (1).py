"""
CocoWatch Control Center — Streamlit in Snowflake
Pipeline monitoring dashboard for COCOWATCH_DB.PIPELINE_SCHEMA.
"""
import streamlit as st
from snowflake.snowpark.context import get_active_session
from datetime import datetime, timedelta

st.set_page_config(layout="wide")

session = get_active_session()

AUDIT_TABLE = "COCOWATCH_DB.PIPELINE_SCHEMA.PIPELINE_AUDIT_LOGS"
HEALTH_VIEW = "COCOWATCH_DB.PIPELINE_SCHEMA.VW_PIPELINE_HEALTH_DASHBOARD"

st.markdown("""
<style>
    span[data-baseweb="tag"] {
        background-color: #29B5E8 !important;
    }
    span[data-baseweb="tag"] span {
        color: white !important;
    }
    span[data-baseweb="tag"] svg {
        fill: white !important;
    }
    .stMultiSelect [data-baseweb="tag"] {
        background-color: #29B5E8 !important;
    }
    div[data-testid="stMetricValue"] {
        font-size: 28px;
    }
    .stButton > button {
        background-color: #29B5E8;
        color: white;
        border: none;
    }
    .stButton > button:hover {
        background-color: #1A9CD8;
        color: white;
        border: none;
    }
</style>
""", unsafe_allow_html=True)


@st.cache_data(ttl=60)
def run_query(_session, query):
    return _session.sql(query).to_pandas()


def get_all_proc_names():
    df = run_query(session, f"SELECT DISTINCT PROC_NAME FROM {AUDIT_TABLE} ORDER BY PROC_NAME")
    return df["PROC_NAME"].tolist() if not df.empty else []


st.markdown("""
<div style="text-align:center; padding: 10px 0 5px 0;">
    <h1 style="margin-bottom:0;">CocoWatch Control Center</h1>
    <p style="color:#29B5E8; font-size:16px; margin-top:4px;">Catch It &middot; Log It &middot; Fix It</p>
</div>
""", unsafe_allow_html=True)

conn_info = run_query(session, "SELECT CURRENT_DATABASE() AS DB, CURRENT_SCHEMA() AS SCH, CURRENT_ROLE() AS RL, CURRENT_TIMESTAMP() AS TS")
if not conn_info.empty:
    row = conn_info.iloc[0]
    st.caption(f"{row['DB']}.{row['SCH']}  |  Role: {row['RL']}  |  {row['TS']}")

st.divider()

with st.sidebar:
    st.markdown("### Filters")
    default_end = datetime.now().date()
    default_start = default_end - timedelta(days=7)
    date_range = st.date_input("Date range", value=(default_start, default_end))
    all_procs = get_all_proc_names()
    selected_procs = st.multiselect("Pipelines", all_procs, default=all_procs)
    status_filter = st.selectbox("Status", ["All", "SUCCESS", "FAILED", "STARTED"])
    st.divider()
    if st.button("Refresh data"):
        st.cache_data.clear()
        st.rerun()

start_date = date_range[0] if isinstance(date_range, tuple) and len(date_range) > 0 else default_start
end_date = date_range[1] if isinstance(date_range, tuple) and len(date_range) > 1 else default_end

proc_filter_sql = ""
if selected_procs and len(selected_procs) < len(all_procs):
    proc_list = ", ".join([f"'{p}'" for p in selected_procs])
    proc_filter_sql = f" AND PROC_NAME IN ({proc_list})"

status_sql = ""
if status_filter != "All":
    status_sql = f" AND STATUS = '{status_filter}'"

base_where = f"WHERE START_TIME >= '{start_date}' AND START_TIME < DATEADD(DAY, 1, '{end_date}'::DATE) AND STATUS != 'STARTED'{proc_filter_sql}{status_sql}"


metrics_q = f"""
SELECT
    COUNT(*) AS TOTAL_RUNS,
    SUM(CASE WHEN STATUS = 'SUCCESS' THEN 1 ELSE 0 END) AS SUCCESSES,
    SUM(CASE WHEN STATUS = 'FAILED' THEN 1 ELSE 0 END) AS FAILURES,
    ROUND(AVG(TOTAL_DURATION_SECONDS), 2) AS AVG_DURATION,
    COUNT(DISTINCT PROC_NAME) AS ACTIVE_PIPELINES,
    ROUND(SUM(CASE WHEN STATUS = 'SUCCESS' THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0) * 100, 1) AS SUCCESS_RATE
FROM {AUDIT_TABLE}
{base_where}
"""
metrics = run_query(session, metrics_q)
if not metrics.empty and metrics.iloc[0]["TOTAL_RUNS"] > 0:
    m = metrics.iloc[0]
    c1, c2, c3, c4, c5 = st.columns(5)
    c1.metric("Total Runs", int(m["TOTAL_RUNS"]))
    c2.metric("Success Rate", f"{m['SUCCESS_RATE']}%")
    c3.metric("Failed Runs", int(m["FAILURES"]), delta=int(m["FAILURES"]), delta_color="inverse")
    c4.metric("Avg Duration", f"{m['AVG_DURATION']}s")
    c5.metric("Active Pipelines", int(m["ACTIVE_PIPELINES"]))
else:
    st.info("No pipeline runs found for the selected filters.")

st.markdown("")


st.markdown("### Pipeline Status Overview")
status_q = f"""
SELECT PROC_NAME AS "Pipeline",
       LAST_RUN_TIME AS "Last Run",
       LAST_STATUS AS "Status",
       ROUND(LAST_DURATION_SEC, 1) AS "Duration (s)",
       RUNS_THIS_WEEK AS "Runs This Week",
       FAILURES_THIS_WEEK AS "Failures",
       ROUND(WEEK_SUCCESS_RATE_PCT, 0) AS "Success %"
FROM {HEALTH_VIEW}
WHERE SOURCE = 'EXEC_STATUS'
ORDER BY PROC_NAME
"""
status_df = run_query(session, status_q)
if not status_df.empty:
    st.dataframe(status_df, use_container_width=True)
else:
    st.info("No pipeline status data available.")

st.markdown("")


st.markdown("### Failure Log  —  Last 48 Hours")
fail_q = f"""
SELECT LOG_ID AS "ID",
       PROC_NAME AS "Pipeline",
       TASK_NAME AS "Task",
       MESSAGE AS "Error Message",
       FAILED_SQL AS "Failed SQL",
       QUERY_ID AS "Query ID",
       START_TIME AS "Timestamp"
FROM {AUDIT_TABLE}
WHERE STATUS = 'FAILED' AND START_TIME >= DATEADD(HOUR, -48, CURRENT_TIMESTAMP()){proc_filter_sql}
ORDER BY START_TIME DESC
"""
fail_df = run_query(session, fail_q)
if not fail_df.empty:
    st.dataframe(fail_df, use_container_width=True)
else:
    st.success("No failures in the last 48 hours.")

st.markdown("")


col_left, col_right = st.columns(2)

with col_left:
    st.markdown("### Avg Duration Trend  —  14 Days")
    dur_q = f"""
    SELECT DATE(START_TIME) AS RUN_DATE,
           ROUND(AVG(TOTAL_DURATION_SECONDS), 2) AS AVG_DURATION
    FROM {AUDIT_TABLE}
    WHERE STATUS = 'SUCCESS' AND START_TIME >= DATEADD(DAY, -14, CURRENT_DATE()){proc_filter_sql}
    GROUP BY DATE(START_TIME)
    ORDER BY RUN_DATE
    """
    dur_df = run_query(session, dur_q)
    if not dur_df.empty:
        st.bar_chart(dur_df, x="RUN_DATE", y="AVG_DURATION")
    else:
        st.info("No duration data for the last 14 days.")

with col_right:
    st.markdown("### Daily Run Volume  —  14 Days")
    vol_q = f"""
    SELECT DATE(START_TIME) AS RUN_DATE, STATUS, COUNT(*) AS RUNS
    FROM {AUDIT_TABLE}
    WHERE START_TIME >= DATEADD(DAY, -14, CURRENT_DATE()) AND STATUS != 'STARTED'{proc_filter_sql}
    GROUP BY DATE(START_TIME), STATUS
    ORDER BY RUN_DATE
    """
    vol_df = run_query(session, vol_q)
    if not vol_df.empty:
        pivot = vol_df.pivot_table(index="RUN_DATE", columns="STATUS", values="RUNS", fill_value=0).reset_index()
        st.line_chart(pivot, x="RUN_DATE")
    else:
        st.info("No run data for the last 14 days.")

st.markdown("")


st.markdown("### Recent Activity")
recent_q = f"""
SELECT LOG_ID AS "ID",
       PROC_NAME AS "Pipeline",
       STATUS AS "Status",
       MESSAGE AS "Message",
       START_TIME AS "Timestamp",
       ROUND(TOTAL_DURATION_SECONDS, 1) AS "Duration (s)"
FROM {AUDIT_TABLE}
WHERE STATUS != 'STARTED'{proc_filter_sql}
ORDER BY START_TIME DESC
LIMIT 20
"""
recent_df = run_query(session, recent_q)
if not recent_df.empty:
    st.dataframe(recent_df, use_container_width=True)
else:
    st.info("No recent activity found.")

st.divider()
st.markdown(
    "<div style='text-align:center; color:#888; font-size:12px;'>"
    "CocoWatch Pipeline Monitoring  &middot;  Powered by Snowflake"
    "</div>",
    unsafe_allow_html=True,
)
