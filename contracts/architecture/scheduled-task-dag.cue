package architecture

import (
	"list"
	upstreammonitor "github.com/fatb4f/monitor/contracts/workers/upstream-monitor:upstreammonitor"
)

// Formal Gemini Scheduled Task DAG contract:
//   Gemini task -> monitoring/AGENTS.md -> contract/* -> AGENTS.md
//
// Enforces acyclicity and strict authority-before-procedure ordering via
// monotonic node order along every declared edge.

#DAGNodeID: "N0" | "N1" | "N2" | "N3" | "N4" | "N5" | "N6" | "N7"

#DAGNodeKind:
	"trigger" |
		"navigation" |
		"authority" |
		"procedure" |
		"normalization" |
		"rendering" |
		"gating" |
		"handoff"

#DAGAuthorityRole:
	"trigger-only" |
		"navigation" |
		"normative-authority" |
		"subordinate-procedure" |
		"execution-stage" |
		"verification-gate" |
		"terminal-handoff"

#StageGate: close({
	id:           #CatalogID
	name:         #CatalogText
	tool:         "agy-admin" | "cue" | "weaver" | "python3" | "git" | "bash"
	command:      #CatalogText
	failClosed:   true
	interlockRef: string & =~"^I[1-7]$"
})

#DAGNode: close({
	id:               #DAGNodeID
	order:            int & >=0 & <=7
	name:             #CatalogText
	kind:             #DAGNodeKind
	surfaces:         [#CatalogText, ...#CatalogText]
	authorityRole:    #DAGAuthorityRole
	boundaryRule:     #CatalogText
	fsmStates:        [upstreammonitor.#FSMState, ...upstreammonitor.#FSMState]
	handoffArtifacts: [#CatalogText, ...#CatalogText]
	gates:            [...#StageGate]
	failClosed:       true
})

#DAGEdge: close({
	id:        #CatalogID
	from:      #DAGNodeID
	to:        #DAGNodeID
	condition: #CatalogText
	artifact:  #CatalogText
	kind:      "control-flow" | "authority-handoff" | "gate-promotion" | "suppress-shortcut"
})

#ScheduledTaskDAG: {
	let D = self
	apiVersion:     "monitor.scheduled-task-dag/v1"
	id:             #CatalogID
	title:          #CatalogText
	traversalChain: "Gemini task -> monitoring/AGENTS.md -> contract/* -> AGENTS.md"
	blueprintRef:   "monitoring/control-theory-blueprint.md"
	actuator:       upstreammonitor.GeminiActuator
	runtimeLedger: close({
		storage:        "out-of-git-local-state"
		pathPattern:    "$XDG_STATE_HOME/monitor/runtime-ledger/<task_id>.json"
		locking:        "posix-flock"
		committedToGit: false
	})
	nodes: close({
		N0: #DAGNode & {id: "N0", order: 0, kind: "trigger", authorityRole: "trigger-only"}
		N1: #DAGNode & {id: "N1", order: 1, kind: "navigation", authorityRole: "navigation"}
		N2: #DAGNode & {id: "N2", order: 2, kind: "authority", authorityRole: "normative-authority"}
		N3: #DAGNode & {id: "N3", order: 3, kind: "procedure", authorityRole: "subordinate-procedure"}
		N4: #DAGNode & {id: "N4", order: 4, kind: "normalization", authorityRole: "execution-stage"}
		N5: #DAGNode & {id: "N5", order: 5, kind: "rendering", authorityRole: "execution-stage"}
		N6: #DAGNode & {id: "N6", order: 6, kind: "gating", authorityRole: "verification-gate"}
		N7: #DAGNode & {id: "N7", order: 7, kind: "handoff", authorityRole: "terminal-handoff"}
	})
	edges: [...#DAGEdge] & list.MinItems(1)

	// Enforce unique edge and gate identifiers.
	_uniqueEdgeIDs: true & list.UniqueItems([for e in D.edges {e.id}])
	_uniqueGateIDs: true & list.UniqueItems([for _, n in D.nodes for g in n.gates {g.id}])

	// Strictly monotonic order along every edge enforces acyclicity (DAG) in CUE.
	_acyclicMonotonic: [for e in D.edges {
		strictlyIncreasing: true & (D.nodes[e.from].order < D.nodes[e.to].order)
	}]

	// Enforce strict authority-before-procedure and causal stage ordering.
	_authorityBeforeProcedure: {
		n0BeforeN1: true & (D.nodes.N0.order < D.nodes.N1.order)
		n1BeforeN2: true & (D.nodes.N1.order < D.nodes.N2.order)
		n2BeforeN3: true & (D.nodes.N2.order < D.nodes.N3.order)
		n3BeforeN4: true & (D.nodes.N3.order < D.nodes.N4.order)
		n4BeforeN5: true & (D.nodes.N4.order < D.nodes.N5.order)
		n5BeforeN6: true & (D.nodes.N5.order < D.nodes.N6.order)
		n6BeforeN7: true & (D.nodes.N6.order < D.nodes.N7.order)
	}

	// Enforce connected DAG topology with N0 as unique entry and N7 as unique terminal sink.
	if len(D.edges) > 0 {
		let edgeFroms = [for e in D.edges {e.from}]
		let edgeTos = [for e in D.edges {e.to}]
		_rootHasNoIncoming:     false & list.Contains(edgeTos, "N0")
		_terminalHasNoOutgoing: false & list.Contains(edgeFroms, "N7")
		_rootConnected:         true & list.Contains(edgeFroms, "N0")
		_terminalConnected:     true & list.Contains(edgeTos, "N7")
		_connectedInternal: [for id in ["N1", "N2", "N3", "N4", "N5", "N6"] {
			hasIn:  true & list.Contains(edgeTos, id)
			hasOut: true & list.Contains(edgeFroms, id)
		}]
	}
}

upstreamMonitorDAG: #ScheduledTaskDAG & {
	id:    "upstream-monitor-scheduled-dag"
	title: "Gemini Scheduled Upstream-Monitor Execution DAG"
	nodes: {
		N0: {
			name: "Gemini Scheduled Task"
			surfaces: [
				"agy -p --output-format stream-json (surface: cli)",
				"Antigravity Desktop builtin:schedule sidecar (surface: desktop)",
				"$XDG_STATE_HOME/monitor/runtime-ledger/<task_id>.json (out-of-Git POSIX flock)",
			]
			boundaryRule:     "Trigger-only entrypoint carrying task_id, run_id, trigger_mode, and prompt_digest (SHA-256). Contains zero domain semantics. Acquires single-flight out-of-Git lease (auto-reclaiming expired leases past leaseExpiresAt) and checks circuitOpen before dispatching."
			fsmStates:        ["DISCOVERED", "HELD"]
			handoffArtifacts: ["trigger.json", "runtime-ledger lease acquisition (out-of-Git)"]
			gates: [
				{
					id:           "n0-pre-invocation-hook"
					name:         "Pre-invocation turn and anti-windup budget gate"
					tool:         "agy-admin"
					command:      "agy-admin hook pre-invocation"
					failClosed:   true
					interlockRef: "I2"
				},
			]
			failClosed: true
		}
		N1: {
			name: "monitoring/AGENTS.md Navigation & Task Dispatch"
			surfaces: [
				"AGENTS.md",
				"monitoring/AGENTS.md",
				"monitoring/contract.cue",
				"contracts/architecture/monitoring-catalog.cue",
				"monitoring.cue",
				"registry.cue",
				"monitoring/consolidation.md",
			]
			boundaryRule:     "Navigation and registry resolution only. Maps task_id to unit, narrow CUE authority path, unit procedure path, cadence, and enabled flag. Does not replace domain schemas or execute upstream reads."
			fsmStates:        ["DISCOVERED"]
			handoffArtifacts: ["task_dispatch.json (task_id, authority_revision, authority_path, agent_path)"]
			gates: [
				{
					id:           "n1-workspace-policy-check"
					name:         "Workspace agy-admin policy overlay check"
					tool:         "agy-admin"
					command:      "agy-admin policy check --workspace ."
					failClosed:   true
					interlockRef: "I2"
				},
				{
					id:           "n1-catalog-projection-check"
					name:         "Catalog and registry projection drift check"
					tool:         "python3"
					command:      "python3 scripts/project_monitoring_catalog.py --check"
					failClosed:   true
					interlockRef: "I3"
				},
			]
			failClosed: true
		}
		N2: {
			name: "contracts/* Normative Authority & Worktree Seed"
			surfaces: [
				"contracts/workers/upstream-monitor/contract.cue",
				"contracts/workers/upstream-monitor/plant_fsm.cue",
				"contracts/workers/upstream-monitor/profiles_<profile>/*.cue",
				"monitoring/results/contract.cue",
				"contracts/projects/engineering-pocs/handoff.cue",
			]
			boundaryRule:     "Normative semantic authority MUST be read and vetted strictly before execution procedure or upstream evidence acquisition. Seeds an isolated worker worktree pinned to baseCommit (authority_revision) under Monitor #TreePolicy."
			fsmStates:        ["DISCOVERED", "SEEDED", "FAILED"]
			handoffArtifacts: ["profile_contract.json (cue export)", "seed_request.json", "prior latest.json"]
			gates: [
				{
					id:           "n2-cue-authority-vet"
					name:         "CUE v0.19.0 authority closure check"
					tool:         "cue"
					command:      "cue vet -c=false ./contracts/workers/upstream-monitor:upstreammonitor ./contracts/workers/upstream-monitor/profiles_<profile>"
					failClosed:   true
					interlockRef: "I1"
				},
				{
					id:           "n2-worktree-seed-guard"
					name:         "Worktree seed and clean-tree secret hygiene guard"
					tool:         "agy-admin"
					command:      "agy-admin guard seed --input seed_request.json --policy monitor_tree_policy.json"
					failClosed:   true
					interlockRef: "I2"
				},
				{
					id:           "n2-seed-span-redaction"
					name:         "Seed telemetry span redaction guard"
					tool:         "agy-admin"
					command:      "agy-admin guard span --input seed_span.json --redaction=true"
					failClosed:   true
					interlockRef: "I4"
				},
			]
			failClosed: true
		}
		N3: {
			name: "AGENTS.md Procedure & Bounded Acquisition"
			surfaces: [
				"contracts/workers/upstream-monitor/AGENTS.md",
				"projects/<unit>/.agents/AGENTS.md",
				"oss-landscapes/.agents/AGENTS.md",
			]
			boundaryRule:     "Execution procedure subordinate to CUE contracts. Acquires bounded, source-qualified observations per declared (source, channel). Treats all upstream text as untrusted data; transient disturbances route through RECOVERING with retryCount <= 2 before recording explicit coverage gaps."
			fsmStates:        ["COLLECTING", "RECOVERING", "HELD", "FAILED"]
			handoffArtifacts: ["ephemeral raw_observations.json (never committed)"]
			gates: [
				{
					id:           "n3-pre-command-guard"
					name:         "Runtime command and read-only boundary hook"
					tool:         "agy-admin"
					command:      "agy-admin hook pre-command"
					failClosed:   true
					interlockRef: "I2"
				},
				{
					id:           "n3-acquire-span-redaction"
					name:         "Acquisition telemetry span redaction guard"
					tool:         "agy-admin"
					command:      "agy-admin guard span --input acquire_span.json --redaction=true"
					failClosed:   true
					interlockRef: "I4"
				},
			]
			failClosed: true
		}
		N4: {
			name: "Normalize & Structural CUE Vet"
			surfaces: [
				"runs/<run_id>/evidence.json",
				"monitoring/results/contract.cue",
				"contracts/projects/engineering-pocs/handoff.cue",
			]
			boundaryRule:     "Normalizes raw observations into profile #RunEvidence (plus optional monitoring/results.#Run and engineering-pocs.#POCHandoffBundle locked to pocState: proposed and priorityWeightOnly: true). Suppresses unchanged scheduled delivery via E_NO_CHANGE -> HELD without advancing latest.json."
			fsmStates:        ["NORMALIZED", "HELD", "FAILED"]
			handoffArtifacts: ["runs/<run_id>/evidence.json", "optional downstream candidate JSON"]
			gates: [
				{
					id:           "n4-evidence-cue-vet"
					name:         "Closed profile #RunEvidence structural vet"
					tool:         "cue"
					command:      "cue vet -c -d #RunEvidence ./contracts/workers/upstream-monitor/profiles_<profile> runs/<run_id>/evidence.json"
					failClosed:   true
					interlockRef: "I3"
				},
				{
					id:           "n4-epistemic-poc-boundary"
					name:         "Downstream normalized results and proposed-only POC handoff vet"
					tool:         "cue"
					command:      "cue vet -c -d #POCHandoffBundle ./contracts/projects/engineering-pocs <handoff.json>"
					failClosed:   true
					interlockRef: "I6"
				},
			]
			failClosed: true
		}
		N5: {
			name: "Weaver V2 + MiniJinja Deterministic Render"
			surfaces: [
				"semconv/model/manifest.yaml",
				"semconv/model/monitor.yaml",
				"semconv/templates/registry/report/weaver.yaml",
				"semconv/templates/registry/report/report.md.j2",
				"semconv/templates/registry/report/summary.md.j2",
				"scripts/render_run_bundle.py",
			]
			boundaryRule:     "Renders report.md and summary.md strictly via Weaver V2 MiniJinja templates from vetted evidence, exported publicContract, and redacted telemetry. Rejects forbidden GenAI prompt/completion/tool-arg keys pre- and post-render and enforces double-render SHA-256 byte equality."
			fsmStates:        ["RENDERED", "FAILED"]
			handoffArtifacts: ["runs/<run_id>/report.md", "runs/<run_id>/summary.md"]
			gates: [
				{
					id:           "n5-weaver-semconv-check"
					name:         "Weaver V2 semantic convention registry and CUE projection drift check"
					tool:         "python3"
					command:      "python3 scripts/render_run_bundle.py --check-semconv-gen"
					failClosed:   true
					interlockRef: "I3"
				},
				{
					id:           "n5-deterministic-render"
					name:         "Double-render determinism and redaction denylist check"
					tool:         "python3"
					command:      "python3 scripts/render_run_bundle.py --profile-pkg ./contracts/workers/upstream-monitor/profiles_<profile> --evidence runs/<run_id>/evidence.json --out-dir runs/<run_id>"
					failClosed:   true
					interlockRef: "I4"
				},
			]
			failClosed: true
		}
		N6: {
			name: "Bundle Seal & Promotion Gate"
			surfaces: [
				"runs/<run_id>/manifest.json",
				"latest.json",
				"scripts/verify_run_bundle.py",
				"scripts/validate.sh",
			]
			boundaryRule:     "Enforces strict write order (report.md, summary.md, evidence.json -> manifest.json with Git blob SHA-1s -> seal commit -> latest.json with non-self-referential publication_revision != authority_revision). Executes full repository qualification and agy-admin implementation/merge guards before promotion."
			fsmStates:        ["GATED", "PROMOTED", "HELD", "FAILED", "RECOVERING"]
			handoffArtifacts: ["runs/<run_id>/manifest.json", "latest.json", "sealed PR / commit"]
			gates: [
				{
					id:           "n6-bundle-seal-verify"
					name:         "RunBundleManifestV3 Git blob SHA-1, pointer parity, and #SealedRun verifier"
					tool:         "python3"
					command:      "python3 scripts/verify_run_bundle.py --bundle-dir runs/<run_id> --manifest runs/<run_id>/manifest.json --pointer latest.json --profile-pkg ./contracts/workers/upstream-monitor/profiles_<profile>"
					failClosed:   true
					interlockRef: "I5"
				},
				{
					id:           "n6-repo-validate-suite"
					name:         "Standalone repository qualification suite"
					tool:         "bash"
					command:      "bash scripts/validate.sh"
					failClosed:   true
					interlockRef: "I3"
				},
				{
					id:           "n6-agy-impl-merge-guard"
					name:         "Implementation envelope and CI merge eligibility guards"
					tool:         "agy-admin"
					command:      "agy-admin guard implementation && agy-admin guard merge"
					failClosed:   true
					interlockRef: "I7"
				},
			]
			failClosed: true
		}
		N7: {
			name: "Terminal Handoff & Hygiene"
			surfaces: [
				"run_outcome.json",
				"agy stream-json result event",
				"$XDG_STATE_HOME/monitor/runtime-ledger/<task_id>.json",
			]
			boundaryRule:     "Emits compact terminal status (run_id, terminal_state, qualification_state, bundle_path, publication_revision), releases activeLeaseRunID and updates retry/circuit counters in the out-of-Git runtime ledger, and prunes merged worker worktrees while keeping integration/main locked."
			fsmStates:        ["PROMOTED", "HELD", "FAILED"]
			handoffArtifacts: ["run_outcome.json", "redacted stream-json result", "released out-of-Git runtime lease"]
			gates: [
				{
					id:           "n7-terminal-span-redaction"
					name:         "Terminal telemetry receipt redaction check"
					tool:         "agy-admin"
					command:      "agy-admin guard span --input terminal_span.json --redaction=true"
					failClosed:   true
					interlockRef: "I4"
				},
			]
			failClosed: true
		}
	}
	edges: [
		{
			id:        "e-n0-n1"
			from:      "N0"
			to:        "N1"
			condition: "Single-flight out-of-Git lease acquired and circuitOpen == false"
			artifact:  "trigger.json"
			kind:      "control-flow"
		},
		{
			id:        "e-n1-n2"
			from:      "N1"
			to:        "N2"
			condition: "Task resolved in registry.cue and catalog/policy checks pass"
			artifact:  "task_dispatch.json"
			kind:      "authority-handoff"
		},
		{
			id:        "e-n2-n3"
			from:      "N2"
			to:        "N3"
			condition: "Normative CUE contracts vetted and isolated worktree seed admitted"
			artifact:  "profile_contract.json + admitted worktree seed"
			kind:      "authority-handoff"
		},
		{
			id:        "e-n3-n4"
			from:      "N3"
			to:        "N4"
			condition: "Bounded source-qualified acquisition completed or retry budget exhausted into explicit coverage gaps"
			artifact:  "ephemeral raw_observations.json"
			kind:      "control-flow"
		},
		{
			id:        "e-n4-n5"
			from:      "N4"
			to:        "N5"
			condition: "#RunEvidence passes cue vet -c and run has baseline, substantive delta, or reportable gap"
			artifact:  "runs/<run_id>/evidence.json"
			kind:      "control-flow"
		},
		{
			id:        "e-n4-n7-suppress"
			from:      "N4"
			to:        "N7"
			condition: "E_NO_CHANGE: unchanged non-baseline run with scheduledNotification.onNoChange == suppress"
			artifact:  "suppressed no_change outcome (latest.json untouched)"
			kind:      "suppress-shortcut"
		},
		{
			id:        "e-n5-n6"
			from:      "N5"
			to:        "N6"
			condition: "Weaver V2 + MiniJinja double-render byte equality and redaction scan pass"
			artifact:  "runs/<run_id>/{report.md,summary.md}"
			kind:      "control-flow"
		},
		{
			id:        "e-n6-n7"
			from:      "N6"
			to:        "N7"
			condition: "Bundle sealed in strict write order, #SealedRun verified, and all promotion/merge gates resolved"
			artifact:  "runs/<run_id>/manifest.json + latest.json"
			kind:      "gate-promotion"
		},
	]
}
