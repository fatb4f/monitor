# Synthetic Monitor Template — Production Clone Guide

`projects/synthetic-monitor-template/` paired with
`contracts/workers/upstream-monitor/profiles_synthetic_base/` is the canonical,
zero-network reference implementation of a closed-loop Gemini upstream monitor
in `fatb4f/monitor`.

It exercises the complete control surface offline using RFC 2606 `*.example`
identifiers — Macro FSM (`plant_fsm.cue`), Weaver V2 + MiniJinja deterministic
rendering (`scripts/render_run_bundle.py`), V3 run-bundle sealing
(`scripts/verify_run_bundle.py`), out-of-Git runtime anti-windup
(`#RuntimeAntiWindupState`), normalized result integrity (`monitoring/results`),
and gated POC handoff (`contracts/projects/engineering-pocs/handoff.cue`) —
without polluting the production catalog in `monitoring.cue` or `registry.cue`.

## 5-Step Production Clone Guide

Follow these five steps to instantiate a new production monitor `<my-monitor>`
(profile package `profiles_<my_monitor>`, unit directory `projects/<my-monitor>/`):

### Step 1 — Clone & Specialize the Normative CUE Profile Package

1. Copy `contracts/workers/upstream-monitor/profiles_synthetic_base/` to
   `contracts/workers/upstream-monitor/profiles_<my_monitor>/`.
2. Rename `package syntheticbase` to `package <mymonitor>` across all `.cue` files.
3. In `contract.cue`, update:
   - `profile.id` (`"<my-monitor>"`), `profile.task` (`"projects.<my-monitor>.upstream-monitor"`),
     `profile.authority`, `profile.agent`, `profile.publication` (`"projects/<my-monitor>/upstream-monitor"`),
     and `profile.focus`.
   - `publicContract.apiVersion` and `publicContract.kind`.
   - Domain-specific URL constraints (replace `#ExampleURL` with your domain's allowed HTTPS URL pattern) and any domain-specific `#Record` / `#Item` fields while keeping `#RunEvidence`, `#Manifest`, `#Pointer`, `#SealedRun`, `plantState: core.#PlantState`, and `telemetry: core.#RunTelemetryReceipt` intact.
4. In `sources.cue`, replace the RFC 2606 `*.example` sources/channels with your
   real source-qualified `(source, channel)` pairs, explicitly classifying each
   channel as `"primary"`, `"discovery"`, or `"pinned_external_semantics"`.
5. In `publication.cue`, update `publicationPlan.root`, `bundle.directoryPattern`,
   `bundle.manifest.profile_id`, and `latestPointer.path` to point at
   `projects/<my-monitor>/upstream-monitor`. Keep strict write order and
   hash-cycle freedom (`manifest.json` omits `publication_revision`; `latest.json`
   requires `publication_revision != authority_revision`).

### Step 2 — Clone & Adapt the Unit Execution Procedure

1. Copy `projects/synthetic-monitor-template/.agents/AGENTS.md` to
   `projects/<my-monitor>/.agents/AGENTS.md`.
2. Replace `profiles_synthetic_base` and `projects/synthetic-monitor-template`
   paths with `profiles_<my_monitor>` and `projects/<my-monitor>`.
3. Document domain-specific acquisition, comparison, and coverage-gap rules
   under stage `N3`, preserving the strict `N0..N7` Gemini Scheduled Task DAG
   (`Gemini task -> monitoring/AGENTS.md -> contract/* -> AGENTS.md`) and
   authority-before-evidence ordering (`I1`).

### Step 3 — Build Deterministic Fixtures & Verify Weaver V2 Rendering + Sealing

1. Under `contracts/workers/upstream-monitor/profiles_<my_monitor>/testdata/`,
   author offline fixtures covering:
   - Happy-path `#RunEvidence` (`PROMOTED`, `terminal_success`) and blocked
     acquisition (`HELD`, `coverage_gap`, empty `items` + material coverage gap).
   - Valid `#RuntimeAntiWindupState` fixture (`committedToGit: false`).
2. Generate `testdata/expected/{report.md,summary.md}` strictly through Weaver V2
   MiniJinja (never hand-edit):
   ```bash
   python3 scripts/render_run_bundle.py \
     --profile-pkg ./contracts/workers/upstream-monitor/profiles_<my_monitor> \
     --evidence contracts/workers/upstream-monitor/profiles_<my_monitor>/testdata/<run>.json \
     --render-context-def '#RenderContext' \
     --out-dir contracts/workers/upstream-monitor/profiles_<my_monitor>/testdata/expected
   ```
3. Seal exact `git hash-object` blob SHAs into `testdata/<manifest>.json` (no
   `publication_revision`), create `testdata/<latest>.json` with
   `publication_revision != authority_revision`, and verify end-to-end with
   `python3 scripts/verify_run_bundle.py`.
4. If your monitor feeds `monitoring/results/` (G8) or
   `projects/engineering-pocs/candidates/` (G9), add matching fixtures and vet
   them against `./monitoring/results` (`#Run`) and
   `./contracts/projects/engineering-pocs:engineeringpocs` (`#POCHandoffBundle`,
   `#PrototypeReadyPromotionGate`).

### Step 4 — Register the Production Leaf in Normative Catalog & Scheduler

1. Add the unit and task entries to `registry.cue` (with
   `scheduledNotification: onNoChange: "suppress"`) and register the leaf in
   `monitoring.cue`.
2. Regenerate derived catalog projections — **never hand-edit**
   `monitoring/README.md` or `monitoring/catalog.json`:
   ```bash
   python3 scripts/project_monitoring_catalog.py
   python3 scripts/project_monitoring_catalog.py --check
   python3 monitoring/tests/check_catalog.py
   ```
3. Verify `cue vet -c ./contracts/architecture` passes with your new registration.

### Step 5 — Qualify & Activate Scheduled Execution

1. Format and vet all CUE packages and run the full standalone qualification gate:
   ```bash
   cue fmt contracts/workers/upstream-monitor/profiles_<my_monitor>/*.cue
   bash scripts/validate.sh
   ```
2. Verify Weaver V2 semconv parity (`python3 scripts/render_run_bundle.py --check-semconv-gen`)
   and workspace policy (`agy-admin policy check --workspace .`).
3. Ensure the runtime anti-windup ledger path
   `$XDG_STATE_HOME/monitor/runtime-ledger/projects.<my-monitor>.upstream-monitor.json`
   stays strictly outside Git, keep OTLP telemetry export separated from any
   `weaver registry live-check` listener, and enable the task in `registry.cue`
   only after its first sealed baseline run passes all gates (`G0..G11`).
