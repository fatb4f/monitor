# Systems Engineering & Closed-Loop Control Theory Blueprint (`monitor`)

**Baseline:** `github.com/fatb4f/monitor` (CUE `v0.19.0` pinned `cue-lang/cue@master` via `scripts/cue_pin.env` / `scripts/install_cue_master.sh` with a deliberate `cue.mod/module.cue` `v0.19.0` canary ratchet; decoupled `agy-admin-golang` embedded CUE `v0.18.1` JSON boundary and `.agents/agy-admin.cue`; OpenTelemetry Weaver `v0.30.0` V2 + MiniJinja)
**Parent Architecture:** Extends `agy-admin`'s build-time/runtime closed-loop control model (`agy-admin/control-theory-blueprint.md`) to standalone upstream monitoring, world-event ingestion, normalized result publication, and gated POC handoff.
**Normative CUE Authorities:**
- Scheduled Task DAG: `contracts/architecture/scheduled-task-dag.cue` (`#ScheduledTaskDAG`, `upstreamMonitorDAG`)
- Shared Worker Core & Macro FSM: `contracts/workers/upstream-monitor/contract.cue` (`GeminiActuator`, `ChatGPTActuator`, `#RunBundleManifestV3`, `#LatestRunPointer`), `contracts/workers/upstream-monitor/plant_fsm.cue` (`#PlantState`, `#AllowedFSMTransitions`, `#ControlInvariants`, `#RunTelemetryReceipt`, `#GateVerdictSummary`, `#RuntimeAntiWindupState`)
- Catalog & Navigation: `contracts/architecture/monitoring-catalog.cue`, `monitoring.cue`, `registry.cue`
- Downstream Epistemic & POC Gates: `monitoring/results/contract.cue`, `contracts/projects/engineering-pocs/{contract.cue,handoff.cue}`
- Semantic Conventions: `semconv/model/{manifest.yaml,monitor.yaml}` -> `cue.mod/gen/otel_semconv/semconv_gen.cue`

---

## 1. Two-Timescale Cascade Control Architecture

`monitor` operates as a **hierarchical two-timescale cascade control system** separating fast per-run actuation from slow cross-run schema governance and calibration:

* **Outer Loop (Slow Timescale — Cross-Run Calibration & Governance):** Compiles Weaver V2 semantic conventions into `cue.mod/gen/otel_semconv/semconv_gen.cue`, reconciles `monitoring.cue` / `registry.cue` / `monitoring/catalog.json`, monitors cross-run `coverageGaps` drift and circuit-breaker openings, maintains source/profile CUE contracts, and gates human-reviewed PR merges and `engineering-pocs` promotion (`#PrototypeReadyPromotionGate`).
* **Inner Loop (Fast Timescale — Single Scheduled Run):** Executes one bounded monitoring cycle (`N0..N7` traversing `Gemini task -> monitoring/AGENTS.md -> contract/* -> AGENTS.md`) across the 10-state Macro FSM under fail-closed CUE, Weaver V2, and `agy-admin` safety interlocks.

```mermaid
flowchart LR
    subgraph Outer["Outer Loop (Slow: Calibration & Governance)"]
        OuterRef["Outer Setpoint r_out<br/>semconv/model, contracts/*,<br/>registry.cue, monitoring.cue"]
        OuterCal["Outer Calibration & Governance<br/>weaver check/generate, catalog sync,<br/>gap trend audit, human POC promote"]
        OuterRef --> InnerRef
        OuterCal --> OuterRef
    end

    subgraph Inner["Inner Loop (Fast: Single Scheduled Run N0..N7)"]
        InnerRef["Inner Reference r_in(t)<br/>profile CUE + plant_fsm.cue +<br/>.agents/agy-admin.cue + TreePolicy"]
        Comp["Error Comparator e(t)<br/>cue vet -c, agy-admin guard,<br/>verify_run_bundle.py"]
        Ctrl["Controller C<br/>Constrained Gemini Actuator +<br/>agy-admin hooks/guards + CUE lattice"]
        Act["Actuator A<br/>agy CLI / Desktop Schedule,<br/>read-only fetch, Weaver V2 MiniJinja,<br/>git worktree & bundle publisher"]
        Plant["Controlled Plant P<br/>runs/&lt;run_id&gt;/, latest.json,<br/>monitoring/results/, PRs"]
        Dist["Disturbances d(t)<br/>Outages, 429 rate limits, DOM drift,<br/>CAS races, prompt injection, leaks"]
        Sens["Sensors y(t)<br/>OTel monitor.* spans, stream-json NDJSON,<br/>Git blob SHA-1, SHA-256 digests"]
        Obs["Observer / Estimator H<br/>Weaver V2 check &amp; live-check,<br/>artifact_integrity, GitHub checks"]

        InnerRef --> Comp
        Comp --> Ctrl
        Ctrl --> Act
        Act --> Plant
        Dist --> Plant
        Plant --> Sens
        Sens --> Obs
        Obs --> Comp
    end

    Obs --> OuterCal
```

---

## 2. Control-Element Mapping (`r(t)`, `e(t)`, `C`, `A`, `P`, `H`, `d(t)`)

| Control Element | Symbol | Concrete Realization in `monitor` + `agy-admin` | Primary Mechanism |
| --- | --- | --- | --- |
| **Reference / Setpoint** | $r(t)$ | **Inner:** `contracts/workers/upstream-monitor/{contract,plant_fsm}.cue` $\sqcap$ `profiles_<p>/*.cue` $\sqcap$ `monitoring/results/contract.cue` $\sqcap$ `.agents/agy-admin.cue` $\sqcap$ Monitor `#TreePolicy` $\sqcap$ `#CheckGatePolicy`. **Outer:** `contracts/architecture/{monitoring-catalog,scheduled-task-dag,nlp-monitoring}.cue`, `monitoring.cue`, `registry.cue`, `semconv/model/{manifest,monitor}.yaml`, `contracts/projects/engineering-pocs/handoff.cue`. | Declares admissible run evidence, monotonic DAG ordering, allowed FSM transitions, epistemic boundaries, and redaction policy via closed CUE `v0.19.0` lattices (pinned `cue-lang/cue@master`, deliberate `v0.19.0` canary ratchet; decoupled from `agy-admin-golang` embedded CUE `v0.18.1` across the JSON policy boundary, with `.agents/agy-admin.cue` kept `v0.18.1`-compatible). |
| **Error Signal** | $e(t) = r(t) - \hat{y}(t)$ | CUE lattice bottom (`_\|_`); `agy-admin guard {seed,span,implementation,merge}` violations/holds/rejections; Weaver `check` / `live-check` diagnostics; double-render SHA-256 mismatch; Git blob SHA-1 or pointer parity failure; outer-loop `coverageGaps` accumulation or catalog drift. | Quantifies every structural, cryptographic, telemetry, and epistemic deviation before any side effect or promotion occurs. |
| **Controller** | $C$ | **Inner:** `cue vet -c`, `agy-admin hook {pre-invocation,pre-subagent,pre-read,pre-command,stop}`, `agy-admin guard {seed,span,implementation,merge}`, `scripts/render_run_bundle.py`, `scripts/verify_run_bundle.py`, Gemini actuator constrained by CUE (`GeminiActuator`). **Outer:** `bash scripts/validate.sh`, `scripts/project_monitoring_catalog.py --check`, GitHub branch protection, and human reviewer admission (`#PrototypeReadyPromotionGate`). | Maps error signals into deterministic allow / hold / recover / abort decisions with zero silent fallback. |
| **Actuator** | $A$ | Gemini scheduled task (`agy -p --output-format stream-json` or Desktop `builtin:schedule`), bounded read-only upstream fetchers, Weaver V2 + MiniJinja deterministic bundle renderer, isolated `git` worktree & `gh` PR operations, write-once run bundle publisher, and atomic `latest.json` advancer. | Applies bounded mutations strictly in causal write order after pre-flight controller admission. |
| **Controlled Plant** | $P$ | Isolated worker Git worktrees, immutable run directories (`runs/<run_id>/{report.md,summary.md,evidence.json,manifest.json}`), profile `latest.json` pointers, normalized `monitoring/results/<target>/` indexes, `projects/engineering-pocs/candidates/` (state `proposed`), GitHub PRs/checks, and out-of-Git local runtime anti-windup ledgers. | Persistent observable state whose transitions are governed by the Macro FSM and verified before promotion. |
| **Sensors & Observer** | $H$ | OTel/Weaver V2 spans (`monitor.run.stage`, `monitor.source.acquire`, `monitor.report.render`, `monitor.bundle.seal`, `monitor.gate.evaluate`, plus `agy.*` / `gen_ai.*`), `factory.monitoring.observations` metric, `stream-json` NDJSON (`prompt_digest` SHA-256 only), `weaver registry check/generate/live-check`, Git blob SHA-1 + SHA-256 verification (`verify_run_bundle.py`, `artifact_integrity.py`), and GitHub REST/GraphQL/`gh` check snapshots. | Reconstructs full plant state without leaking secrets or creating telemetry feedback loops. |
| **Disturbances** | $d(t)$ | Upstream HTTP 5xx/timeouts, API 429 rate limits, upstream DOM/schema drift, concurrent `latest.json` CAS races, untrusted upstream prompt injection, unredacted GenAI payload leaks, LLM fabrication/hallucination, manual edits to generated files, and CUE/Weaver version skew. | Bounded and rejected fail-closed or explicitly represented as epistemic `coverage_gap` records rather than coerced into false `unchanged` or `rejected` verdicts. |

---

## 3. Formal Plant State Vector $\mathbf{x}(r, k)$

At run identifier $r \in \text{\#RunID}$ (`UTC YYYYMMDDTHHMMSSZ`) and discrete Macro FSM step $k \in \mathbb{N}$:

$$\mathbf{x}(r, k) = \bigl(s,\; \rho_{\text{auth}},\; \rho_{\text{subj}},\; w,\; \mathcal{O},\; \mathcal{G},\; \mathcal{E},\; \mathcal{A},\; q,\; \tau,\; \gamma,\; p_{\text{runtime}}\bigr)$$

| Component | Symbol | Schema / Storage Boundary | Semantics |
| --- | --- | --- | --- |
| Macro FSM state | $s \in \mathcal{S}$ | `plant_fsm.cue:#FSMState` | One of 10 discrete lifecycle states (`DISCOVERED` .. `RECOVERING`). |
| Authority revision | $\rho_{\text{auth}}$ | `contract.cue:#CommitSHA` | Pre-publication commit SHA of `monitor` that supplied contracts and procedures (never self-referential). |
| Subject revision | $\rho_{\text{subj}}$ | `contract.cue:#CommitSHA` | Subject repository commit SHA (or $\rho_{\text{auth}}$ for non-git external monitoring domains). |
| Worktree state | $w$ | `agy-admin guard seed` (`#TreePolicy`) | Isolated worktree identity (`seedId`, branch, clean tree, zero secret files, `integration/main` locked). |
| Observation set | $\mathcal{O}$ | `contract.cue:#SourceObservation` / profile `#Record` | Source-qualified observations keyed by `(source, channel)` with revision, origin, selector, and `status`. |
| Coverage-gap register | $\mathcal{G}$ | Profile `coverageGaps` / `#CoverageGapAnnotation` | Explicit unresolved `(source, channel)` records with `severity`, `invalidatesRationale`, `reason`, and `next`. |
| Normalized evidence | $\mathcal{E}$ | Profile `#RunEvidence`, optional `monitoring/results.#Run`, optional `#POCHandoffBundle` | Schema-closed evidence payload; POC handoffs are locked to `entryDisposition: "poc-candidate"` and `pocState: "proposed"`. |
| Sealed bundle artifacts | $\mathcal{A}$ | `#RunBundleManifestV3` + `#LatestRunPointer` | Immutable `runs/<run_id>/{report.md,summary.md,evidence.json,manifest.json}` with Git blob SHA-1s and seal commit `publication_revision != authority_revision`. |
| Qualification state | $q$ | `contract.cue:#QualificationState` | `observation_only \| executable_validated \| executable_failed` — **strictly orthogonal** to $s$ and `terminal_state`. |
| Telemetry receipt | $\tau$ | `plant_fsm.cue:#RunTelemetryReceipt` | `conversation_id`, 64-hex SHA-256 `prompt_digest`, `surface: "cli" \| "desktop"`, `semconv_schema_url`, `redaction_clean: true`, non-empty `emitted_spans`. |
| Gate verdict vector | $\gamma$ | `plant_fsm.cue:#GateVerdictSummary` | `policyOK`, `seedAdmitted`, `cueVetOK`, `weaverOK`, `renderDeterministic`, `spanRedactionClean`, optional `bundleIntegrityOK`, `implOK`, `mergeDecision`, `pocGateAdmitted`. |
| Runtime anti-windup ledger | $p_{\text{runtime}}$ | `plant_fsm.cue:#RuntimeAntiWindupState` (**out-of-Git**) | Local `$XDG_STATE_HOME/monitor/runtime-ledger/<task_id>.json` (`activeLeaseRunID`, `leaseExpiresAt`, `leaseTTLSeconds`, `retryCount`, `consecutiveFailures`, `circuitOpen`), strictly excluded from Git. |

---

## 4. 10-State Macro FSM

### 4.1 State Transition Diagram

```mermaid
stateDiagram-v2
    [*] --> DISCOVERED: E_DISPATCH
    DISCOVERED --> SEEDED: E_SEED_OK
    DISCOVERED --> FAILED: E_SEED_FAIL
    DISCOVERED --> HELD: E_LEASE_CONTENTION / E_CIRCUIT_OPEN

    SEEDED --> COLLECTING: E_ACQUIRE_START
    SEEDED --> FAILED: E_SEED_FAIL

    COLLECTING --> RECOVERING: E_DISTURBANCE
    COLLECTING --> NORMALIZED: E_ACQUIRE_DONE

    RECOVERING --> COLLECTING: E_RETRY_RESUME
    RECOVERING --> NORMALIZED: E_RETRY_EXHAUSTED (partial)
    RECOVERING --> HELD: E_RETRY_EXHAUSTED (blocked)
    RECOVERING --> FAILED: E_FATAL_ABORT

    NORMALIZED --> RENDERED: E_NORMALIZE_OK
    NORMALIZED --> HELD: E_NO_CHANGE
    NORMALIZED --> FAILED: E_NORMALIZE_ERR

    RENDERED --> GATED: E_RENDER_OK
    RENDERED --> FAILED: E_RENDER_ERR

    GATED --> PROMOTED: E_GATE_PASS
    GATED --> HELD: E_GATE_HOLD
    GATED --> RECOVERING: E_CAS_DRIFT
    GATED --> FAILED: E_GATE_REJECT

    HELD --> DISCOVERED: E_LEASE_RECLAIMED / E_DISPATCH
    PROMOTED --> [*]
    FAILED --> [*]
```

### 4.2 Admitted Transition Table (`#AllowedFSMTransitions`)

Every `#FSMTransition` recorded in `#PlantState.transitions` is checked in CUE against `#AllowedFSMTransitions`, must be contiguous (`transitions[i-1].to == transitions[i].from`), chronologically monotonic, and terminate at `#PlantState.state`.

| Event | From | To | Guard / Condition | Terminal Mapping & Side Effect |
| --- | --- | --- | --- | --- |
| `E_DISPATCH` | `∅` / `HELD` | `DISCOVERED` | Task registered in `registry.cue` (or synthetic profile); authority readable in order | Bind `run_id`, `authority_revision`, `previous_run`. |
| `E_LEASE_CONTENTION` | `DISCOVERED` | `HELD` | Unexpired `activeLeaseRunID` held in out-of-Git runtime ledger (`now < leaseExpiresAt`) | Exit `terminal_deferred` without spawning competing worktree/PR. |
| `E_CIRCUIT_OPEN` | `DISCOVERED` | `HELD` | `circuitOpen == true` (`consecutiveFailures >= 3`) | Exit `terminal_deferred` with deduplicated escalation; preserve prior `latest.json`. |
| `E_SEED_OK` | `DISCOVERED` | `SEEDED` | `agy-admin guard seed` `admitted: true` (Monitor `#TreePolicy`) & prior `latest.json` valid/absent | Emit `agy.worktree.seed` span; pin baseline commit. |
| `E_SEED_FAIL` | `DISCOVERED` / `SEEDED` | `FAILED` | Dirty tree, secret `.env*`, SHA mismatch, disallowed root, or unreadable authority | Fail-closed abort (`terminal_abort`). |
| `E_ACQUIRE_START` | `SEEDED` | `COLLECTING` | `readsAuthorityBeforeEvidence == true` & profile context loaded | Bounded source-qualified fetch per `(source, channel)`. |
| `E_DISTURBANCE` | `COLLECTING` | `RECOVERING` | Transient 429/5xx/timeout AND `retryCount < maxRetries` (`maxRetries <= 2`) | Backoff + increment out-of-Git `retryCount`; zero bundle writes. |
| `E_RETRY_RESUME` | `RECOVERING` | `COLLECTING` | `retryCount <= maxRetries` & cooldown elapsed | Retry unresolved `(source, channel)` targets only. |
| `E_RETRY_EXHAUSTED` | `RECOVERING` | `NORMALIZED` | Retry budget exhausted with partial acquisitions retained | Record explicit `coverageGaps` (never coerce to `unchanged` or semantic rejection). |
| `E_RETRY_EXHAUSTED` | `RECOVERING` | `HELD` | Retry budget exhausted and acquisition completely blocked | Record blocked `coverage_gap`; leave `latest.json` unchanged. |
| `E_FATAL_ABORT` | `RECOVERING` | `FAILED` | Unrecoverable disturbance or contract integrity failure | Fail-closed abort (`terminal_abort`). |
| `E_ACQUIRE_DONE` | `COLLECTING` | `NORMALIZED` | Every required `(source, channel)` resolved or logged in `coverageGaps` | Emit candidate `evidence.json` (+ optional `results` / `proposed` POC handoff). |
| `E_NORMALIZE_ERR` | `NORMALIZED` | `FAILED` | `cue vet -c -d #RunEvidence` yields `_|_` | Fail-closed abort (`terminal_abort`). |
| `E_NO_CHANGE` | `NORMALIZED` | `HELD` | Non-baseline, empty delta, unchanged gaps, `scheduledNotification.onNoChange == "suppress"` | Short-circuit `N4 -> N7`; `terminal_deferred`; zero Git churn. |
| `E_NORMALIZE_OK` | `NORMALIZED` | `RENDERED` | `cue vet -c` passes & render context passes redaction check | Run Weaver V2 + MiniJinja renderer -> `report.md`, `summary.md`. |
| `E_RENDER_ERR` | `RENDERED` | `FAILED` | Double-render SHA-256 divergence or redaction denylist hit | Fail-closed abort (`terminal_abort`). |
| `E_RENDER_OK` | `RENDERED` | `GATED` | Double-render byte equality holds; `manifest.json` written with exact Git blob SHA-1s | Run `verify_run_bundle.py`, `validate.sh`, `agy-admin guard {span,implementation,merge}`. |
| `E_CAS_DRIFT` | `GATED` | `RECOVERING` | Concurrent `latest.json` or `baseCommit` CAS mismatch detected prior to seal promotion | Rebase/reconcile cleanly instead of clobbering concurrent run. |
| `E_GATE_HOLD` | `GATED` | `HELD` | `mergeDecision == "HOLD"` or material gap blocks promotion | Park PR / preserve prior `latest.json` (`terminal_deferred` or `coverage_gap`). |
| `E_GATE_REJECT` | `GATED` | `FAILED` | `mergeDecision == "REJECT"`, redaction violation, or digest/seal verification failure | Fail-closed abort (`terminal_abort`). |
| `E_GATE_PASS` | `GATED` | `PROMOTED` | All required gates green (`mergeDecision == "ALLOW_MERGE"` if present); seal commit before `latest.json` | Advance `latest.json`; prune worker worktree (`terminal_success` or admitted `coverage_gap`). |
| `E_LEASE_RECLAIMED` | `HELD` | `DISCOVERED` | Stale lease expired (`now >= leaseExpiresAt`) reclaimed under POSIX `flock` | Clear stale `activeLeaseRunID` and permit fresh dispatch. |

### 4.3 Sub-State Nesting for Legacy Profiles

Existing profiles (`ctrlWorkflow`, `epistemicPlantWorkflow`) nest cleanly into the 10 macro states without altering their schemas:
- `authority_read`, `input_admission` $\rightarrow$ `DISCOVERED`
- `context_acquisition`, `project_topology_read`, `semantic_kernel_read` $\rightarrow$ `SEEDED`
- `source_acquisition` $\rightarrow$ `COLLECTING`
- `graph_projection`, `correlation_policy_read`, `interface_boundary_read`, `test_probe_binding`, `semantic_classification` $\rightarrow$ `NORMALIZED`
- `report_render`, `summary_render` $\rightarrow$ `RENDERED`
- `subject_bootstrap_validation`, `subject_qualification`, `publication_admission` $\rightarrow$ `GATED`
- `bundle_publication`, `manifest_seal`, `latest_pointer_update` $\rightarrow$ `PROMOTED`

`qualification_state` (`observation_only | executable_validated | executable_failed`) remains **strictly orthogonal** to `terminal_state` (`terminal_success | terminal_abort | terminal_deferred | coverage_gap`): a structurally valid run with no local test executor ends in `PROMOTED` (`terminal_success`, `observation_only`), never silently promoted to `executable_validated`.

---

## 5. Gemini Scheduled Task DAG & Weaver V2 Rendering Boundary

The exact traversal **`Gemini task -> monitoring/AGENTS.md -> contract/* -> AGENTS.md`** is formalized in `contracts/architecture/scheduled-task-dag.cue` (`upstreamMonitorDAG`). CUE enforces strictly monotonic `order` across every edge (`nodes[e.from].order < nodes[e.to].order`), guaranteeing both **acyclicity** and **authority-before-procedure ordering** (`N2 < N3`):

| Node | Order | Stage | Primary Surfaces |
| --- | --- | --- | --- |
| **N0** | `0` | Gemini Scheduled Task | `agy -p --output-format stream-json` / Desktop `builtin:schedule`; out-of-Git runtime ledger |
| **N1** | `1` | `monitoring/AGENTS.md` | `AGENTS.md`, `monitoring/AGENTS.md`, `monitoring/contract.cue`, `monitoring.cue`, `registry.cue` |
| **N2** | `2` | `contracts/*` | `contracts/workers/upstream-monitor/{contract,plant_fsm}.cue`, `profiles_<p>/*.cue`, `agy-admin guard seed` |
| **N3** | `3` | `AGENTS.md` | `contracts/workers/upstream-monitor/AGENTS.md`, unit `.agents/AGENTS.md`, bounded read-only acquisition |
| **N4** | `4` | Normalize & Vet | `runs/<run_id>/evidence.json`, `cue vet -c -d #RunEvidence`, optional `#Run` / `#POCHandoffBundle` (shortcut `N4 -> N7` on `E_NO_CHANGE`) |
| **N5** | `5` | Weaver V2 + MiniJinja Render | `semconv/model/*`, `semconv/templates/registry/report/*.j2`, `scripts/render_run_bundle.py` (double-render SHA-256 parity + redaction scan) |
| **N6** | `6` | Bundle Seal & Promotion Gate | `runs/<run_id>/manifest.json`, `latest.json`, `scripts/verify_run_bundle.py`, `bash scripts/validate.sh`, `agy-admin guard {implementation,merge}` |
| **N7** | `7` | Terminal Handoff & Hygiene | `run_outcome.json`, redacted NDJSON result, release out-of-Git runtime lease, prune merged worktree |

Report rendering at **N5** runs strictly through **Weaver V2 MiniJinja** (`weaver registry generate --v2 -r semconv/model -t semconv/templates --params <params.yaml> report <out_dir>` wrapped by `scripts/render_run_bundle.py`), combining vetted evidence, exported `publicContract`, redacted telemetry, and resolved semconv definitions. Any manual edit to `report.md` or `summary.md` fails both N5 double-render determinism and N6 Git blob SHA-1 sealing.

---

## 6. Disturbance Rejection Matrix

| Disturbance $d(t)$ | Affected Nodes / States | Rejection & Mitigation Mechanism | Fail-Closed Outcome |
| --- | --- | --- | --- |
| **Upstream HTTP 5xx / timeout / outage** | `N3` (`COLLECTING` -> `RECOVERING`) | Bounded backoff (`retryCount <= 2`); residual unresolved channels written to `coverageGaps`. | Explicit `coverage_gap` (never coerced to `unchanged` or semantic rejection). |
| **API 429 / secondary rate limit** | `N3` (`COLLECTING` -> `RECOVERING`) | Per-run acquisition budgets + source reuse across scopes + retry clamp (`<= 2`). | Partial run with explicit `coverageGaps` or `HELD` if blocked. |
| **Upstream DOM / schema / API drift** | `N4` (`NORMALIZED`) | Closed CUE `#Record` / `#SourceObservation` / `#RunEvidence` regex & date validation (`cue vet -c`). | `FAILED` (`terminal_abort`) or channel `coverage_gap`; triggers outer-loop contract PR. |
| **Concurrent `latest.json` / push race** | `N0`, `N6` (`GATED` -> `RECOVERING` / `HELD`) | Out-of-Git POSIX `flock` single-flight lease + CAS verification on `baseCommit` and `previous_run`. | Overlap exits `HELD`; mid-flight drift routes `GATED -> RECOVERING` without clobbering `latest.json`. |
| **Untrusted upstream prompt injection** | `N3`, `N4`, `N5` | Upstream text locked to `evidenceOnly`; `agy-admin hook pre-read` (`maxReadLines: 300`), `pre-command` (`gdriveMode: "readonly-only"`, `blockedCommands`). | Disallowed commands/mutations denied fail-closed before side effects. |
| **Unredacted GenAI prompt / secret leak** | `N2`, `N3`, `N5`, `N6`, `N7` | 3-layer defense: `agy-admin guard span --redaction=true`, closed render context, and pre/post-render denylist rejecting `gen_ai.prompt`, `gen_ai.completion`, `gen_ai.tool.call.arguments`. | `FAILED` (`terminal_abort`); export and render aborted before seal. |
| **LLM claim fabrication / ungrounded delta** | `N4`, `N5` | CUE cross-reference invariants (`_sourceExists`, `_exists`, `_primary`, `_independent`, `_chronological`) + zero-hand-edit Weaver MiniJinja rendering strictly from vetted JSON. | Ungrounded claims rejected as `_|_` at `N4`. |
| **Manual edit to generated projection/report** | `N1`, `N5`, `N6` | `project_monitoring_catalog.py --check`, `render_run_bundle.py --check-semconv-gen` + `--check-dir`, `verify_run_bundle.py` Git blob SHA-1 checks. | Drift rejected fail-closed before merge/promotion. |
| **CUE / Weaver toolchain version drift** | `N2`, `N5`, `N6` | `validate.sh` and `validate_agy_gates.sh` enforce pinned `cue-lang/cue@master` CUE `v0.19.0` via `scripts/cue_pin.env` / `scripts/install_cue_master.sh` (deliberate `v0.19.0` canary ratchet; decoupled from `agy-admin-golang` embedded CUE `v0.18.1` JSON boundary); `render_run_bundle.py` resolves CUE `v0.19.0+` and pinned Weaver `v0.30.0+` (`--v2`) and checks `semconv_gen.cue` byte equality after `cue fmt`. | Execution halted immediately on version, pin, or projection mismatch. |
| **Telemetry self-ingestion feedback loop** | `N5`, `N6`, `Outer` | Strict endpoint separation between OTLP export destination and `weaver registry live-check` listener (Section 9). | Startup / CI check blocks self-referential OTLP ingestion. |

---

## 7. Seven Fail-Closed Interlocks (`I1`..`I7`)

| ID | Interlock | Enforcing Mechanism | Failure Behavior |
| --- | --- | --- | --- |
| **I1** | **Authority-Before-Evidence** | `contracts/architecture/scheduled-task-dag.cue` (`N2.order < N3.order`) + `readsAuthorityBeforeEvidence: true` on `GeminiActuator` / `#ControlInvariants`. | Cannot enter `COLLECTING` until CUE contracts are read and vetted. |
| **I2** | **Worktree, Policy & Secret Hygiene** | `.agents/agy-admin.cue` (`agy-admin policy check --workspace .`), `agy-admin hook {pre-invocation,pre-read,pre-command}`, `agy-admin guard seed` with Monitor `#TreePolicy` (clean worktree, zero `.env*`/`.ssh/`/`secrets/`, `integration/main` locked). | `DISCOVERED -> FAILED` (`terminal_abort`) on any policy or tree violation. |
| **I3** | **CUE & Weaver Schema Closure** | `cue fmt --check ./...`, `cue vet -c`, `weaver registry check --v2`, `render_run_bundle.py --check-semconv-gen`, `project_monitoring_catalog.py --check`. | Any `_|_`, schema drift, or semconv violation halts pipeline fail-closed. |
| **I4** | **Telemetry & Render Redaction** | `#RunTelemetryReceipt.redaction_clean: true`, `agy-admin guard span --redaction=true`, pre/post-render denylist blocking `gen_ai.prompt`, `gen_ai.completion`, `gen_ai.tool.call.arguments`. | Blocks span emission, report writing, and bundle sealing (`FAILED`). |
| **I5** | **Strict Bundle Seal Order & Hash-Cycle Freedom** | Write `report.md`, `summary.md`, `evidence.json` first -> compute exact Git blob SHA-1s into `manifest.json` (excluding `publication_revision`) -> commit seal (`publication_revision`) -> advance `latest.json` last with `publication_revision != authority_revision`; verified by `scripts/verify_run_bundle.py` and `#SealedRun`. | Rejects tampered blobs, missing roles, symlinks, or self-referential pointers. |
| **I6** | **Epistemic & POC Promotion Boundary** | `qualification_state` decoupled from `terminal_state`; funding/capital signals locked to `priorityWeightOnly: true`; automated outputs enter `projects/engineering-pocs/candidates/` strictly as `poc-candidate` in `pocState: "proposed"`; promotion to `prototype-ready` requires human `#PrototypeReadyPromotionGate` with zero `invalidatesRationale: true` gaps. | Auto-promotion or ungrounded funding-only claims fail closed in CUE (`_|_`). |
| **I7** | **Implementation & Merge Eligibility Gate** | `agy-admin guard implementation` + `agy-admin guard merge` verifying REST/GraphQL/`gh` head SHA parity, required CI checks, branch protection, and fresh redacted telemetry sign-off. | Draft/stale/unverified PRs route to `HELD` (`HOLD`) or `FAILED` (`REJECT`); never merged. |

---

## 8. Anti-Windup, Crash Recovery & Out-of-Git Runtime Ledger

Automated schedules can accumulate runaway worktrees, PRs, retry storms, or deadlocked leases when disturbances occur. `monitor` enforces anti-windup strictly via **out-of-Git local runtime state** modeled by `contracts/workers/upstream-monitor/plant_fsm.cue:#RuntimeAntiWindupState`:

1. **Out-of-Git Storage Invariant (`storage: "out-of-git-local-state"`, `committedToGit: false`):**
   * Persisted strictly outside the Git repository at:
     ```text
     $XDG_STATE_HOME/monitor/runtime-ledger/<task_id>.json
     ```
     (defaulting `$XDG_STATE_HOME` to `~/.local/state` when unset).
   * **Why out-of-Git:** Committing mutable lease timestamps, retry counters, or circuit-breaker flags into Git would collide with `scheduledNotification.onNoChange: "suppress"` (forcing empty commits on quiet runs) and create non-deterministic push races across scheduled ticks.
2. **Atomic Concurrency Control (POSIX `flock`):**
   * Every lease check, acquisition, renewal, retry increment, and release acquires an exclusive POSIX `flock` on `$XDG_STATE_HOME/monitor/runtime-ledger/<task_id>.lock` and writes the JSON ledger atomically (`write temp` -> `fsync` -> `rename`).
3. **Single-Flight Lease with Bounded TTL Auto-Reclaim (Anti-Deadlock):**
   * At most one active run (`activeLeaseRunID`) may execute per `task_id`.
   * Whenever `activeLeaseRunID` is set, `#RuntimeAntiWindupState` enforces in CUE that `leaseExpiresAt` (RFC3339 `time.Time`) **MUST** be set and bounded by `leaseTTLSeconds` (`60 <= leaseTTLSeconds <= 7200`, e.g. `900s` for bounded monitor runs), with `leaseAcquiredAt < leaseExpiresAt`.
   * **Overlap handling:** If a new scheduled tick arrives while `activeLeaseRunID` is set and `now < leaseExpiresAt`, the new tick records `E_LEASE_CONTENTION` and exits cleanly in `HELD` (`terminal_deferred`) without spawning a second worktree or PR.
   * **Crash recovery (Zero `HELD` Deadlock):** If an active worker crashes (`SIGKILL`, host reboot, OOM, network partition) before reaching `N7`, its lease expires automatically once `now >= leaseExpiresAt`. The next scheduled tick acquires the `flock`, observes `now >= leaseExpiresAt`, reclaims the stale lease (`E_LEASE_RECLAIMED`: `HELD -> DISCOVERED`), prunes any orphaned worker worktree belonging to the expired `activeLeaseRunID`, and starts a fresh run.
4. **Clamped Retries (`retryCount <= 2`):**
   * Transient disturbances in `COLLECTING` transition to `RECOVERING` with `maxRetries` capped at `<= 2` (`retryCount: int & >=0 & <=maxRetries`). Exhausting the retry budget exits `RECOVERING` into `NORMALIZED` (with explicit `coverageGaps`) or `HELD` (if completely blocked) — never looping indefinitely.
5. **Outer-Loop Circuit Breaker (`N = 3`):**
   * `consecutiveFailures` increments on terminal `FAILED` or fully blocked runs and resets to `0` on `PROMOTED` or clean `E_NO_CHANGE`.
   * Once `consecutiveFailures >= 3` (`circuitBreakerLimit: 3`), CUE enforces `circuitOpen: true`. Subsequent scheduled ticks halt at `DISCOVERED -> HELD` (`E_CIRCUIT_OPEN`) with a single deduplicated escalation until an operator investigates and clears the breaker in the local runtime ledger.
6. **Quiet-Delivery Suppression & Execution Clamps:**
   * `contracts/unit.cue:#Task` locks `scheduledNotification.onNoChange: "suppress"`: unchanged non-baseline runs exit via `N4 -> N7` (`E_NO_CHANGE -> HELD`) with zero Git commits or notifications.
   * Per-run agent execution budgets remain clamped by `.agents/agy-admin.cue` (`maxTurnInvocations: 25`, `maxSwarmSteps: 80`, `maxSubagents: 3`, `maxReadLines: 300`, `largeFileBytes: 32768`).

---

## 9. Observability & OTLP vs `weaver live-check` Self-Loop Separation

1. **Full State Reconstructibility:**
   * Every run is reconstructible from four immutable or redacted artifacts: (a) sealed run bundle (`runs/<run_id>/{evidence.json,report.md,summary.md,manifest.json}` + `latest.json`), (b) `#RunTelemetryReceipt` carrying `conversation_id`, 64-hex SHA-256 `prompt_digest`, `surface`, `semconv_schema_url`, `redaction_clean: true`, and `emitted_spans`, (c) redacted `agy -p --output-format stream-json` NDJSON transcript, and (d) projected `monitoring/catalog.json`.
   * Semantic conventions live under `semconv/model/monitor.yaml` (`monitor.*` spans and attributes plus migrated `factory.monitoring.observations`) and project deterministically to `cue.mod/gen/otel_semconv/semconv_gen.cue`.
2. **Strict OTLP vs `weaver registry live-check` Self-Loop Separation:**
   * **Anti-pattern (Feedback Self-Loop):** Configuring the OpenTelemetry SDK / collector to export telemetry (especially OTLP logs or Weaver's own diagnostics) to the same OTLP listener endpoint that `weaver registry live-check` binds to creates an unstable positive feedback loop (self-ingestion / log amplification).
   * **Hard Architectural Separation:**
     * **Production / Normal Runtime Export Path:** Emits redacted `monitor.*` and `agy.*` telemetry to the configured collector or offline OTLP JSON/file sink (`OTEL_EXPORTER_OTLP_ENDPOINT` pointing exclusively to an external collector or local trace file, never to a `live-check` port).
     * **Verification / CI `live-check` Path:** Runs `weaver registry live-check` on an isolated ephemeral loopback listener (e.g. `127.0.0.1:<ephemeral_port>`) ingesting **only** the bounded integration-test fixture telemetry stream, with Weaver's own internal logging directed strictly to stderr/JSON diagnostic output — never back into OTLP.
   * Non-zero `live-check` policy findings break CI before promotion, closing the outer loop against silent instrumentation drift without risking runtime self-ingestion.

---

## 10. Verification & Promotion Gate Matrix

| Gate | Harness / Command | Steady-State Pass Criterion |
| --- | --- | --- |
| **G0 — Workspace Policy** | `agy-admin policy check --workspace .` | `.agents/agy-admin.cue` validates fail-closed against `#WorkspacePolicyOverlay`. |
| **G1 — CUE Format & Core Vet** | `cue fmt --check ./...` + `cue vet` across `./contracts/...`, `./monitoring/...`, `./oss-landscapes/...` | Zero formatting drift; zero `_|_`; `upstreamMonitorDAG` & `monitoringCatalog` export cleanly. |
| **G2 — Worktree Seed & Tree Policy** | `agy-admin guard seed --input <seed.json> --policy <monitor-tree-policy.json>` | `admitted: true`, zero violations, clean worktree, zero forbidden secret paths. |
| **G3 — Evidence & FSM Vet** | `cue vet -c -d #RunEvidence` + `#PlantState` + `#RuntimeAntiWindupState` | Closed evidence, admitted `(from, event, to)` transitions, valid lease TTL/expiry bounds. |
| **G4 — Weaver V2 Semconv Parity** | `weaver registry check --v2 -r semconv/model` + `python3 scripts/render_run_bundle.py --check-semconv-gen` | Exit `0`; formatted `cue.mod/gen/otel_semconv/semconv_gen.cue` matches regenerated output byte-for-byte. |
| **G5 — Span Redaction** | `agy-admin guard span --input <span.json> --redaction=true` | Clean spans pass (`ok: true`); any leaked `gen_ai.prompt` / `gen_ai.completion` / `gen_ai.tool.call.arguments` fails closed. |
| **G6 — Deterministic MiniJinja Render** | `python3 scripts/render_run_bundle.py ... --check-dir <expected>` | Double-render SHA-256 parity holds; post-render redaction scan clean; byte-for-byte match against sealed `report.md` & `summary.md`. |
| **G7 — Run Bundle Seal (`V3`)** | `python3 scripts/verify_run_bundle.py --bundle-dir ... --manifest ... --pointer ... --profile-pkg ...` | Exact `{report, summary, evidence}` kinds, exact Git blob SHA-1s, no `publication_revision` inside manifest, `pointer.publication_revision != pointer.authority_revision`, `#SealedRun` passes. |
| **G8 — Normalized Results & Integrity** | `cue vet -c -d #Run ./monitoring/results ...` + `scripts/artifact_integrity.py` | Epistemic invariants hold; SHA-256 artifact digests match `index.json`. |
| **G9 — Gated POC Handoff & Promotion** | `cue vet -c -d #POCHandoffBundle` & `#PrototypeReadyPromotionGate` (`./contracts/projects/engineering-pocs`) | Automated handoffs locked to `proposed` + `priorityWeightOnly: true`; human promotion passes only with `admit` and zero `invalidatesRationale: true` gaps. |
| **G10 — Implementation & Merge** | `agy-admin guard implementation` + `agy-admin guard merge` | REST/GraphQL/`gh` SHA parity, required CI checks green, `decision: "ALLOW_MERGE"`. |
| **G11 — Full Qualification Suite** | `bash scripts/validate.sh` | All CUE packages, catalog projections, packaging checks, landscape gates, and unit tests pass. |
