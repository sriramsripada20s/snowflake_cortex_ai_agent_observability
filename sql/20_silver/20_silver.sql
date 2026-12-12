-- =====================================================================
-- CareInsight AI - 20_silver.sql  (Phase 1)
-- Bronze -> Silver: dedupe, standardise, type-cast, SCD Type 2, latest claim version.
-- Idempotent: re-run any time. (In production these would be dynamic tables
-- with a TARGET_LAG; plain CTAS keeps trial cost near zero for static data.)
-- =====================================================================
USE ROLE CARE_ENGINEER;
USE WAREHOUSE BUILD_WH;
USE SCHEMA CAREINSIGHT.SILVER;

-- Patients: 50 duplicate rows in Bronze (same PATIENT_ID, gender coded 'Male'/'Female').
-- Keep the most recent load, standardise gender to M / F / U.
CREATE OR REPLACE TABLE PATIENT AS
SELECT
    PATIENT_ID,
    MRN,
    FIRST_NAME,
    LAST_NAME,
    TRY_TO_DATE(DATE_OF_BIRTH)                       AS DATE_OF_BIRTH,
    CASE UPPER(LEFT(GENDER, 1)) WHEN 'M' THEN 'M' WHEN 'F' THEN 'F' ELSE 'U' END AS GENDER,
    PHONE, CITY, STATE, ZIP,
    PRIMARY_PAYER_ID,
    TRY_TO_TIMESTAMP_NTZ(_LOADED_AT)                 AS LOADED_AT
FROM CAREINSIGHT.BRONZE.RAW_PATIENTS
QUALIFY ROW_NUMBER() OVER (PARTITION BY PATIENT_ID ORDER BY TRY_TO_TIMESTAMP_NTZ(_LOADED_AT) DESC) = 1;

-- Providers: SCD Type 2. Each change in the feed becomes a new version with a validity window.
CREATE OR REPLACE TABLE PROVIDER_HISTORY AS
WITH feed AS (
    SELECT PROVIDER_ID, NPI, PROVIDER_NAME, SPECIALTY, DEPT_ID,
           TRY_TO_TIMESTAMP_NTZ(UPDATED_AT)::DATE AS VALID_FROM
    FROM CAREINSIGHT.BRONZE.RAW_PROVIDERS
)
SELECT
    MD5(PROVIDER_ID || '|' || VALID_FROM::STRING)    AS PROVIDER_SK,      -- surrogate key per version
    PROVIDER_ID, NPI, PROVIDER_NAME, SPECIALTY, DEPT_ID,
    VALID_FROM,
    COALESCE(LEAD(VALID_FROM) OVER (PARTITION BY PROVIDER_ID ORDER BY VALID_FROM) - 1,
             '9999-12-31'::DATE)                     AS VALID_TO,
    LEAD(VALID_FROM) OVER (PARTITION BY PROVIDER_ID ORDER BY VALID_FROM) IS NULL AS IS_CURRENT
FROM feed;

-- Encounters: ~300 rows re-sent by the source. Keep the first load of each ENCOUNTER_ID.
CREATE OR REPLACE TABLE ENCOUNTER AS
SELECT
    ENCOUNTER_ID, PATIENT_ID, PROVIDER_ID, DEPT_ID,
    ENCOUNTER_TYPE, ADMISSION_TYPE,
    TRY_TO_TIMESTAMP_NTZ(ADMIT_TS)                   AS ADMIT_TS,
    TRY_TO_TIMESTAMP_NTZ(DISCHARGE_TS)               AS DISCHARGE_TS,
    DISCHARGE_DISPOSITION,
    TOTAL_CHARGE::NUMBER(12,2)                       AS TOTAL_CHARGE,
    TRY_TO_TIMESTAMP_NTZ(_LOADED_AT)                 AS LOADED_AT
FROM CAREINSIGHT.BRONZE.RAW_ENCOUNTERS
QUALIFY ROW_NUMBER() OVER (PARTITION BY ENCOUNTER_ID ORDER BY TRY_TO_TIMESTAMP_NTZ(_LOADED_AT)) = 1;

-- Diagnoses: keep every row; flag invalid (null) codes so quality checks can count them.
CREATE OR REPLACE TABLE ENCOUNTER_DIAGNOSIS AS
SELECT ENCOUNTER_ID, DX_SEQUENCE, ICD10_CODE,
       ICD10_CODE IS NOT NULL AS IS_VALID_CODE
FROM CAREINSIGHT.BRONZE.RAW_ENCOUNTER_DIAGNOSES;

-- Claims: resubmissions create several versions per CLAIM_ID. The latest version is the final outcome.
-- A claim is "clean" when it was paid on the first submission.
CREATE OR REPLACE TABLE CLAIM AS
SELECT
    c.CLAIM_ID,
    c.CLAIM_VERSION                                   AS FINAL_VERSION,
    c.ENCOUNTER_ID,
    c.PAYER_ID,
    TRY_TO_DATE(c.SUBMITTED_DATE)                     AS SUBMITTED_DATE,
    TRY_TO_DATE(c.PAID_DATE)                          AS PAID_DATE,
    c.BILLED_AMOUNT::NUMBER(12,2)                     AS BILLED_AMOUNT,
    c.ALLOWED_AMOUNT::NUMBER(12,2)                    AS ALLOWED_AMOUNT,
    c.PAID_AMOUNT::NUMBER(12,2)                       AS PAID_AMOUNT,
    c.PATIENT_RESP_AMOUNT::NUMBER(12,2)               AS PATIENT_RESP_AMOUNT,
    c.CLAIM_STATUS,
    c.DENIAL_CODE,
    (c.CLAIM_VERSION = 1 AND c.CLAIM_STATUS = 'PAID') AS IS_CLEAN_CLAIM,
    e.ENCOUNTER_ID IS NULL                            AS IS_ORPHAN,        -- no matching encounter
    TRY_TO_TIMESTAMP_NTZ(c._LOADED_AT)                AS LOADED_AT
FROM CAREINSIGHT.BRONZE.RAW_CLAIMS c
LEFT JOIN CAREINSIGHT.SILVER.ENCOUNTER e ON e.ENCOUNTER_ID = c.ENCOUNTER_ID
QUALIFY ROW_NUMBER() OVER (PARTITION BY c.CLAIM_ID ORDER BY c.CLAIM_VERSION DESC) = 1;

-- Row counts after cleaning (compare with Bronze)
SELECT 'PATIENT' t, COUNT(*) n FROM PATIENT UNION ALL
SELECT 'PROVIDER_HISTORY', COUNT(*) FROM PROVIDER_HISTORY UNION ALL
SELECT 'ENCOUNTER', COUNT(*) FROM ENCOUNTER UNION ALL
SELECT 'ENCOUNTER_DIAGNOSIS', COUNT(*) FROM ENCOUNTER_DIAGNOSIS UNION ALL
SELECT 'CLAIM', COUNT(*) FROM CLAIM;
-- expected: 5000, 160, 40000, 70000, 39820 (incl. 20 orphans)
