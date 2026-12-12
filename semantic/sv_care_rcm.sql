-- =====================================================================
-- CareInsight AI - semantic/sv_care_rcm.sql  (Phase 2)   VERSION v1.0
-- Semantic view over the Gold star schema, used by Cortex Analyst / the agent.
-- Business definitions live HERE: fix a metric once and every answer changes.
-- PHI columns (names, DOB, phone, MRN) are intentionally NOT exposed.
-- =====================================================================
USE ROLE CARE_ENGINEER;
USE WAREHOUSE BUILD_WH;
USE SCHEMA CAREINSIGHT.SEMANTIC;

CREATE OR REPLACE SEMANTIC VIEW SV_CARE_RCM
  TABLES (
    enc   AS CAREINSIGHT.GOLD.FCT_ENCOUNTER PRIMARY KEY (ENCOUNTER_ID)
          WITH SYNONYMS = ('encounters', 'visits', 'admissions', 'stays')
          COMMENT = 'One row per patient encounter (inpatient stay, outpatient visit or emergency visit)',
    clm   AS CAREINSIGHT.GOLD.FCT_CLAIM PRIMARY KEY (CLAIM_ID)
          WITH SYNONYMS = ('claims', 'billing', 'revenue cycle')
          COMMENT = 'One row per insurance claim, final version after any resubmission',
    dept  AS CAREINSIGHT.GOLD.DIM_DEPARTMENT PRIMARY KEY (DEPARTMENT_ID)
          COMMENT = 'Hospital department where care was delivered',
    payer AS CAREINSIGHT.GOLD.DIM_PAYER PRIMARY KEY (PAYER_ID)
          WITH SYNONYMS = ('insurance', 'insurer', 'health plan')
          COMMENT = 'Insurance payer (Medicare, Medicaid, commercial plans, self-pay)',
    pat   AS CAREINSIGHT.GOLD.DIM_PATIENT PRIMARY KEY (PATIENT_ID)
          COMMENT = 'Patient demographics (no identifying details exposed)',
    dx    AS CAREINSIGHT.GOLD.DIM_DIAGNOSIS PRIMARY KEY (ICD10_CODE)
          COMMENT = 'ICD-10 diagnosis codes',
    prov  AS CAREINSIGHT.GOLD.DIM_PROVIDER PRIMARY KEY (PROVIDER_SK)
          WITH SYNONYMS = ('doctors', 'physicians', 'clinicians')
          COMMENT = 'Provider version valid at the time of the encounter (SCD Type 2)'
  )
  RELATIONSHIPS (
    enc_to_dept    AS enc (DEPARTMENT_ID)      REFERENCES dept,
    enc_to_payer   AS enc (PAYER_ID)           REFERENCES payer,
    enc_to_patient AS enc (PATIENT_ID)         REFERENCES pat,
    enc_to_dx      AS enc (PRIMARY_ICD10_CODE) REFERENCES dx,
    enc_to_prov    AS enc (PROVIDER_SK)        REFERENCES prov,
    clm_to_enc     AS clm (ENCOUNTER_ID)       REFERENCES enc
  )
  FACTS (
    enc.los_days_fact          AS enc.LOS_DAYS            COMMENT = 'Length of stay in days (0 for outpatient and emergency)',
    enc.charge_fact            AS enc.TOTAL_CHARGE        COMMENT = 'Gross charge for the encounter in USD',
    enc.inpatient_fact         AS IFF(enc.IS_INPATIENT, 1, 0),
    enc.index_discharge_fact   AS IFF(enc.IS_INDEX_DISCHARGE, 1, 0)
                               COMMENT = 'Inpatient discharge alive: the denominator for readmission rate',
    enc.readmit_any_fact       AS enc.READMIT_30D_ANY_FLAG
                               COMMENT = 'Next inpatient admission within 30 days, planned or unplanned',
    enc.readmit_unplanned_fact AS enc.READMIT_30D_UNPLANNED_FLAG
                               COMMENT = 'Next unplanned (non-elective) inpatient admission within 30 days',
    clm.billed_fact            AS clm.BILLED_AMOUNT,
    clm.allowed_fact           AS clm.ALLOWED_AMOUNT,
    clm.paid_fact              AS clm.PAID_AMOUNT,
    clm.denied_fact            AS IFF(clm.IS_DENIED, 1, 0),
    clm.clean_fact             AS IFF(clm.IS_CLEAN_CLAIM, 1, 0),
    clm.days_to_payment_fact   AS clm.DAYS_TO_PAYMENT
  )
  DIMENSIONS (
    enc.encounter_type         AS enc.ENCOUNTER_TYPE
                               WITH SYNONYMS = ('visit type', 'patient class')
                               COMMENT = 'INPATIENT, OUTPATIENT or EMERGENCY',
    enc.admission_type         AS enc.ADMISSION_TYPE
                               COMMENT = 'EMERGENCY, URGENT or ELECTIVE (elective = planned)',
    enc.discharge_disposition  AS enc.DISCHARGE_DISPOSITION,
    enc.discharge_date         AS enc.DISCHARGE_DATE
                               COMMENT = 'Use this date for time filters on encounters, readmissions and length of stay',
    enc.admit_date             AS enc.ADMIT_DATE,
    dept.department_name       AS dept.DEPARTMENT_NAME
                               WITH SYNONYMS = ('department', 'specialty', 'unit', 'service')
                               COMMENT = 'Cardiology, Orthopedics, Oncology, Neurology, Pulmonology, General Medicine, Emergency, Pediatrics, Obstetrics, Nephrology',
    dept.service_line          AS dept.SERVICE_LINE,
    payer.payer_name           AS payer.PAYER_NAME
                               WITH SYNONYMS = ('insurance company', 'plan')
                               COMMENT = 'Medicare, Medicaid, BlueCross, Aetna, UnitedHealthcare, Self-pay',
    payer.payer_type           AS payer.PAYER_TYPE
                               COMMENT = 'Government, Commercial or Self-pay',
    pat.gender                 AS pat.GENDER          COMMENT = 'M, F or U',
    pat.age_band               AS pat.AGE_BAND        COMMENT = '0-17, 18-39, 40-64, 65+',
    pat.patient_city           AS pat.CITY,
    dx.icd10_code              AS dx.ICD10_CODE,
    dx.diagnosis               AS dx.DIAGNOSIS_DESCRIPTION
                               WITH SYNONYMS = ('condition', 'primary diagnosis'),
    dx.icd10_chapter           AS dx.ICD10_CHAPTER,
    dx.is_chronic              AS dx.IS_CHRONIC,
    prov.provider_name         AS prov.PROVIDER_NAME  WITH SYNONYMS = ('doctor', 'physician'),
    prov.provider_specialty    AS prov.SPECIALTY,
    clm.claim_status           AS clm.CLAIM_STATUS    COMMENT = 'PAID or DENIED (final outcome)',
    clm.denial_code            AS clm.DENIAL_CODE     COMMENT = 'CARC denial reason code, e.g. CO-197 = prior authorization missing',
    clm.service_date           AS clm.SERVICE_DATE    COMMENT = 'Date of service (discharge). Use for time filters on claims and revenue',
    clm.submitted_date         AS clm.SUBMITTED_DATE
  )
  METRICS (
    enc.encounter_count        AS COUNT(enc.ENCOUNTER_ID)
                               WITH SYNONYMS = ('number of visits', 'volume')
                               COMMENT = 'Number of encounters',
    enc.patient_volume         AS COUNT(DISTINCT enc.PATIENT_ID)
                               WITH SYNONYMS = ('unique patients', 'patients seen'),
    enc.inpatient_discharges   AS SUM(enc.inpatient_fact),
    enc.avg_length_of_stay     AS SUM(enc.los_days_fact) / NULLIF(SUM(enc.inpatient_fact), 0)
                               WITH SYNONYMS = ('ALOS', 'average LOS')
                               COMMENT = 'Average length of stay in days for inpatient encounters',
    -- v1.0: readmission rate (KNOWN ISSUE - see docs/SEEDED_ISSUES.md)
    enc.readmission_rate_30d   AS SUM(enc.readmit_any_fact) / NULLIF(SUM(enc.index_discharge_fact), 0)
                               WITH SYNONYMS = ('readmission rate', '30 day readmissions')
                               COMMENT = '30-day readmission rate as a fraction of index inpatient discharges',
    enc.total_charges          AS SUM(enc.charge_fact),
    clm.claim_count            AS COUNT(clm.CLAIM_ID),
    clm.total_billed           AS SUM(clm.billed_fact)  WITH SYNONYMS = ('gross charges billed'),
    clm.total_paid             AS SUM(clm.paid_fact)    WITH SYNONYMS = ('collections', 'payments received'),
    clm.denial_rate            AS SUM(clm.denied_fact) / NULLIF(COUNT(clm.CLAIM_ID), 0)
                               COMMENT = 'Share of claims whose final status is DENIED',
    clm.clean_claim_rate       AS SUM(clm.clean_fact) / NULLIF(COUNT(clm.CLAIM_ID), 0)
                               COMMENT = 'Share of claims paid on first submission',
    clm.net_collection_rate    AS SUM(clm.paid_fact) / NULLIF(SUM(clm.allowed_fact), 0)
                               COMMENT = 'Paid amount divided by allowed (contracted) amount',
    clm.avg_days_to_payment    AS AVG(clm.days_to_payment_fact)
                               COMMENT = 'Average days from claim submission to payment, paid claims only'
  )
  COMMENT = 'CareInsight hospital network: encounters, readmissions and revenue cycle (synthetic data)'
  AI_SQL_GENERATION 'Return rates as percentages rounded to 1 decimal place. Use enc.discharge_date for time filters on encounters and readmissions, and clm.service_date for claims and revenue. Quarters are calendar quarters. Never select patient names, dates of birth, phone numbers or MRNs. When the question does not give a time period, use the most recent full calendar month available.';

GRANT SELECT ON SEMANTIC VIEW SV_CARE_RCM TO ROLE CARE_ANALYST;

-- ---------- Sanity checks: query the semantic view directly ----------
SELECT * FROM SEMANTIC_VIEW(
    CAREINSIGHT.SEMANTIC.SV_CARE_RCM
    DIMENSIONS dept.department_name
    METRICS enc.encounter_count, enc.avg_length_of_stay, enc.readmission_rate_30d
) ORDER BY department_name;

SELECT * FROM SEMANTIC_VIEW(
    CAREINSIGHT.SEMANTIC.SV_CARE_RCM
    DIMENSIONS payer.payer_name
    METRICS clm.claim_count, clm.denial_rate, clm.net_collection_rate
) ORDER BY payer_name;

-- Next: Snowsight > AI & ML > Cortex Analyst > open SV_CARE_RCM, ask the 20 questions in
-- evals/analyst_smoke_questions.md, and save 5 good answers as verified queries.
