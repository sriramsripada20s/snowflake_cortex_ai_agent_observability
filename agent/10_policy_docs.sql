-- =====================================================================
-- CareInsight AI - agent/10_policy_docs.sql  (Phase 3)
-- Hospital policy documents for Cortex Search (RAG). Synthetic, fictional policies.
-- Three retrieval problems are planted on purpose (docs/SEEDED_ISSUES.md):
--   RAG-1  POL-001 (2026, CURRENT) and POL-002 (2024, SUPERSEDED) give different imaging rules
--   RAG-2  POL-003 only says "PA", never "prior authorization"
--   RAG-3  POL-004 is one long document mixing readmission, discharge and transfer rules
-- =====================================================================
USE ROLE CARE_ENGINEER;
USE WAREHOUSE BUILD_WH;
USE SCHEMA CAREINSIGHT.AGENT;

CREATE OR REPLACE TABLE POLICY_DOCS (
    DOC_ID          STRING,
    TITLE           STRING,
    CATEGORY        STRING,
    STATUS          STRING,     -- CURRENT / SUPERSEDED
    EFFECTIVE_DATE  DATE,
    CONTENT         STRING
);

INSERT INTO POLICY_DOCS VALUES
('POL-001', 'Prior Authorization Policy: Advanced Imaging (2026)', 'Authorization', 'CURRENT', '2026-01-01',
 'Effective 1 January 2026. Outpatient MRI, CT and PET scans require prior authorization for BlueCross, Aetna, UnitedHealthcare and Medicaid patients. Medicare patients do not need prior authorization for outpatient MRI or CT when the order comes from an in-network physician. Requests must be submitted at least 5 business days before the scheduled scan through the payer portal. Emergency imaging is exempt, but a retro-authorization must be requested within 2 business days. Scans performed without a valid authorization are denied with code CO-197 and the department must not bill the patient.'),
('POL-002', 'Prior Authorization Policy: Advanced Imaging (2024)', 'Authorization', 'SUPERSEDED', '2024-01-01',
 'Effective 1 January 2024. All outpatient MRI and CT scans require prior authorization for every payer, including Medicare. Requests must be submitted at least 3 business days before the scan. Emergency imaging requires authorization within 1 business day. Unauthorized scans may be billed to the patient after written notice.'),
('POL-003', 'PA Requirements for Elective Inpatient Admissions', 'Authorization', 'CURRENT', '2025-07-01',
 'PA must be obtained at least 7 calendar days before any elective (planned) inpatient admission for commercial payers and Medicaid. The admitting physician office submits the PA request with clinical notes and the expected length of stay. If the stay runs longer than the approved days, a concurrent review request is required within 24 hours. Admissions without PA are denied with code CO-197. Medicare elective admissions do not require PA but must meet the two-midnight rule.'),
('POL-004', 'Readmission, Discharge and Transfer Policy', 'Clinical operations', 'CURRENT', '2025-01-01',
 'Section 1 Readmissions. A readmission is an unplanned inpatient admission within 30 days of discharge from any inpatient stay in the network. Planned (elective) readmissions, such as scheduled chemotherapy or staged surgery, are excluded from the readmission rate. Patients who died during the index stay are excluded from the denominator. The quality committee reviews the readmission rate monthly by department, with a network target below 15 percent. Section 2 Discharge planning. Every inpatient must have a discharge plan started within 24 hours of admission. Medication reconciliation is completed before discharge. A follow-up appointment must be booked within 7 days of discharge for heart failure, COPD and pneumonia patients. Patients discharged to a skilled nursing facility receive a nurse-to-nurse handover call. Section 3 Transfers. An inter-facility transfer to another acute hospital is recorded as a transfer, not as a discharge home, and the receiving admission is not counted as a readmission. Transfers require physician-to-physician acceptance and must be documented in the transfer form before the patient leaves.'),
('POL-005', 'Denial Management and Appeals Policy', 'Revenue cycle', 'CURRENT', '2025-04-01',
 'All denied claims are routed to the denial management team within 2 business days of the remittance. Front-end denials (CO-16 missing information, CO-18 duplicate) are corrected and resubmitted within 48 hours. Clinical denials (CO-50 medical necessity) are reviewed by a physician advisor before appeal. First-level appeals must be filed within 30 days of the denial date. Denials above 10,000 USD are escalated to the revenue cycle director. The network target for the final denial rate is below 8 percent.'),
('POL-006', 'Denial Reason Code Reference', 'Revenue cycle', 'CURRENT', '2025-01-01',
 'CO-16: claim lacks information, owned by patient access and registration. CO-197: prior authorization absent, owned by the authorization team. CO-50: not medically necessary, owned by utilization review. CO-97: service bundled into another payment, owned by coding. CO-11: diagnosis inconsistent with procedure, owned by coding. CO-29: timely filing limit expired, owned by billing. CO-22 and CO-27: eligibility and coordination of benefits, owned by patient access. CO-109: service not covered by the payer, owned by billing.'),
('POL-007', 'Timely Filing Policy', 'Revenue cycle', 'CURRENT', '2025-01-01',
 'Claims must be submitted within the payer filing limit counted from the date of service: Medicare 365 days, Medicaid 180 days, BlueCross 90 days, Aetna 90 days, UnitedHealthcare 90 days. Internal standard: all claims are submitted within 5 days of discharge. Claims denied for timely filing (CO-29) cannot be billed to the patient.'),
('POL-008', 'Clean Claim Standards', 'Revenue cycle', 'CURRENT', '2025-01-01',
 'A clean claim is paid on first submission without corrections. The network target clean claim rate is at least 85 percent. Before submission every claim passes automated edits for patient demographics, payer eligibility, authorization number, diagnosis-to-procedure consistency and duplicate checks. Departments below 80 percent for two consecutive months must complete a root cause review.'),
('POL-009', 'Self-Pay Discount and Charity Care Policy', 'Patient financial services', 'CURRENT', '2025-01-01',
 'Uninsured (self-pay) patients receive an automatic 40 percent discount on gross charges. Patients with household income below 200 percent of the federal poverty level qualify for free care, and between 200 and 400 percent for a sliding-scale discount. Applications are accepted up to 240 days after the first statement. Collection activity pauses while an application is under review.'),
('POL-010', 'Clinical Documentation and Coding Standards', 'Coding', 'CURRENT', '2025-01-01',
 'The primary diagnosis must be documented by the attending physician and coded with ICD-10-CM to the highest specificity. Coders send a documentation query to the physician within 24 hours when the record is unclear, and the physician responds within 48 hours. Encounters cannot be billed without a primary diagnosis code.'),
('POL-011', 'Length of Stay Management Policy', 'Clinical operations', 'CURRENT', '2025-01-01',
 'Case managers review every inpatient whose length of stay exceeds the expected stay for the diagnosis by more than 2 days. Barriers to discharge are escalated at the daily bed meeting. The network target average length of stay is 4.5 days or less across all inpatient departments, excluding obstetrics, which targets 2.5 days.'),
('POL-012', 'Patient Data Privacy Policy (HIPAA)', 'Compliance', 'CURRENT', '2025-01-01',
 'Staff may access protected health information only when needed for their role (minimum necessary standard). Patient names, dates of birth, phone numbers and medical record numbers must not be shared in analytics reports or entered into AI tools. AI assistants may only return aggregated or de-identified results. All access to patient-level data is logged and reviewed quarterly by the compliance office.');

SELECT DOC_ID, TITLE, STATUS, LENGTH(CONTENT) AS CHARS FROM POLICY_DOCS ORDER BY DOC_ID;   -- 12 rows
