# Monitoring navigation and inventory procedure

Read root `AGENTS.md`, `monitoring/contract.cue`, `contracts/architecture/monitoring-catalog.cue`,
`monitoring.cue`, `registry.cue`, and `monitoring/consolidation.md` first.
The catalog owns navigation and reconciliation constraints. Read the selected
task's narrow semantic authority and procedure before acquiring or interpreting
monitor evidence; this directory does not replace those authorities.
The colocated `contract.cue` is a delegating project entrypoint; the narrower
architecture schema remains the catalog authority.

## Gemini Scheduled Task DAG

Scheduled upstream-monitor executions traverse the strict authority-before-procedure DAG:

`Gemini task -> monitoring/AGENTS.md -> contract/* -> AGENTS.md`

* Normative DAG schema & concrete stages (`N0`..`N7`):
  `contracts/architecture/scheduled-task-dag.cue` (`#ScheduledTaskDAG`, `upstreamMonitorDAG`)
* Closed-loop control architecture, Macro FSM, fail-closed interlocks (`I1`..`I7`),
  and out-of-Git runtime anti-windup ledger (`$XDG_STATE_HOME/monitor/runtime-ledger/<task_id>.json`):
  [control-theory-blueprint.md](control-theory-blueprint.md) and
  `contracts/workers/upstream-monitor/plant_fsm.cue`

Every scheduled run resolves its task here (`N1`), reads and vets its narrow CUE
contracts under `contracts/*` before procedure or upstream acquisition (`N2`),
follows the subordinate unit `AGENTS.md` procedure (`N3`), normalizes and vets
evidence (`N4`), renders deterministic Markdown via Weaver V2 + MiniJinja (`N5`),
seals and verifies the run bundle before advancing `latest.json` (`N6`), and
releases its out-of-Git runtime lease on terminal handoff (`N7`).

Edit CUE instances, then run `python3 scripts/project_monitoring_catalog.py`.
Do not edit generated `README.md` or `catalog.json` by hand. Validate with
`python3 scripts/project_monitoring_catalog.py --check` and
`python3 monitoring/tests/check_catalog.py` using the repository CUE version.

Keep private account inventories and native operation receipts outside Git.
Coverage, execution observations and lifecycle proposals must retain their
explicit status. No catalog operation executes a task, writes a Space, changes
access, enables an automation or deletes source history.

For every OSS review, follow [the intake procedure](../oss-landscapes/AGENTS.md#monitoring-integration).
The selected profile consumes one registration per scope under `oss-landscapes/`
in this directory. Its generated `schedule.json` is checked by the catalog
projector. Run `python3 monitoring/tests/check_landscapes.py` for intake,
dispatcher binding, projection drift and run coverage tests.

For Montréal maker leaf work, use the [Monitoring pinned worktree
profile](worktree.cue) and [local validation
procedure](montreal-maker-resources/AGENTS.md#local-development). The sparse
profile is qualified for this leaf and not for the cross-domain catalog
projector. Use a full checkout for catalog, registry, shared contracts or CI.

For the Wave-1 custom NLP signal and engineering monitoring pipeline
(`monitoring/nlp/` -> `monitoring/results/nlp-pipeline/` ->
`projects/engineering-pocs/candidates/`), read [monitoring/nlp/AGENTS.md](nlp/AGENTS.md)
and `contracts/architecture/nlp-monitoring.cue`. Validate with
`cue vet -c ./monitoring/nlp`, `python3 python-stack/project_to_toml.py check monitoring/nlp`,
and `python3 -m unittest monitoring.tests.test_nlp_pipeline`.
