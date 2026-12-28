<!-- Generated deterministically by Weaver V2 (`weaver registry generate --v2`). DO NOT HAND-EDIT. -->
# Run Summary: synthetic-base (`20261227T120000Z`)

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

## Snapshot

- **Checked At**: `2026-12-27T12:00:00Z`
- **FSM State**: `PROMOTED`
- **Previous Run**: `20261220T120000Z`
- **Items**: 4
- **Records**: 4
- **Resolved Sources/Records**: 4
- **Coverage Gaps**: 0

## Item Highlights

- **`baseline-pinned-bundle-schema`** — Pinned V3 bundle manifest schema remains stable (`baseline`) [baseline] [decision: `none`] [severity: `none`]: Pinned external semantics contract v3.0.0 confirms exact three-role bundle sealing without publication_revision inside manifest.json.
- **`changed-render-determinism-spec`** — Spec authority v1.1.0 mandates double-render SHA-256 parity (`changed`) [changed] [decision: `contract-update`] [severity: `high`]: Primary release SPEC-1.1.0 adds mandatory double-render SHA-256 byte equality checks and strict pre/post-render redaction scanning.
- **`lead-draft-cadence-notice`** — Discovery feed notes upcoming v1.2 schedule cadence proposal (`changed`) [lead] [decision: `note`] [severity: `note`]: Unverified discovery announcement references a future cadence revision; retained strictly as a lead pending primary release confirmation.
- **`trend-deterministic-sealing-adoption`** — Independent working groups converge on deterministic bundle sealing (`trend`) [changed] [decision: `note`] [severity: `note`]: Two independent primary origins progressed from baseline manifest structure (v1.0.0) to full double-render deterministic verification (v1.1.0).

## Coverage Gaps

_No coverage gaps recorded._

## Telemetry & Semconv Summary

- **Registry Schema URL**: `https://github.com/fatb4f/monitor/schemas/0.1.0`
- **Registered V2 Spans**: 5 (`monitor.bundle.seal`, `monitor.gate.evaluate`, `monitor.report.render`, `monitor.run.stage`, `monitor.source.acquire`)
- **Registered V2 Metrics**: 1 (`factory.monitoring.observations`)
- **Emitted Spans**: 5 (`monitor.run.stage`, `monitor.source.acquire`, `monitor.report.render`, `monitor.gate.evaluate`, `monitor.bundle.seal`)
- **Redaction Clean**: `true`