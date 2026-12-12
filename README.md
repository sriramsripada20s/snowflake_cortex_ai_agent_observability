# CareInsight AI

A healthcare analytics agent on Snowflake. Hospital staff ask questions through Claude (MCP); a Cortex Agent
answers from a governed semantic layer over a Bronze → Silver → Gold star schema, with AI observability,
evaluation, cost control and a feedback-to-fix loop. **All data is synthetic. No real PHI.**


## Repository
| Path | What |
|---|---|
| `docs/PROJECT_BLUEPRINT.md` | Phase-by-phase plan: concepts, build steps, checks, interview lines |
| `docs/DAY1_RUNBOOK.md` | Step-by-step for today |
| `docs/SEEDED_ISSUES.md` | Bugs planted on purpose for the feedback loop |
| `data/generate_data.py` | Synthetic data generator (runs in a Snowflake Notebook) |
| `sql/00_setup` | Roles, warehouses, resource monitor, schemas |
| `sql/20_silver`, `sql/30_gold` | Cleaning, SCD Type 2, star schema, business views |
| `sql/40_quality` | Data tests + legacy BI reconciliation |
| `semantic/sv_care_rcm.sql` | Semantic view v1.0 (8 governed metrics) |
| `evals/analyst_smoke_questions.md` | 19 questions with reference answers and ground-truth SQL |

## Data model (Gold)
Facts: `FCT_ENCOUNTER` (one row per visit), `FCT_CLAIM` (one row per claim, final version).
Dimensions: date, patient, provider (SCD2), department, payer, diagnosis. Bridge: encounter ↔ diagnosis.
Views: `GV_MONTHLY_RCM` (replaces legacy report), `GV_READMISSIONS`, `GV_DEPARTMENT_DAILY`.

## Roadmap
- Purchasing domain (supply POs, suppliers) as a second semantic view
- Scheduled feedback-to-issue workflow
- Monitoring mart materialised by a task
