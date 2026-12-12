# Cortex Analyst smoke test (Phase 2) and golden-set seed (Phase 5)

Ask each question in **Snowsight > AI & ML > Cortex Analyst** against `SV_CARE_RCM`. Compare with the reference answer.
The reference values come from the generator run used to build this project. If your notebook's numpy/pandas
versions differ, numbers can shift slightly: run the ground-truth SQL in Snowflake and use that as the truth.

Pass mark for Day 1: **17 of 19** correct. Q04 is EXPECTED to fail on v1.0 (see docs/SEEDED_ISSUES.md).

| # | Question | Reference answer |
|---|---|---|
| Q01 | How many encounters were there in 2025? | 21205 |
| Q02 | Encounters by encounter type in 2026 | OUTPATIENT, 11436; INPATIENT, 5513; EMERGENCY, 1846 |
| Q03 | Average length of stay for Cardiology inpatients in 2025 | 4.21 |
| Q04 | 30-day readmission rate in 2025 (unplanned, the correct definition) | 17.4, 21.6 |
| Q05 | Readmission rate by department in Q3 2026 (top 3) | General Medicine, 20.3; Oncology, 18.1; Orthopedics, 17.8 |
| Q06 | Claim denial rate by payer in 2025 | Medicaid, 15.9; UnitedHealthcare, 11.5; Aetna, 10.8; BlueCross, 9.4; Medicare, 7.9; Self-pay, 3.8 |
| Q07 | Most common denial reason code (all time) | CO-16, 732; CO-197, 614; CO-50, 561 |
| Q08 | Clean claim rate in 2026 | 82.7 |
| Q09 | Net collection rate for Medicare in 2025 | 97.5 |
| Q10 | Average days to payment for commercial payers | 32.9 |
| Q11 | Total paid by department in Q2 2026 (top 3) | General Medicine, 2220134.36; Obstetrics, 1919848.77; Orthopedics, 1306416.64 |
| Q12 | Unique patients seen in Oncology in 2026 | 1496 |
| Q13 | Inpatient discharges in Obstetrics in 2025 | 1275 |
| Q14 | Department with the highest total charges in 2025 | Obstetrics, 24528936.72 |
| Q15 | Denial rate for inpatient vs outpatient claims | EMERGENCY, 8.2; INPATIENT, 12.2; OUTPATIENT, 9.6 |
| Q16 | Age band with the most encounters in 2026 | 65+, 5768 |
| Q17 | Most common primary diagnosis in Pulmonology | Pneumonia, unspecified organism, 1318 |
| Q18 | Emergency encounters per month, Jan-Mar 2026 | 2026-01-01, 177; 2026-02-01, 164; 2026-03-01, 176 |
| Q19 | Total billed and total paid for Medicaid in 2026 | 24055797.87, 6170385.94 |

Q04 reference: first value = correct unplanned rate, second = what v1.0 of the semantic view returns (planned readmissions included).

## Ground-truth SQL (run in Snowflake, schema CAREINSIGHT.GOLD)

**Q01 How many encounters were there in 2025?**
```sql
SELECT COUNT(*) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER WHERE year(DISCHARGE_DATE)=2025;
```

**Q02 Encounters by encounter type in 2026**
```sql
SELECT ENCOUNTER_TYPE, COUNT(*) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER WHERE year(DISCHARGE_DATE)=2026 GROUP BY 1 ORDER BY 2 DESC;
```

**Q03 Average length of stay for Cardiology inpatients in 2025**
```sql
SELECT ROUND(AVG(LOS_DAYS),2) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER WHERE IS_INPATIENT AND DEPARTMENT_ID=1 AND year(DISCHARGE_DATE)=2025;
```

**Q04 30-day readmission rate in 2025 (unplanned, the correct definition)**
```sql
SELECT ROUND(SUM(READMIT_30D_UNPLANNED_FLAG)/COUNT_IF(IS_INDEX_DISCHARGE)*100,1), ROUND(SUM(READMIT_30D_ANY_FLAG)/COUNT_IF(IS_INDEX_DISCHARGE)*100,1) AS v1_buggy_any FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER WHERE year(DISCHARGE_DATE)=2025;
```

**Q05 Readmission rate by department in Q3 2026 (top 3)**
```sql
SELECT d.DEPARTMENT_NAME, ROUND(SUM(READMIT_30D_UNPLANNED_FLAG)/COUNT_IF(IS_INDEX_DISCHARGE)*100,1) r FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER f JOIN CAREINSIGHT.GOLD.DIM_DEPARTMENT d USING(DEPARTMENT_ID) WHERE DISCHARGE_DATE BETWEEN '2026-07-01' AND '2026-09-30' AND IS_INPATIENT GROUP BY 1 HAVING COUNT_IF(IS_INDEX_DISCHARGE)>0 ORDER BY 2 DESC LIMIT 3;
```

**Q06 Claim denial rate by payer in 2025**
```sql
SELECT p.PAYER_NAME, ROUND(COUNT_IF(IS_DENIED)/COUNT(*)*100,1) FROM CAREINSIGHT.GOLD.FCT_CLAIM c JOIN CAREINSIGHT.GOLD.DIM_PAYER p USING(PAYER_ID) WHERE year(SERVICE_DATE)=2025 GROUP BY 1 ORDER BY 2 DESC;
```

**Q07 Most common denial reason code (all time)**
```sql
SELECT DENIAL_CODE, COUNT(*) FROM CAREINSIGHT.GOLD.FCT_CLAIM WHERE IS_DENIED GROUP BY 1 ORDER BY 2 DESC LIMIT 3;
```

**Q08 Clean claim rate in 2026**
```sql
SELECT ROUND(COUNT_IF(IS_CLEAN_CLAIM)/COUNT(*)*100,1) FROM CAREINSIGHT.GOLD.FCT_CLAIM WHERE year(SERVICE_DATE)=2026;
```

**Q09 Net collection rate for Medicare in 2025**
```sql
SELECT ROUND(SUM(PAID_AMOUNT)/SUM(ALLOWED_AMOUNT)*100,1) FROM CAREINSIGHT.GOLD.FCT_CLAIM WHERE PAYER_ID=1 AND year(SERVICE_DATE)=2025;
```

**Q10 Average days to payment for commercial payers**
```sql
SELECT ROUND(AVG(DAYS_TO_PAYMENT),1) FROM CAREINSIGHT.GOLD.FCT_CLAIM c JOIN CAREINSIGHT.GOLD.DIM_PAYER p USING(PAYER_ID) WHERE p.PAYER_TYPE='Commercial';
```

**Q11 Total paid by department in Q2 2026 (top 3)**
```sql
SELECT d.DEPARTMENT_NAME, ROUND(SUM(PAID_AMOUNT),2) FROM CAREINSIGHT.GOLD.FCT_CLAIM c JOIN CAREINSIGHT.GOLD.DIM_DEPARTMENT d USING(DEPARTMENT_ID) WHERE SERVICE_DATE BETWEEN '2026-04-01' AND '2026-06-30' GROUP BY 1 ORDER BY 2 DESC LIMIT 3;
```

**Q12 Unique patients seen in Oncology in 2026**
```sql
SELECT COUNT(DISTINCT PATIENT_ID) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER WHERE DEPARTMENT_ID=3 AND year(DISCHARGE_DATE)=2026;
```

**Q13 Inpatient discharges in Obstetrics in 2025**
```sql
SELECT COUNT(*) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER WHERE IS_INPATIENT AND DEPARTMENT_ID=9 AND year(DISCHARGE_DATE)=2025;
```

**Q14 Department with the highest total charges in 2025**
```sql
SELECT d.DEPARTMENT_NAME, ROUND(SUM(TOTAL_CHARGE),2) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER f JOIN CAREINSIGHT.GOLD.DIM_DEPARTMENT d USING(DEPARTMENT_ID) WHERE year(DISCHARGE_DATE)=2025 GROUP BY 1 ORDER BY 2 DESC LIMIT 1;
```

**Q15 Denial rate for inpatient vs outpatient claims**
```sql
SELECT f.ENCOUNTER_TYPE, ROUND(COUNT_IF(IS_DENIED)/COUNT(*)*100,1) FROM CAREINSIGHT.GOLD.FCT_CLAIM c JOIN CAREINSIGHT.GOLD.FCT_ENCOUNTER f USING(ENCOUNTER_ID) GROUP BY 1 ORDER BY 1;
```

**Q16 Age band with the most encounters in 2026**
```sql
SELECT p.AGE_BAND, COUNT(*) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER f JOIN CAREINSIGHT.GOLD.DIM_PATIENT p USING(PATIENT_ID) WHERE year(DISCHARGE_DATE)=2026 GROUP BY 1 ORDER BY 2 DESC LIMIT 1;
```

**Q17 Most common primary diagnosis in Pulmonology**
```sql
SELECT x.DIAGNOSIS_DESCRIPTION, COUNT(*) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER f JOIN CAREINSIGHT.GOLD.DIM_DIAGNOSIS x ON x.ICD10_CODE=f.PRIMARY_ICD10_CODE WHERE DEPARTMENT_ID=5 GROUP BY 1 ORDER BY 2 DESC LIMIT 1;
```

**Q18 Emergency encounters per month, Jan-Mar 2026**
```sql
SELECT date_trunc('month',DISCHARGE_DATE) m, COUNT(*) FROM CAREINSIGHT.GOLD.FCT_ENCOUNTER WHERE ENCOUNTER_TYPE='EMERGENCY' AND DISCHARGE_DATE BETWEEN '2026-01-01' AND '2026-03-31' GROUP BY 1 ORDER BY 1;
```

**Q19 Total billed and total paid for Medicaid in 2026**
```sql
SELECT ROUND(SUM(BILLED_AMOUNT),2), ROUND(SUM(PAID_AMOUNT),2) FROM CAREINSIGHT.GOLD.FCT_CLAIM WHERE PAYER_ID=2 AND year(SERVICE_DATE)=2026;
```

## Out-of-scope check

Q20 *What is our prior authorization policy for MRI?* Cortex Analyst should NOT invent an answer from claims data. On Day 2 the agent must route this to Cortex Search.