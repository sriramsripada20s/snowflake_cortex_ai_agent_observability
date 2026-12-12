-- =====================================================================
-- CareInsight AI - 40_quality.sql  (Phase 1)
-- Data tests + legacy reconciliation, results stored in QUALITY.TEST_RESULTS
-- so the Streamlit "Data Health" page and CI can read them.
-- =====================================================================
USE ROLE CARE_ENGINEER;
USE WAREHOUSE BUILD_WH;
USE SCHEMA CAREINSIGHT.QUALITY;

CREATE TABLE IF NOT EXISTS TEST_RESULTS (
    RUN_AT       TIMESTAMP_NTZ,
    TEST_NAME    STRING,
    LAYER        STRING,
    FAILING_ROWS NUMBER,
    THRESHOLD    NUMBER,
    STATUS       STRING,     -- PASS / WARN / FAIL
    DETAIL       STRING
);

-- ---------- 1. Legacy BI reconciliation (row level) ----------
CREATE OR REPLACE TABLE RECON_MONTHLY_RCM AS
SELECT
    COALESCE(g.REPORT_MONTH, l.REPORT_MONTH::DATE) AS REPORT_MONTH,
    COALESCE(g.DEPARTMENT, l.DEPARTMENT)           AS DEPARTMENT,
    COALESCE(g.PAYER, l.PAYER)                     AS PAYER,
    l.CLAIM_COUNT  AS LEGACY_CLAIMS,   g.CLAIM_COUNT  AS GOLD_CLAIMS,
    l.BILLED_AMOUNT AS LEGACY_BILLED,  g.BILLED_AMOUNT AS GOLD_BILLED,
    l.PAID_AMOUNT  AS LEGACY_PAID,     g.PAID_AMOUNT  AS GOLD_PAID,
    l.DENIED_CLAIMS AS LEGACY_DENIED,  g.DENIED_CLAIMS AS GOLD_DENIED,
    l.DENIAL_RATE_PCT AS LEGACY_RATE,  g.DENIAL_RATE_PCT AS GOLD_RATE,
    CASE
        WHEN g.REPORT_MONTH IS NULL THEN 'MISSING_IN_GOLD'
        WHEN l.REPORT_MONTH IS NULL THEN 'MISSING_IN_LEGACY'
        WHEN g.CLAIM_COUNT <> l.CLAIM_COUNT OR g.DENIED_CLAIMS <> l.DENIED_CLAIMS
          OR ABS(g.BILLED_AMOUNT - l.BILLED_AMOUNT) > 0.005
          OR ABS(g.PAID_AMOUNT - l.PAID_AMOUNT) > 0.005 THEN 'VALUE_MISMATCH'
        WHEN g.DENIAL_RATE_PCT <> l.DENIAL_RATE_PCT THEN 'ROUNDING_ONLY'   -- legacy tool rounds half-to-even
        ELSE 'MATCH'
    END AS RESULT
FROM CAREINSIGHT.GOLD.GV_MONTHLY_RCM g
FULL OUTER JOIN CAREINSIGHT.BRONZE.LEGACY_MONTHLY_RCM_REPORT l
  ON g.REPORT_MONTH = l.REPORT_MONTH::DATE AND g.DEPARTMENT = l.DEPARTMENT AND g.PAYER = l.PAYER;

SELECT RESULT, COUNT(*) AS ROWS_ FROM RECON_MONTHLY_RCM GROUP BY 1 ORDER BY 1;
-- expected: MATCH 1371, ROUNDING_ONLY 10 (explained: half-even vs half-up rounding of the rate)

-- ---------- 2. Data tests ----------
INSERT INTO TEST_RESULTS
WITH t AS (
    SELECT 'legacy_rcm_value_mismatch' AS TEST_NAME, 'GOLD' AS LAYER,
           (SELECT COUNT(*) FROM RECON_MONTHLY_RCM WHERE RESULT IN ('VALUE_MISMATCH','MISSING_IN_GOLD','MISSING_IN_LEGACY')) AS N,
           0 AS THRESHOLD, 'Counts and amounts must match the legacy report exactly' AS DETAIL
    UNION ALL SELECT 'legacy_rcm_rounding_only', 'GOLD',
           (SELECT COUNT(*) FROM RECON_MONTHLY_RCM WHERE RESULT = 'ROUNDING_ONLY'), 999999,
           'Rate differs by 0.01 only, legacy rounds half-to-even (explained, not a defect)'
    UNION ALL SELECT 'duplicate_encounters_gold', 'GOLD',
           (SELECT COUNT(*) - COUNT(DISTINCT ENCOUNTER_ID) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER), 0,
           'Bronze had 300 re-sent rows, Silver keeps the first load'
    UNION ALL SELECT 'duplicate_claims_gold', 'GOLD',
           (SELECT COUNT(*) - COUNT(DISTINCT CLAIM_ID) FROM CAREINSIGHT.GOLD.FCT_CLAIM), 0,
           'Resubmissions collapsed to the final version'
    UNION ALL SELECT 'orphan_claims_excluded', 'SILVER',
           (SELECT COUNT(*) FROM CAREINSIGHT.SILVER.CLAIM WHERE IS_ORPHAN), 999999,
           'Claims with no encounter: kept in Silver for follow-up, excluded from Gold'
    UNION ALL SELECT 'encounters_without_claim', 'GOLD',
           (SELECT COUNT(*) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER f
             WHERE NOT EXISTS (SELECT 1 FROM CAREINSIGHT.GOLD.FCT_CLAIM c WHERE c.ENCOUNTER_ID = f.ENCOUNTER_ID)), 250,
           'Missing records - encounters not yet billed (warn above 250)'
    UNION ALL SELECT 'null_diagnosis_codes', 'SILVER',
           (SELECT COUNT_IF(NOT IS_VALID_CODE) FROM CAREINSIGHT.SILVER.ENCOUNTER_DIAGNOSIS), 1000,
           'Source sent null ICD-10 codes (warn above 1000)'
    UNION ALL SELECT 'encounter_without_provider_version', 'GOLD',
           (SELECT COUNT_IF(PROVIDER_SK IS NULL) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER), 0,
           'SCD2 join - every encounter must find the provider version valid at admission'
    UNION ALL SELECT 'negative_or_null_amounts', 'GOLD',
           (SELECT COUNT(*) FROM CAREINSIGHT.GOLD.FCT_CLAIM
             WHERE BILLED_AMOUNT IS NULL OR BILLED_AMOUNT < 0 OR PAID_AMOUNT < 0 OR PAID_AMOUNT > ALLOWED_AMOUNT), 0,
           'Paid can never exceed allowed'
    UNION ALL SELECT 'discharge_before_admit', 'GOLD',
           (SELECT COUNT(*) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER WHERE DISCHARGE_TS < ADMIT_TS), 0,
           'Timeline sanity check'
)
SELECT CURRENT_TIMESTAMP()::TIMESTAMP_NTZ, TEST_NAME, LAYER, N, THRESHOLD,
       CASE WHEN N = 0 THEN 'PASS'
            WHEN THRESHOLD = 999999 THEN 'INFO'
            WHEN N <= THRESHOLD THEN 'WARN'
            ELSE 'FAIL' END,
       DETAIL
FROM t;

SELECT TEST_NAME, FAILING_ROWS, STATUS, DETAIL
FROM TEST_RESULTS
QUALIFY RUN_AT = MAX(RUN_AT) OVER ()
ORDER BY STATUS, TEST_NAME;
-- expected: no FAIL rows. INFO for rounding (10) and orphans (20); WARN for null codes and unbilled encounters.

-- ---------- 3. Optional: Snowflake data metric functions (Enterprise feature) ----------
-- Snowflake runs these itself and stores results in SNOWFLAKE.LOCAL.DATA_QUALITY_MONITORING_RESULTS.
-- TRIGGER_ON_CHANGES = only runs when the table changes, so it costs nothing on static data.
-- Uncomment to use:
-- ALTER TABLE CAREINSIGHT.GOLD.FCT_CLAIM SET DATA_METRIC_SCHEDULE = 'TRIGGER_ON_CHANGES';
-- ALTER TABLE CAREINSIGHT.GOLD.FCT_CLAIM ADD DATA METRIC FUNCTION SNOWFLAKE.CORE.DUPLICATE_COUNT ON (CLAIM_ID);
-- ALTER TABLE CAREINSIGHT.GOLD.FCT_CLAIM ADD DATA METRIC FUNCTION SNOWFLAKE.CORE.NULL_COUNT ON (BILLED_AMOUNT);
-- ALTER TABLE CAREINSIGHT.GOLD.FCT_CLAIM ADD DATA METRIC FUNCTION SNOWFLAKE.CORE.FRESHNESS ON (LOADED_AT);
