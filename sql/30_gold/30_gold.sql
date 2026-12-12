-- =====================================================================
-- CareInsight AI - 30_gold.sql  (Phase 1)
-- Silver -> Gold star schema: 6 dimensions, 2 facts, 1 bridge, 3 business views.
-- Grain:
--   FCT_ENCOUNTER  one row per encounter (visit)
--   FCT_CLAIM      one row per claim, final version only, orphans excluded
--   BRG_ENCOUNTER_DIAGNOSIS  one row per encounter x valid diagnosis
-- =====================================================================
USE ROLE CARE_ENGINEER;
USE WAREHOUSE BUILD_WH;
USE SCHEMA CAREINSIGHT.GOLD;

-- ---------------- Dimensions ----------------
CREATE OR REPLACE TABLE DIM_DATE AS
SELECT
    d                                   AS DATE_DAY,
    TO_NUMBER(TO_CHAR(d, 'YYYYMMDD'))   AS DATE_KEY,
    YEAR(d)                             AS YEAR,
    QUARTER(d)                          AS QUARTER,
    'Q' || QUARTER(d) || ' ' || YEAR(d) AS QUARTER_NAME,
    MONTH(d)                            AS MONTH,
    DATE_TRUNC('MONTH', d)              AS MONTH_START,
    TO_CHAR(d, 'MON YYYY')              AS MONTH_NAME,
    DAYNAME(d)                          AS DAY_NAME,
    DAYOFWEEKISO(d) IN (6, 7)           AS IS_WEEKEND
FROM (SELECT DATEADD(DAY, SEQ4(), '2024-01-01'::DATE) AS d
      FROM TABLE(GENERATOR(ROWCOUNT => 1461)));             -- 2024-01-01 .. 2027-12-31

CREATE OR REPLACE TABLE DIM_DEPARTMENT AS
SELECT DEPT_ID AS DEPARTMENT_ID, DEPT_NAME AS DEPARTMENT_NAME, SERVICE_LINE
FROM CAREINSIGHT.BRONZE.REF_DEPARTMENT;

CREATE OR REPLACE TABLE DIM_PAYER AS
SELECT PAYER_ID, PAYER_NAME, PAYER_TYPE FROM CAREINSIGHT.BRONZE.REF_PAYER;

CREATE OR REPLACE TABLE DIM_DIAGNOSIS AS
SELECT ICD10_CODE, DESCRIPTION AS DIAGNOSIS_DESCRIPTION, CHAPTER AS ICD10_CHAPTER, IS_CHRONIC
FROM CAREINSIGHT.BRONZE.REF_ICD10
UNION ALL
SELECT 'UNKNOWN', 'Diagnosis not recorded', 'Unknown', FALSE;

CREATE OR REPLACE TABLE DIM_PATIENT AS
SELECT
    p.PATIENT_ID, p.MRN, p.FIRST_NAME, p.LAST_NAME, p.DATE_OF_BIRTH, p.PHONE,   -- PHI: masked in Phase 8
    p.GENDER, p.CITY, p.STATE, p.ZIP,
    CASE
        WHEN DATEDIFF(YEAR, p.DATE_OF_BIRTH, '2026-12-01') < 18 THEN '0-17'
        WHEN DATEDIFF(YEAR, p.DATE_OF_BIRTH, '2026-12-01') < 40 THEN '18-39'
        WHEN DATEDIFF(YEAR, p.DATE_OF_BIRTH, '2026-12-01') < 65 THEN '40-64'
        ELSE '65+' END                                AS AGE_BAND,
    p.PRIMARY_PAYER_ID                                AS PAYER_ID
FROM CAREINSIGHT.SILVER.PATIENT p;

CREATE OR REPLACE TABLE DIM_PROVIDER AS          -- SCD Type 2: one row per provider version
SELECT PROVIDER_SK, PROVIDER_ID, NPI, PROVIDER_NAME, SPECIALTY,
       DEPT_ID AS HOME_DEPARTMENT_ID, VALID_FROM, VALID_TO, IS_CURRENT
FROM CAREINSIGHT.SILVER.PROVIDER_HISTORY;

-- ---------------- Facts ----------------
CREATE OR REPLACE TABLE FCT_ENCOUNTER AS
WITH enc AS (
    SELECT e.*,
           e.ENCOUNTER_TYPE = 'INPATIENT' AS IS_INPATIENT
    FROM CAREINSIGHT.SILVER.ENCOUNTER e
),
ip_next AS (    -- for each inpatient stay, the same patient's next inpatient admission
    SELECT ENCOUNTER_ID,
           LEAD(ADMIT_TS)       OVER (PARTITION BY PATIENT_ID ORDER BY ADMIT_TS) AS NEXT_ADMIT_TS,
           LEAD(ADMISSION_TYPE) OVER (PARTITION BY PATIENT_ID ORDER BY ADMIT_TS) AS NEXT_ADMISSION_TYPE
    FROM enc WHERE IS_INPATIENT
),
primary_dx AS (
    SELECT ENCOUNTER_ID, ICD10_CODE
    FROM CAREINSIGHT.SILVER.ENCOUNTER_DIAGNOSIS
    WHERE DX_SEQUENCE = 1 AND IS_VALID_CODE
)
SELECT
    e.ENCOUNTER_ID,
    e.PATIENT_ID,
    pr.PROVIDER_SK,                                            -- provider version valid at admission
    e.PROVIDER_ID,
    e.DEPT_ID                                       AS DEPARTMENT_ID,   -- where the care happened
    pt.PRIMARY_PAYER_ID                             AS PAYER_ID,
    COALESCE(dx.ICD10_CODE, 'UNKNOWN')              AS PRIMARY_ICD10_CODE,
    e.ENCOUNTER_TYPE,
    e.ADMISSION_TYPE,
    e.DISCHARGE_DISPOSITION,
    e.ADMIT_TS,
    e.DISCHARGE_TS,
    e.ADMIT_TS::DATE                                AS ADMIT_DATE,
    e.DISCHARGE_TS::DATE                            AS DISCHARGE_DATE,
    TO_NUMBER(TO_CHAR(e.DISCHARGE_TS, 'YYYYMMDD'))  AS DISCHARGE_DATE_KEY,
    IFF(e.IS_INPATIENT, DATEDIFF(DAY, e.ADMIT_TS, e.DISCHARGE_TS), 0) AS LOS_DAYS,
    e.IS_INPATIENT,
    e.IS_INPATIENT AND e.DISCHARGE_DISPOSITION <> 'EXPIRED'           AS IS_INDEX_DISCHARGE,
    e.ADMISSION_TYPE = 'ELECTIVE'                                     AS IS_PLANNED_ADMISSION,
    -- readmission within 30 days of discharge, ANY type (includes planned/elective returns)
    IFF(e.IS_INPATIENT AND e.DISCHARGE_DISPOSITION <> 'EXPIRED'
        AND DATEDIFF(DAY, e.DISCHARGE_TS, n.NEXT_ADMIT_TS) BETWEEN 0 AND 30, 1, 0) AS READMIT_30D_ANY_FLAG,
    -- readmission within 30 days, UNPLANNED only (the standard quality definition)
    IFF(e.IS_INPATIENT AND e.DISCHARGE_DISPOSITION <> 'EXPIRED'
        AND DATEDIFF(DAY, e.DISCHARGE_TS, n.NEXT_ADMIT_TS) BETWEEN 0 AND 30
        AND n.NEXT_ADMISSION_TYPE <> 'ELECTIVE', 1, 0)                    AS READMIT_30D_UNPLANNED_FLAG,
    e.TOTAL_CHARGE
FROM enc e
LEFT JOIN ip_next n   ON n.ENCOUNTER_ID = e.ENCOUNTER_ID
LEFT JOIN primary_dx dx ON dx.ENCOUNTER_ID = e.ENCOUNTER_ID
LEFT JOIN CAREINSIGHT.SILVER.PATIENT pt ON pt.PATIENT_ID = e.PATIENT_ID
LEFT JOIN CAREINSIGHT.SILVER.PROVIDER_HISTORY pr
       ON pr.PROVIDER_ID = e.PROVIDER_ID
      AND e.ADMIT_TS::DATE BETWEEN pr.VALID_FROM AND pr.VALID_TO;

CREATE OR REPLACE TABLE FCT_CLAIM AS
SELECT
    c.CLAIM_ID,
    c.FINAL_VERSION,
    c.ENCOUNTER_ID,
    f.PATIENT_ID,
    c.PAYER_ID,
    f.DEPARTMENT_ID,
    f.DISCHARGE_DATE                               AS SERVICE_DATE,
    f.DISCHARGE_DATE_KEY                           AS SERVICE_DATE_KEY,
    c.SUBMITTED_DATE,
    c.PAID_DATE,
    c.BILLED_AMOUNT,
    c.ALLOWED_AMOUNT,
    c.PAID_AMOUNT,
    c.PATIENT_RESP_AMOUNT,
    c.CLAIM_STATUS,
    c.CLAIM_STATUS = 'DENIED'                      AS IS_DENIED,
    c.DENIAL_CODE,
    c.IS_CLEAN_CLAIM,
    DATEDIFF(DAY, c.SUBMITTED_DATE, c.PAID_DATE)   AS DAYS_TO_PAYMENT,
    c.LOADED_AT
FROM CAREINSIGHT.SILVER.CLAIM c
JOIN CAREINSIGHT.GOLD.FCT_ENCOUNTER f ON f.ENCOUNTER_ID = c.ENCOUNTER_ID   -- excludes orphan claims
WHERE NOT c.IS_ORPHAN;

-- ---------------- Bridge (many diagnoses per encounter) ----------------
CREATE OR REPLACE TABLE BRG_ENCOUNTER_DIAGNOSIS AS
SELECT ENCOUNTER_ID, ICD10_CODE, DX_SEQUENCE, DX_SEQUENCE = 1 AS IS_PRIMARY
FROM CAREINSIGHT.SILVER.ENCOUNTER_DIAGNOSIS
WHERE IS_VALID_CODE;

-- ---------------- Business views ----------------
-- Replaces the legacy BI "Monthly Revenue Cycle Report". Must reconcile exactly.
CREATE OR REPLACE VIEW GV_MONTHLY_RCM AS
SELECT
    DATE_TRUNC('MONTH', c.SERVICE_DATE)                 AS REPORT_MONTH,
    d.DEPARTMENT_NAME                                   AS DEPARTMENT,
    p.PAYER_NAME                                        AS PAYER,
    COUNT(*)                                            AS CLAIM_COUNT,
    SUM(c.BILLED_AMOUNT)                                AS BILLED_AMOUNT,
    SUM(c.PAID_AMOUNT)                                  AS PAID_AMOUNT,
    COUNT_IF(c.IS_DENIED)                               AS DENIED_CLAIMS,
    ROUND(COUNT_IF(c.IS_DENIED) / COUNT(*) * 100, 2)    AS DENIAL_RATE_PCT
FROM FCT_CLAIM c
JOIN DIM_DEPARTMENT d ON d.DEPARTMENT_ID = c.DEPARTMENT_ID
JOIN DIM_PAYER p      ON p.PAYER_ID = c.PAYER_ID
GROUP BY 1, 2, 3;

CREATE OR REPLACE VIEW GV_READMISSIONS AS
SELECT
    DATE_TRUNC('MONTH', f.DISCHARGE_DATE)               AS DISCHARGE_MONTH,
    d.DEPARTMENT_NAME                                   AS DEPARTMENT,
    p.PAYER_NAME                                        AS PAYER,
    COUNT_IF(f.IS_INDEX_DISCHARGE)                      AS INDEX_DISCHARGES,
    SUM(f.READMIT_30D_UNPLANNED_FLAG)                   AS UNPLANNED_READMISSIONS,
    ROUND(SUM(f.READMIT_30D_UNPLANNED_FLAG) / NULLIF(COUNT_IF(f.IS_INDEX_DISCHARGE), 0) * 100, 2) AS READMISSION_RATE_PCT
FROM FCT_ENCOUNTER f
JOIN DIM_DEPARTMENT d ON d.DEPARTMENT_ID = f.DEPARTMENT_ID
JOIN DIM_PAYER p      ON p.PAYER_ID = f.PAYER_ID
WHERE f.IS_INPATIENT
GROUP BY 1, 2, 3;

-- Pre-aggregated daily view: small, cheap for the agent to query
CREATE OR REPLACE VIEW GV_DEPARTMENT_DAILY AS
SELECT
    f.DISCHARGE_DATE                                    AS DATE_DAY,
    d.DEPARTMENT_NAME                                   AS DEPARTMENT,
    COUNT(*)                                            AS ENCOUNTERS,
    COUNT_IF(f.IS_INPATIENT)                            AS INPATIENT_DISCHARGES,
    SUM(f.LOS_DAYS)                                     AS PATIENT_DAYS,
    SUM(f.TOTAL_CHARGE)                                 AS TOTAL_CHARGES
FROM FCT_ENCOUNTER f
JOIN DIM_DEPARTMENT d ON d.DEPARTMENT_ID = f.DEPARTMENT_ID
GROUP BY 1, 2;

GRANT SELECT ON ALL TABLES IN SCHEMA CAREINSIGHT.GOLD TO ROLE CARE_ANALYST;
GRANT SELECT ON ALL VIEWS  IN SCHEMA CAREINSIGHT.GOLD TO ROLE CARE_ANALYST;

-- ---------------- Quick look ----------------
SELECT COUNT(*) AS ENCOUNTERS, COUNT_IF(IS_INPATIENT) AS INPATIENT,
       ROUND(AVG(IFF(IS_INPATIENT, LOS_DAYS, NULL)), 2) AS ALOS,
       ROUND(SUM(READMIT_30D_UNPLANNED_FLAG) / COUNT_IF(IS_INDEX_DISCHARGE) * 100, 1) AS READMIT_RATE_PCT
FROM FCT_ENCOUNTER;
-- expected: 40000 encounters, 11825 inpatient, ALOS ~4.1, readmission ~16%
