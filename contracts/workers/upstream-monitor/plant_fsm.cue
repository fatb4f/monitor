package upstreammonitor

import (
	"list"
	"time"
)

// Additive, opt-in Plant, Macro FSM, Telemetry Receipt, Gate Verdict, and
// Out-of-Git Runtime Anti-Windup schemas for upstream-monitor profiles.
//
// Existing profiles remain fully compatible without importing or embedding
// these definitions. New profiles (such as profiles_synthetic_base) opt in
// to enforce closed-loop control invariants in CUE v0.19.0.

#SHA256Hex:        string & =~"^[0-9a-f]{64}$"
#RunID:            string & =~"^[0-9]{8}T[0-9]{6}Z$"
#SemconvSchemaURL: string & =~"^https://[^[:space:]<>]+$"

#FSMState:
	"DISCOVERED" |
		"SEEDED" |
		"COLLECTING" |
		"NORMALIZED" |
		"RENDERED" |
		"GATED" |
		"PROMOTED" |
		"HELD" |
		"FAILED" |
		"RECOVERING"

#FSMEvent:
	"E_DISPATCH" |
		"E_SEED_OK" |
		"E_SEED_FAIL" |
		"E_LEASE_CONTENTION" |
		"E_CIRCUIT_OPEN" |
		"E_ACQUIRE_START" |
		"E_DISTURBANCE" |
		"E_RETRY_RESUME" |
		"E_RETRY_EXHAUSTED" |
		"E_FATAL_ABORT" |
		"E_ACQUIRE_DONE" |
		"E_NORMALIZE_ERR" |
		"E_NO_CHANGE" |
		"E_NORMALIZE_OK" |
		"E_RENDER_ERR" |
		"E_RENDER_OK" |
		"E_GATE_HOLD" |
		"E_GATE_REJECT" |
		"E_GATE_PASS" |
		"E_CAS_DRIFT" |
		"E_LEASE_RECLAIMED"

#FSMTransitionTriple: close({
	from:  #FSMState
	event: #FSMEvent
	to:    #FSMState
})

// Declarative Macro FSM transition table. Every recorded #FSMTransition in a
// run trace must match one of these admitted (from, event, to) triples.
#AllowedFSMTransitions: [...#FSMTransitionTriple] & [
	{from: "DISCOVERED", event: "E_SEED_OK", to: "SEEDED"},
	{from: "DISCOVERED", event: "E_SEED_FAIL", to: "FAILED"},
	{from: "DISCOVERED", event: "E_LEASE_CONTENTION", to: "HELD"},
	{from: "DISCOVERED", event: "E_CIRCUIT_OPEN", to: "HELD"},
	{from: "SEEDED", event: "E_ACQUIRE_START", to: "COLLECTING"},
	{from: "SEEDED", event: "E_SEED_FAIL", to: "FAILED"},
	{from: "COLLECTING", event: "E_DISTURBANCE", to: "RECOVERING"},
	{from: "COLLECTING", event: "E_ACQUIRE_DONE", to: "NORMALIZED"},
	{from: "RECOVERING", event: "E_RETRY_RESUME", to: "COLLECTING"},
	{from: "RECOVERING", event: "E_RETRY_EXHAUSTED", to: "NORMALIZED"},
	{from: "RECOVERING", event: "E_RETRY_EXHAUSTED", to: "HELD"},
	{from: "RECOVERING", event: "E_FATAL_ABORT", to: "FAILED"},
	{from: "NORMALIZED", event: "E_NORMALIZE_ERR", to: "FAILED"},
	{from: "NORMALIZED", event: "E_NO_CHANGE", to: "HELD"},
	{from: "NORMALIZED", event: "E_NORMALIZE_OK", to: "RENDERED"},
	{from: "RENDERED", event: "E_RENDER_ERR", to: "FAILED"},
	{from: "RENDERED", event: "E_RENDER_OK", to: "GATED"},
	{from: "GATED", event: "E_GATE_HOLD", to: "HELD"},
	{from: "GATED", event: "E_GATE_REJECT", to: "FAILED"},
	{from: "GATED", event: "E_GATE_PASS", to: "PROMOTED"},
	{from: "GATED", event: "E_CAS_DRIFT", to: "RECOVERING"},
	{from: "HELD", event: "E_LEASE_RECLAIMED", to: "DISCOVERED"},
	{from: "HELD", event: "E_DISPATCH", to: "DISCOVERED"},
]

_allowedTransitionKeys:    [for t in #AllowedFSMTransitions {"\(t.from)|\(t.event)|\(t.to)"}]
_uniqueAllowedTransitions: true & list.UniqueItems(_allowedTransitionKeys)

#FSMTransition: close({
	from:       #FSMState
	event:      #FSMEvent
	to:         #FSMState
	observedAt: time.Time
	guard?:     #NonEmptyString
	reason?:    #NonEmptyString
	_allowed:   true & list.Contains(_allowedTransitionKeys, "\(from)|\(event)|\(to)")
	_orderedAt: time.FormatString("2006-01-02T15:04:05.000000000Z", time.Parse(time.RFC3339Nano, observedAt))
})

#ControlInvariants: close({
	readsAuthorityBeforeEvidence:          true
	writeOrderStrict:                      true
	nonSelfReferentialPublicationRevision: true
	terminalAndQualificationDecoupled:     true
	operationalFailureMapsToCoverageGap:   true
	fundingSignalsPriorityWeightOnly:      true
	pocHandoffLockedToProposed:            true
	redactionFailClosed:                   true
	runtimeAntiWindupOutOfGit:             true
})

#RunTelemetryReceipt: close({
	conversation_id:    #NonEmptyString
	prompt_digest:      #SHA256Hex
	surface:            "cli" | "desktop"
	semconv_schema_url: #SemconvSchemaURL
	redaction_clean:    true
	emitted_spans:      [...#NonEmptyString] & [_, ...]
	live_check_passed?: bool
})

#GateVerdictSummary: close({
	policyOK:            bool
	seedAdmitted:        bool
	cueVetOK:            bool
	weaverOK:            bool
	renderDeterministic: bool
	spanRedactionClean:  bool
	bundleIntegrityOK?:  bool
	implOK?:             bool
	mergeDecision?:      "ALLOW_MERGE" | "HOLD" | "REJECT"
	pocGateAdmitted?:    bool
})

#PlantState: close({
	let P = self
	state:               #FSMState
	authority_revision:  #CommitSHA
	subject_revision:    #CommitSHA
	terminal_state?:     #TerminalState
	qualification_state: #QualificationState
	previous_run?:       null | #RunID
	transitions:         [...#FSMTransition]
	invariants:          #ControlInvariants
	gates?:              #GateVerdictSummary
	telemetry?:          #RunTelemetryReceipt

	if len(P.transitions) > 0 {
		_endsAtState: true & (P.transitions[len(P.transitions)-1].to == P.state)
		_traceOrder: [for i, step in P.transitions if i > 0 {
			contiguous: true & (P.transitions[i-1].to == step.from)
			monotonic:  true & (P.transitions[i-1]._orderedAt <= step._orderedAt)
		}]
	}
	if P.state == "PROMOTED" {
		terminal_state!: "terminal_success" | "coverage_gap"
		gates!: {
			policyOK:            true
			seedAdmitted:        true
			cueVetOK:            true
			weaverOK:            true
			renderDeterministic: true
			spanRedactionClean:  true
			bundleIntegrityOK?:  true
			implOK?:             true
			mergeDecision?:      "ALLOW_MERGE"
		}
	}
	if P.state == "FAILED" {
		terminal_state!: "terminal_abort"
	}
	if P.state == "HELD" {
		terminal_state!: "terminal_deferred" | "coverage_gap"
	}
})

// Out-of-Git local runtime anti-windup ledger persisted outside the repository
// (e.g. $XDG_STATE_HOME/monitor/runtime-ledger/<task_id>.json under POSIX flock).
// Never committed to Git so runtime lease/retry/circuit state never collides with
// scheduledNotification.onNoChange: "suppress" or races on Git pushes.
#RuntimeAntiWindupState: close({
	let L = self
	storage:             "out-of-git-local-state"
	committedToGit:      false
	ledgerPathHint?:     #NonEmptyString
	task_id?:            #NonEmptyString
	activeLeaseRunID?:   #RunID
	leaseAcquiredAt?:    time.Time
	leaseExpiresAt?:     time.Time
	leaseTTLSeconds:     int & >=60 & <=7200
	maxRetries:          (int & >=0 & <=2) | *2
	retryCount:          int & >=0 & <=L.maxRetries
	circuitBreakerLimit: (int & >=1 & <=10) | *3
	consecutiveFailures: int & >=0
	circuitOpen:         bool
	lastUpdatedAt?:      time.Time

	// Whenever activeLeaseRunID is set, leaseExpiresAt MUST be set as an RFC3339
	// timestamp bounded by leaseTTLSeconds so a crashed run cannot deadlock HELD.
	if L.activeLeaseRunID != _|_ {
		leaseExpiresAt!: time.Time
		if L.leaseAcquiredAt != _|_ {
			let acquiredOrd = time.FormatString("2006-01-02T15:04:05.000000000Z", time.Parse(time.RFC3339Nano, L.leaseAcquiredAt))
			let expiresOrd = time.FormatString("2006-01-02T15:04:05.000000000Z", time.Parse(time.RFC3339Nano, L.leaseExpiresAt))
			_leaseWindowValid: true & (acquiredOrd < expiresOrd)
		}
	}
	if L.activeLeaseRunID == _|_ {
		leaseExpiresAt?: _|_
	}
	if L.consecutiveFailures >= L.circuitBreakerLimit {
		circuitOpen: true
	}
})
