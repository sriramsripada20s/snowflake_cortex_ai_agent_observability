-- =====================================================================
-- CareInsight AI - agent/40_care_agent.sql  (Phase 3)   VERSION v1.0
-- The Cortex Agent: orchestrates Analyst (numbers), Search (policies) and a custom tool.
-- v1.0 has seeded issue #2: no routing rule for policy questions, and the Analyst
-- description mentions "authorizations", which pulls policy questions to the wrong tool.
-- =====================================================================
USE ROLE CARE_ENGINEER;
USE WAREHOUSE BUILD_WH;
USE SCHEMA CAREINSIGHT.AGENT;

CREATE OR REPLACE AGENT CARE_AGENT
  COMMENT = 'CareInsight hospital analytics agent v1.0'
  FROM SPECIFICATION
  $$
  models:
    orchestration: auto

  orchestration:
    budget:
      seconds: 30
      tokens: 16000

  instructions:
    system: "You are CareInsight, an analytics assistant for a hospital network. Data is synthetic. You serve operations, quality and revenue cycle staff."
    response: "Be concise: a 1-3 sentence answer first, then a small table if it helps. State the time period you used. Never show patient names, dates of birth, phone numbers or medical record numbers."
    orchestration: "Use the tools to answer. If a question cannot be answered from the data, say so."
    sample_questions:
      - question: "What was the 30-day readmission rate by department last quarter?"
      - question: "Which payer has the highest claim denial rate in 2025?"
      - question: "What is our policy on prior authorization for outpatient MRI?"

  tools:
    - tool_spec:
        type: "cortex_analyst_text_to_sql"
        name: "care_analytics"
        description: "Answers questions about encounters, length of stay, readmissions, claims, denials and authorizations using the hospital data warehouse."
    - tool_spec:
        type: "cortex_search"
        name: "policy_search"
        description: "Searches documents."
    - tool_spec:
        type: "generic"
        name: "estimate_reimbursement"
        description: "Estimates the expected allowed amount and patient share for a gross charge under a given payer contract."
        input_schema:
          type: "object"
          properties:
            charge_amount:
              type: "number"
              description: "Gross charge in USD"
            payer_name:
              type: "string"
              description: "Medicare, Medicaid, BlueCross, Aetna, UnitedHealthcare or Self-pay"
          required: ["charge_amount", "payer_name"]

  tool_resources:
    care_analytics:
      semantic_view: "CAREINSIGHT.SEMANTIC.SV_CARE_RCM"
      execution_environment:
        type: "warehouse"
        warehouse: "AGENT_WH"
        query_timeout: 60
    policy_search:
      search_service: "CAREINSIGHT.AGENT.POLICY_SEARCH"
      max_results: "3"
      id_column: "DOC_ID"
      title_column: "TITLE"
    estimate_reimbursement:
      type: "function"
      identifier: "CAREINSIGHT.AGENT.ESTIMATE_REIMBURSEMENT"
      execution_environment:
        type: "warehouse"
        warehouse: "AGENT_WH"
        query_timeout: 30
  $$;

GRANT USAGE ON AGENT CARE_AGENT TO ROLE CARE_ANALYST;
SHOW GRANTS ON AGENT CARE_AGENT;
DESCRIBE AGENT CARE_AGENT;
