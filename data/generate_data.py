"""
CareInsight AI - synthetic healthcare data generator (Bronze layer).

Creates a small hospital network dataset: patients, providers, encounters,
diagnoses and claims, plus reference tables and a "legacy BI" monthly report.
All data is synthetic. No real PHI.

Planted data-quality problems (found and fixed in Silver/Gold):
  - ~1% duplicate patients (same MRN, inconsistent gender codes)
  - ~300 duplicate encounter rows (re-sent by the source system)
  - ~1% null diagnosis codes
  - ~8% resubmitted claims (two versions of one claim_id; latest wins)
  - ~0.5% encounters with no claim (missing records)
  - 20 orphan claims pointing at encounters that don't exist
  - 10 providers who changed department (for SCD Type 2)

Run inside a Snowflake Notebook (writes BRONZE tables), or locally:
    python generate_data.py --local out_dir     (writes CSVs)
"""
import sys
import numpy as np
import pandas as pd

SEED = 20261212
rng = np.random.default_rng(SEED)

N_PATIENTS = 5000
N_PROVIDERS = 150
N_ENCOUNTERS = 40000
START = pd.Timestamp("2025-01-01")
END = pd.Timestamp("2026-11-30")

# ---------------------------------------------------------------- reference
departments = pd.DataFrame({
    "DEPT_ID": range(1, 11),
    "DEPT_NAME": ["Cardiology", "Orthopedics", "Oncology", "Neurology", "Pulmonology",
                  "General Medicine", "Emergency", "Pediatrics", "Obstetrics", "Nephrology"],
    "SERVICE_LINE": ["Heart & Vascular", "Musculoskeletal", "Cancer Care", "Neurosciences", "Respiratory",
                     "Medicine", "Emergency Services", "Women & Children", "Women & Children", "Medicine"],
})

payers = pd.DataFrame({
    "PAYER_ID": range(1, 7),
    "PAYER_NAME": ["Medicare", "Medicaid", "BlueCross", "Aetna", "UnitedHealthcare", "Self-pay"],
    "PAYER_TYPE": ["Government", "Government", "Commercial", "Commercial", "Commercial", "Self-pay"],
})
PAYER_MIX = [0.30, 0.18, 0.18, 0.14, 0.14, 0.06]
ALLOWED_RATIO = {1: 0.38, 2: 0.32, 3: 0.58, 4: 0.55, 5: 0.56, 6: 0.30}
DENIAL_PROB = {1: 0.07, 2: 0.14, 3: 0.09, 4: 0.10, 5: 0.11, 6: 0.04}

icd = pd.DataFrame([
    ("I21.4", "Non-ST elevation myocardial infarction", "Circulatory", False, 1),
    ("I50.9", "Heart failure, unspecified", "Circulatory", True, 1),
    ("I48.91", "Atrial fibrillation, unspecified", "Circulatory", True, 1),
    ("M17.11", "Primary osteoarthritis, right knee", "Musculoskeletal", True, 2),
    ("S72.001A", "Fracture of femoral neck, initial", "Injury", False, 2),
    ("M54.5", "Low back pain", "Musculoskeletal", False, 2),
    ("C34.90", "Malignant neoplasm of lung", "Neoplasms", True, 3),
    ("C50.911", "Malignant neoplasm of breast", "Neoplasms", True, 3),
    ("D70.1", "Agranulocytosis secondary to chemotherapy", "Blood", False, 3),
    ("I63.9", "Cerebral infarction, unspecified", "Circulatory", False, 4),
    ("G40.909", "Epilepsy, unspecified", "Nervous system", True, 4),
    ("G43.909", "Migraine, unspecified", "Nervous system", True, 4),
    ("J44.1", "COPD with acute exacerbation", "Respiratory", True, 5),
    ("J18.9", "Pneumonia, unspecified organism", "Respiratory", False, 5),
    ("J45.909", "Asthma, unspecified", "Respiratory", True, 5),
    ("E11.9", "Type 2 diabetes without complications", "Endocrine", True, 6),
    ("I10", "Essential hypertension", "Circulatory", True, 6),
    ("N39.0", "Urinary tract infection", "Genitourinary", False, 6),
    ("R07.9", "Chest pain, unspecified", "Symptoms", False, 7),
    ("S06.0X0A", "Concussion, initial encounter", "Injury", False, 7),
    ("R10.9", "Abdominal pain, unspecified", "Symptoms", False, 7),
    ("J06.9", "Acute upper respiratory infection", "Respiratory", False, 8),
    ("A08.4", "Viral intestinal infection", "Infectious", False, 8),
    ("O80", "Encounter for full-term uncomplicated delivery", "Pregnancy", False, 9),
    ("O24.410", "Gestational diabetes, diet controlled", "Pregnancy", False, 9),
    ("N18.4", "Chronic kidney disease, stage 4", "Genitourinary", True, 10),
    ("N17.9", "Acute kidney failure, unspecified", "Genitourinary", False, 10),
], columns=["ICD10_CODE", "DESCRIPTION", "CHAPTER", "IS_CHRONIC", "DEPT_ID"])

denial_reasons = pd.DataFrame([
    ("CO-16", "Claim lacks information needed for adjudication", "Front-end / registration"),
    ("CO-50", "Not deemed a medical necessity", "Clinical"),
    ("CO-97", "Service included in another payment (bundled)", "Coding"),
    ("CO-29", "Time limit for filing has expired", "Timely filing"),
    ("CO-197", "Precertification / prior authorization absent", "Authorization"),
    ("CO-11", "Diagnosis inconsistent with procedure", "Coding"),
    ("CO-22", "Covered by another payer (coordination of benefits)", "Eligibility"),
    ("CO-27", "Expenses incurred after coverage terminated", "Eligibility"),
    ("CO-18", "Exact duplicate claim", "Front-end / registration"),
    ("CO-109", "Not covered by this payer", "Eligibility"),
], columns=["DENIAL_CODE", "DESCRIPTION", "CATEGORY"])
DENIAL_WEIGHTS = [0.18, 0.14, 0.10, 0.05, 0.16, 0.10, 0.08, 0.06, 0.05, 0.08]

FIRST = ["Aarav", "Diya", "James", "Maria", "Wei", "Fatima", "Liam", "Olivia", "Noah", "Emma", "Arjun", "Sofia",
         "Mateo", "Aisha", "Lucas", "Mia", "Ethan", "Priya", "Daniel", "Grace", "Omar", "Chloe", "Ravi", "Hana"]
LAST = ["Smith", "Patel", "Garcia", "Chen", "Johnson", "Khan", "Williams", "Nguyen", "Brown", "Lopez", "Reddy",
        "Miller", "Davis", "Kim", "Wilson", "Martinez", "Anderson", "Iyer", "Thomas", "Moore"]
CITIES = [("Tampa", "FL", "336"), ("Orlando", "FL", "328"), ("Miami", "FL", "331"), ("Jacksonville", "FL", "322"),
          ("West Palm Beach", "FL", "334"), ("Gainesville", "FL", "326")]
SPECIALTY = {1: "Cardiologist", 2: "Orthopedic Surgeon", 3: "Oncologist", 4: "Neurologist", 5: "Pulmonologist",
             6: "Internist", 7: "Emergency Physician", 8: "Pediatrician", 9: "Obstetrician", 10: "Nephrologist"}


def pick(arr, n, p=None):
    return rng.choice(arr, size=n, p=p)


# ---------------------------------------------------------------- patients
pid = np.arange(1, N_PATIENTS + 1)
city_idx = rng.integers(0, len(CITIES), N_PATIENTS)
dob = START - pd.to_timedelta(rng.integers(365 * 1, 365 * 90, N_PATIENTS), unit="D")
patients = pd.DataFrame({
    "PATIENT_ID": [f"P{i:05d}" for i in pid],
    "MRN": [f"MRN{1000000 + i}" for i in pid],
    "FIRST_NAME": pick(FIRST, N_PATIENTS),
    "LAST_NAME": pick(LAST, N_PATIENTS),
    "DATE_OF_BIRTH": dob.date,
    "GENDER": pick(["M", "F"], N_PATIENTS),
    "PHONE": [f"({rng.integers(200, 999)}) 555-{rng.integers(1000, 9999)}" for _ in pid],
    "CITY": [CITIES[i][0] for i in city_idx],
    "STATE": [CITIES[i][1] for i in city_idx],
    "ZIP": [f"{CITIES[i][2]}{rng.integers(10, 99)}" for i in city_idx],
    "PRIMARY_PAYER_ID": pick(payers.PAYER_ID.values, N_PATIENTS, PAYER_MIX),
})
patients["_LOADED_AT"] = pd.Timestamp("2026-12-01 02:00:00")
# planted: duplicates with inconsistent gender coding, loaded later
dup = patients.sample(50, random_state=SEED).copy()
dup["GENDER"] = dup["GENDER"].map({"M": "Male", "F": "Female"})
dup["_LOADED_AT"] = pd.Timestamp("2026-12-02 02:00:00")
patients = pd.concat([patients, dup], ignore_index=True)

# ---------------------------------------------------------------- providers (SCD2 feed)
prov_dept = np.concatenate([np.repeat(np.arange(1, 11), 15)])  # 15 per department
providers = pd.DataFrame({
    "PROVIDER_ID": [f"DR{i:04d}" for i in range(1, N_PROVIDERS + 1)],
    "NPI": [str(1000000000 + i * 7919) for i in range(1, N_PROVIDERS + 1)],
    "PROVIDER_NAME": [f"Dr. {f} {l}" for f, l in zip(pick(FIRST, N_PROVIDERS), pick(LAST, N_PROVIDERS))],
    "DEPT_ID": prov_dept,
})
providers["SPECIALTY"] = providers.DEPT_ID.map(SPECIALTY)
providers["UPDATED_AT"] = pd.Timestamp("2024-12-01")
# planted: 10 non-emergency providers move to General Medicine on 2026-01-01
movers = providers[(providers.DEPT_ID != 7) & (providers.DEPT_ID != 6)].sample(10, random_state=SEED).copy()
movers["DEPT_ID"] = 6
movers["SPECIALTY"] = SPECIALTY[6]
movers["UPDATED_AT"] = pd.Timestamp("2026-01-01")
providers = pd.concat([providers, movers], ignore_index=True)

# ---------------------------------------------------------------- encounters
base_prov = providers[providers.UPDATED_AT == pd.Timestamp("2024-12-01")].reset_index(drop=True)
prov_idx = rng.integers(0, N_PROVIDERS, N_ENCOUNTERS)
admit = START + pd.to_timedelta(rng.integers(0, (END - START).days - 12, N_ENCOUNTERS), unit="D") \
    + pd.to_timedelta(rng.integers(0, 24 * 60, N_ENCOUNTERS), unit="m")
prov_id = base_prov.PROVIDER_ID.values[prov_idx]
dept = base_prov.DEPT_ID.values[prov_idx].copy()
# movers practice in General Medicine after the move date
mover_ids = set(movers.PROVIDER_ID)
moved = np.array([p in mover_ids for p in prov_id]) & (admit >= pd.Timestamp("2026-01-01"))
dept[moved] = 6

etype = np.where(dept == 7, "EMERGENCY",
                 np.where(dept == 9, pick(["INPATIENT", "OUTPATIENT"], N_ENCOUNTERS, [0.6, 0.4]),
                          pick(["INPATIENT", "OUTPATIENT"], N_ENCOUNTERS, [0.30, 0.70])))
inpatient = etype == "INPATIENT"
# inpatients concentrated in a sicker sub-population -> realistic readmission rates
pat = np.where(inpatient, rng.integers(1, 2201, N_ENCOUNTERS), rng.integers(1, N_PATIENTS + 1, N_ENCOUNTERS))
los = np.where(inpatient, np.clip(np.round(rng.gamma(2.0, 2.2, N_ENCOUNTERS)), 1, 21), 0).astype(int)
los = np.where(dept == 9, np.minimum(los, 4), los)
discharge = admit + pd.to_timedelta(los, unit="D") + pd.to_timedelta(np.where(inpatient, 0, rng.integers(30, 300, N_ENCOUNTERS)), unit="m")
adm_type = np.where(inpatient, pick(["EMERGENCY", "URGENT", "ELECTIVE"], N_ENCOUNTERS, [0.50, 0.30, 0.20]),
                    np.where(etype == "EMERGENCY", "EMERGENCY", "ELECTIVE"))
charge = np.where(inpatient, rng.normal(9000, 2500, N_ENCOUNTERS).clip(3000) + los * rng.normal(3200, 600, N_ENCOUNTERS),
                  np.where(etype == "EMERGENCY", rng.normal(2600, 900, N_ENCOUNTERS).clip(600),
                           rng.normal(650, 300, N_ENCOUNTERS).clip(120)))
dispo = np.where(inpatient, pick(["HOME", "HOME_HEALTH", "SNF", "TRANSFER", "EXPIRED"], N_ENCOUNTERS,
                                 [0.70, 0.14, 0.10, 0.045, 0.015]), "HOME")
encounters = pd.DataFrame({
    "ENCOUNTER_ID": [f"E{i:06d}" for i in range(1, N_ENCOUNTERS + 1)],
    "PATIENT_ID": [f"P{i:05d}" for i in pat],
    "PROVIDER_ID": prov_id,
    "DEPT_ID": dept,
    "ENCOUNTER_TYPE": etype,
    "ADMISSION_TYPE": adm_type,
    "ADMIT_TS": admit,
    "DISCHARGE_TS": discharge,
    "DISCHARGE_DISPOSITION": dispo,
    "TOTAL_CHARGE": np.round(charge, 2),
})
encounters["_LOADED_AT"] = encounters.DISCHARGE_TS.dt.normalize() + pd.Timedelta(days=1, hours=2)
# planted: 300 duplicate rows re-sent by the source
dups = encounters.sample(300, random_state=SEED).copy()
dups["_LOADED_AT"] = dups["_LOADED_AT"] + pd.Timedelta(days=3)
encounters_raw = pd.concat([encounters, dups], ignore_index=True)

# ---------------------------------------------------------------- diagnoses
codes_by_dept = {d: icd[icd.DEPT_ID == d].ICD10_CODE.tolist() for d in range(1, 11)}
all_codes = icd.ICD10_CODE.tolist()
dx_rows = []
n_dx = rng.choice([1, 2, 3], N_ENCOUNTERS, p=[0.45, 0.35, 0.20])
for eid, d, k in zip(encounters.ENCOUNTER_ID, encounters.DEPT_ID, n_dx):
    primary = rng.choice(codes_by_dept[d])
    others = list(rng.choice([c for c in all_codes if c != primary], k - 1, replace=False)) if k > 1 else []
    for seq, code in enumerate([primary] + others, start=1):
        dx_rows.append((eid, seq, code))
diagnoses = pd.DataFrame(dx_rows, columns=["ENCOUNTER_ID", "DX_SEQUENCE", "ICD10_CODE"])
null_idx = diagnoses.sample(frac=0.01, random_state=SEED).index
diagnoses.loc[null_idx, "ICD10_CODE"] = None   # planted nulls

# ---------------------------------------------------------------- claims
pat_payer = dict(zip(patients.PATIENT_ID[:N_PATIENTS], patients.PRIMARY_PAYER_ID[:N_PATIENTS]))
enc = encounters.copy()
missing = enc.sample(frac=0.005, random_state=SEED + 1).index  # planted: no claim
enc = enc.drop(missing)
n = len(enc)
payer = enc.PATIENT_ID.map(pat_payer).values
billed = enc.TOTAL_CHARGE.values
allowed_ratio = np.array([ALLOWED_RATIO[p] for p in payer]) * rng.normal(1, 0.05, n)
allowed = np.round(billed * allowed_ratio, 2)
denied = rng.random(n) < np.array([DENIAL_PROB[p] for p in payer]) * np.where(enc.ENCOUNTER_TYPE.values == "INPATIENT", 1.3, 1.0)
reason = np.where(denied, pick(denial_reasons.DENIAL_CODE.values, n, DENIAL_WEIGHTS), None)
pat_share = np.where(payer == 6, allowed, np.round(allowed * np.where(payer >= 3, rng.uniform(0.08, 0.2, n), rng.uniform(0.0, 0.05, n)), 2))
paid = np.where(denied, 0.0, np.round(allowed - pat_share, 2))
submitted = enc.DISCHARGE_TS.dt.normalize().values + pd.to_timedelta(rng.integers(1, 6, n), unit="D").values
paid_date = pd.Series(submitted) + pd.to_timedelta(rng.integers(12, 55, n), unit="D")
claims = pd.DataFrame({
    "CLAIM_ID": [f"C{i:07d}" for i in range(1, n + 1)],
    "CLAIM_VERSION": 1,
    "ENCOUNTER_ID": enc.ENCOUNTER_ID.values,
    "PAYER_ID": payer,
    "SUBMITTED_DATE": pd.to_datetime(submitted).date,
    "BILLED_AMOUNT": billed,
    "ALLOWED_AMOUNT": np.where(denied, 0.0, allowed),
    "PAID_AMOUNT": paid,
    "PATIENT_RESP_AMOUNT": np.where(denied, 0.0, pat_share),
    "CLAIM_STATUS": np.where(denied, "DENIED", "PAID"),
    "DENIAL_CODE": reason,
    "PAID_DATE": paid_date.where(~denied).dt.date.values,
})
claims["_LOADED_AT"] = pd.to_datetime(claims.SUBMITTED_DATE) + pd.Timedelta(hours=26)

# planted: ~8% resubmissions. Version 1 was denied (CO-16 / CO-197), version 2 is the final outcome.
resub = claims[claims.CLAIM_STATUS == "PAID"].sample(frac=0.08, random_state=SEED).copy()
v1 = resub.copy()
v1["ALLOWED_AMOUNT"] = 0.0
v1["PAID_AMOUNT"] = 0.0
v1["PATIENT_RESP_AMOUNT"] = 0.0
v1["CLAIM_STATUS"] = "DENIED"
v1["DENIAL_CODE"] = pick(["CO-16", "CO-197"], len(v1))
v1["PAID_DATE"] = None
claims.loc[resub.index, "CLAIM_VERSION"] = 2
claims.loc[resub.index, "SUBMITTED_DATE"] = (pd.to_datetime(resub.SUBMITTED_DATE) + pd.Timedelta(days=14)).dt.date
claims.loc[resub.index, "PAID_DATE"] = (pd.to_datetime(resub.PAID_DATE) + pd.Timedelta(days=14)).dt.date
claims.loc[resub.index, "_LOADED_AT"] = resub["_LOADED_AT"] + pd.Timedelta(days=14)
claims_raw = pd.concat([v1, claims], ignore_index=True)

# planted: 20 orphan claims
orph = claims.sample(20, random_state=SEED + 2).copy()
orph["CLAIM_ID"] = [f"C9{i:06d}" for i in range(1, 21)]
orph["ENCOUNTER_ID"] = [f"E9{i:05d}" for i in range(1, 21)]
claims_raw = pd.concat([claims_raw, orph], ignore_index=True)

# ---------------------------------------------------------------- legacy BI report
# The old BI tool's "Monthly Revenue Cycle Report": final claim version only, by
# service month (discharge) x department x payer. Gold must reproduce it exactly.
final = claims.merge(encounters[["ENCOUNTER_ID", "DEPT_ID", "DISCHARGE_TS"]], on="ENCOUNTER_ID")
final["REPORT_MONTH"] = final.DISCHARGE_TS.dt.to_period("M").dt.to_timestamp().dt.date
legacy = (final.merge(departments[["DEPT_ID", "DEPT_NAME"]], on="DEPT_ID")
               .merge(payers[["PAYER_ID", "PAYER_NAME"]], on="PAYER_ID")
               .groupby(["REPORT_MONTH", "DEPT_NAME", "PAYER_NAME"])
               .agg(CLAIM_COUNT=("CLAIM_ID", "count"),
                    BILLED_AMOUNT=("BILLED_AMOUNT", "sum"),
                    PAID_AMOUNT=("PAID_AMOUNT", "sum"),
                    DENIED_CLAIMS=("CLAIM_STATUS", lambda s: int((s == "DENIED").sum())))
               .reset_index())
legacy["BILLED_AMOUNT"] = legacy.BILLED_AMOUNT.round(2)
legacy["PAID_AMOUNT"] = legacy.PAID_AMOUNT.round(2)
legacy["DENIAL_RATE_PCT"] = (legacy.DENIED_CLAIMS / legacy.CLAIM_COUNT * 100).round(2)
legacy = legacy.rename(columns={"DEPT_NAME": "DEPARTMENT", "PAYER_NAME": "PAYER"})

TABLES = {
    "REF_DEPARTMENT": departments, "REF_PAYER": payers, "REF_ICD10": icd, "REF_DENIAL_REASON": denial_reasons,
    "RAW_PATIENTS": patients, "RAW_PROVIDERS": providers, "RAW_ENCOUNTERS": encounters_raw,
    "RAW_ENCOUNTER_DIAGNOSES": diagnoses, "RAW_CLAIMS": claims_raw,
    "LEGACY_MONTHLY_RCM_REPORT": legacy,
}


def write_snowflake():
    from snowflake.snowpark.context import get_active_session
    session = get_active_session()
    session.use_schema("CAREINSIGHT.BRONZE")
    for name, df in TABLES.items():
        out = df.copy()
        for c in out.columns:
            if pd.api.types.is_datetime64_any_dtype(out[c]):
                out[c] = out[c].dt.strftime("%Y-%m-%d %H:%M:%S")
            if out[c].dtype == object or pd.api.types.is_string_dtype(out[c]):
                # Bronze keeps dates as text, like a raw landing zone; Silver casts them.
                # Build a plain object column so missing values are real None (NULL), not NaN.
                out[c] = pd.Series([None if pd.isna(v) else str(v) for v in out[c].tolist()],
                                   index=out.index, dtype=object)
        session.write_pandas(out, name, auto_create_table=True, overwrite=True, quote_identifiers=False)
        print(f"{name:28s} {len(out):>7,} rows")


def write_local(folder):
    import os
    os.makedirs(folder, exist_ok=True)
    for name, df in TABLES.items():
        df.to_csv(os.path.join(folder, f"{name.lower()}.csv"), index=False)
        print(f"{name:28s} {len(df):>7,} rows")


if __name__ == "__main__" and len(sys.argv) > 2 and sys.argv[1] == "--local":
    write_local(sys.argv[2])
else:
    write_snowflake()
