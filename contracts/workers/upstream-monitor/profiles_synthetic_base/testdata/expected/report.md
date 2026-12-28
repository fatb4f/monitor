<!-- Generated deterministically by Weaver V2 (`weaver registry generate --v2`). DO NOT HAND-EDIT. -->
# Upstream Monitor Report: synthetic-base (`20261227T120000Z`)

## Provenance

| Field | Value |
| --- | --- |
| `profile_id` | `synthetic-base` |
| `run_id` | `20261227T120000Z` |
| `authority_revision` | `1111111111111111111111111111111111111111` |
| `terminal_state` | `terminal_success` |
| `qualification_state` | `executable_validated` |
| `semconv_schema_url` | `https://github.com/fatb4f/monitor/schemas/0.1.0` |
| `evidence_sha256` | `26b486e0bda85862f61bd9b6e744ca5916964ee2177ea544b9e140116e8d050e` |
| `redaction_clean` | `true` |

## Run Identity & Authority

- **Profile ID**: `synthetic-base`
- **Task**: `projects.synthetic-monitor-template.upstream-monitor`
- **Publication Root**: `projects/synthetic-monitor-template/upstream-monitor`
- **Focus**: Zero-network canonical reference profile exercising Macro FSM, Weaver V2 MiniJinja rendering, V3 bundle sealing, and fail-closed redaction invariants
- **Contract API Version**: `factory.upstream-monitor.synthetic-base/v1`
- **Contract Kind**: `SyntheticBaseUpstreamMonitorProfile`
- **Checked At**: `2026-12-27T12:00:00Z`
- **Subject Revision**: `2222222222222222222222222222222222222222`
- **Previous Run**: `20261220T120000Z`
- **FSM State**: `PROMOTED`
- **Counts**: 4 items, 4 records, 4 resolved, 0 coverage gaps

## Admitted Items

| ID | Title | Stream | Disposition | Decision | Severity | Summary |
| --- | --- | --- | --- | --- | --- | --- |
| `baseline-pinned-bundle-schema` | Pinned V3 bundle manifest schema remains stable | baseline | baseline | none | none | Pinned external semantics contract v3.0.0 confirms exact three-role bundle sealing without publication_revision inside manifest.json. |
| `changed-render-determinism-spec` | Spec authority v1.1.0 mandates double-render SHA-256 parity | changed | changed | contract-update | high | Primary release SPEC-1.1.0 adds mandatory double-render SHA-256 byte equality checks and strict pre/post-render redaction scanning. |
| `lead-draft-cadence-notice` | Discovery feed notes upcoming v1.2 schedule cadence proposal | changed | lead | note | note | Unverified discovery announcement references a future cadence revision; retained strictly as a lead pending primary release confirmation. |
| `trend-deterministic-sealing-adoption` | Independent working groups converge on deterministic bundle sealing | trend | changed | note | note | Two independent primary origins progressed from baseline manifest structure (v1.0.0) to full double-render deterministic verification (v1.1.0). |

## Evidence Records

| ID | Source | Channel | Origin | Record | Revision | Source Date | Selector | URL |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `pinned-v1` | `pinned-schema` | `contract` | `schema-consortium` | SCHEMA-V3 | `v3.0.0` | `2026-11-05` | RunBundleManifestV3 non-self-referential seal invariant | https://schema.synthetic.example/v1/contract#bundle-v3 |
| `signal-lead` | `signal-feed` | `announcements` | `community-digest` | ANN-2026-12-26 | `2026-12-26` | `2026-12-26` | Draft v1.2 cadence proposal notice | https://signals.synthetic.example/announcements/2026-12-26 |
| `spec-v1` | `spec-authority` | `releases` | `working-group-alpha` | SPEC-1.0.0 | `v1.0.0` | `2026-10-15` | Section 2.1 baseline deterministic bundle contract | https://spec.synthetic.example/releases/v1.0.0 |
| `spec-v2` | `spec-authority` | `releases` | `working-group-beta` | SPEC-1.1.0 | `v1.1.0` | `2026-12-20` | Section 4.3 Weaver V2 MiniJinja double-render requirement | https://spec.synthetic.example/releases/v1.1.0 |

## Coverage Gaps

_No coverage gaps recorded._

## Telemetry & Semconv Conformance

- **Resolved Registry Schema URL**: `https://github.com/fatb4f/monitor/schemas/0.1.0`
- **Execution Surface**: `cli`
- **Conversation ID**: `conv-synthetic-base-20261227T120000Z`
- **Prompt Digest (SHA-256)**: `0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef`
- **Redaction Clean**: `true`
- **Emitted Spans**: `monitor.run.stage`, `monitor.source.acquire`, `monitor.report.render`, `monitor.gate.evaluate`, `monitor.bundle.seal`

### Registered V2 Spans (`https://github.com/fatb4f/monitor/schemas/0.1.0`)

| Span Type | Kind | Stability | Required Attributes | Emitted |
| --- | --- | --- | --- | --- |
| `monitor.bundle.seal` | `internal` | `development` | `monitor.authority_revision`, `monitor.profile_id`, `monitor.publication_revision`, `monitor.qualification_state`, `monitor.run_id`, `monitor.terminal_state` | `yes` |
| `monitor.gate.evaluate` | `internal` | `development` | `monitor.gate.admitted`, `monitor.gate.name`, `monitor.profile_id`, `monitor.redaction.clean`, `monitor.run_id` | `yes` |
| `monitor.report.render` | `internal` | `development` | `monitor.authority_revision`, `monitor.profile_id`, `monitor.redaction.clean`, `monitor.run_id` | `yes` |
| `monitor.run.stage` | `internal` | `development` | `monitor.authority_revision`, `monitor.dag.node`, `monitor.fsm.state`, `monitor.profile_id`, `monitor.run_id` | `yes` |
| `monitor.source.acquire` | `internal` | `development` | `monitor.authority_revision`, `monitor.coverage.gap_count`, `monitor.coverage.resolved_count`, `monitor.profile_id`, `monitor.run_id` | `yes` |

### Registered V2 Metrics (`https://github.com/fatb4f/monitor/schemas/0.1.0`)

| Metric Name | Instrument | Unit | Stability | Required Attributes |
| --- | --- | --- | --- | --- |
| `factory.monitoring.observations` | `counter` | `{observation}` | `development` | `factory.monitoring.kind` |

