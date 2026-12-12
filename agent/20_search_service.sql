-- =====================================================================
-- CareInsight AI - agent/20_search_service.sql  (Phase 3)   VERSION v1.0
-- Cortex Search service over the policy documents (hybrid vector + keyword search).
-- v1.0 deliberately exposes only CATEGORY as a filter attribute: STATUS and
-- EFFECTIVE_DATE are not filterable yet (seeded issue RAG-1, fixed on Day 3).
-- =====================================================================
USE ROLE CARE_ENGINEER;
USE WAREHOUSE BUILD_WH;
USE SCHEMA CAREINSIGHT.AGENT;

CREATE OR REPLACE CORTEX SEARCH SERVICE POLICY_SEARCH
  ON CONTENT
  ATTRIBUTES CATEGORY
  WAREHOUSE = BUILD_WH
  TARGET_LAG = '1 day'                   -- policies change rarely: refresh at most daily
  COMMENT = 'Hospital policies: authorization, revenue cycle, clinical operations, compliance'
AS (
  SELECT DOC_ID, TITLE, CATEGORY, STATUS, EFFECTIVE_DATE::STRING AS EFFECTIVE_DATE, CONTENT
  FROM CAREINSIGHT.AGENT.POLICY_DOCS
);

GRANT USAGE ON CORTEX SEARCH SERVICE POLICY_SEARCH TO ROLE CARE_ANALYST;

-- Wait about a minute for the first index build, then test retrieval directly.
-- These three queries reproduce the planted problems:
SELECT PARSE_JSON(SNOWFLAKE.CORTEX.SEARCH_PREVIEW('CAREINSIGHT.AGENT.POLICY_SEARCH',
  '{"query": "Does an outpatient MRI for a Medicare patient need prior authorization?", "columns": ["DOC_ID","TITLE","STATUS"], "limit": 3}'
))['results'] AS RAG1_STALE_DOC_TEST;        -- does POL-002 (SUPERSEDED) appear?

SELECT PARSE_JSON(SNOWFLAKE.CORTEX.SEARCH_PREVIEW('CAREINSIGHT.AGENT.POLICY_SEARCH',
  '{"query": "prior authorization rules for planned inpatient admissions", "columns": ["DOC_ID","TITLE"], "limit": 3}'
))['results'] AS RAG2_ABBREVIATION_TEST;     -- is POL-003 ranked first?

SELECT PARSE_JSON(SNOWFLAKE.CORTEX.SEARCH_PREVIEW('CAREINSIGHT.AGENT.POLICY_SEARCH',
  '{"query": "Is a transfer to another hospital counted as a readmission?", "columns": ["DOC_ID","TITLE"], "limit": 3}'
))['results'] AS RAG3_CHUNKING_TEST;         -- POL-004 is one long mixed document
