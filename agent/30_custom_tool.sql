-- =====================================================================
-- CareInsight AI - agent/30_custom_tool.sql  (Phase 3)
-- A custom tool the agent can call: estimates reimbursement for a charge by payer,
-- using the network's contract rates. Deterministic, so it's easy to test.
-- =====================================================================
USE ROLE CARE_ENGINEER;
USE WAREHOUSE BUILD_WH;
USE SCHEMA CAREINSIGHT.AGENT;

CREATE OR REPLACE FUNCTION ESTIMATE_REIMBURSEMENT(CHARGE_AMOUNT FLOAT, PAYER_NAME STRING)
RETURNS STRING
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
HANDLER = 'run'
COMMENT = 'Estimate allowed amount and typical patient share for a gross charge, by payer contract'
AS
$$
CONTRACTS = {
    "medicare":         (0.38, (0.00, 0.05)),
    "medicaid":         (0.32, (0.00, 0.05)),
    "bluecross":        (0.58, (0.08, 0.20)),
    "aetna":            (0.55, (0.08, 0.20)),
    "unitedhealthcare": (0.56, (0.08, 0.20)),
    "self-pay":         (0.30, (1.00, 1.00)),
}

def run(charge_amount, payer_name):
    if charge_amount is None or charge_amount <= 0:
        return "Please provide a positive charge amount in USD."
    key = (payer_name or "").strip().lower().replace(" ", "")
    key = "self-pay" if key in ("selfpay", "self-pay", "uninsured") else key
    if key not in CONTRACTS:
        return f"Unknown payer '{payer_name}'. Valid payers: Medicare, Medicaid, BlueCross, Aetna, UnitedHealthcare, Self-pay."
    ratio, (lo, hi) = CONTRACTS[key]
    allowed = round(charge_amount * ratio, 2)
    return (f"For a gross charge of {charge_amount:,.2f} USD with {payer_name}: expected allowed amount "
            f"{allowed:,.2f} USD ({ratio:.0%} of charges). Typical patient share {lo:.0%}-{hi:.0%} of allowed "
            f"({allowed*lo:,.2f}-{allowed*hi:,.2f} USD). Estimate only, based on network contract rates.")
$$;

GRANT USAGE ON FUNCTION ESTIMATE_REIMBURSEMENT(FLOAT, STRING) TO ROLE CARE_ANALYST;

SELECT ESTIMATE_REIMBURSEMENT(12000, 'Aetna') AS TEST;   -- allowed 6,600.00 USD
