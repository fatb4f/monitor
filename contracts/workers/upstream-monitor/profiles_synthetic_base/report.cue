package syntheticbase

import (
	"time"
	core "github.com/fatb4f/monitor/contracts/workers/upstream-monitor:upstreammonitor"
)

#SemconvSchemaURL: "https://github.com/fatb4f/monitor/schemas/0.1.0"

// Closed render context matching scripts/render_run_bundle.py:build_render_context 100%.
#RenderContextProfile: close({
	id:          profile.id
	task:        #Text
	publication: profile.publication
	focus:       #Text
	api_version: #Text
	kind:        #Text
})

#RenderContextRun: close({
	run_id:              #RunID
	profile_id:          profile.id
	checked_at:          time.Time & =~"Z$"
	authority_revision:  core.#CommitSHA
	subject_revision:    core.#CommitSHA
	previous_run:        null | #RunID
	terminal_state:      core.#TerminalState
	qualification_state: core.#QualificationState
	fsm_state:           core.#FSMState
	resolved_count:      int & >=0
	gap_count:           int & >=0
	item_count:          int & >=0
	record_count:        int & >=0
})

#RenderContextTelemetry: close({
	conversation_id:    #Text
	prompt_digest:      core.#SHA256Hex
	surface:            "cli" | "desktop"
	semconv_schema_url: #SemconvSchemaURL
	redaction_clean:    true
	emitted_spans:      [core.#NonEmptyString, ...core.#NonEmptyString]
})

#RenderContextProvenance: close({
	profile_id:          profile.id
	run_id:              #RunID
	authority_revision:  core.#CommitSHA
	terminal_state:      core.#TerminalState
	qualification_state: core.#QualificationState
	semconv_schema_url:  #SemconvSchemaURL
	evidence_sha256:     core.#SHA256Hex
	redaction_clean:     true
})

#RenderContextItem: close({
	id:          #ID
	title:       #Text
	stream:      #Stream
	disposition: #Disposition
	decision:    core.#ImpactDecision
	severity:    core.#Severity
	summary:     #Text
	sources:     [...#ID]
	refs:        [#ID, ...#ID]
})

#RenderContextRecord: close({
	id:          #ID
	source:      #ID
	channel:     #ID
	origin:      #ID
	record:      #Text
	revision:    #Text
	selector:    #Text
	url:         #ExampleURL
	source_date: "" | #Day
})

#RenderContextCoverageGap: close({
	source:                #ID
	channel:               #ID
	severity:              "material" | "informational"
	invalidates_rationale: bool
	reason:                #Text
	next:                  #Text
})

#RenderContext: close({
	let C = self
	profile:       #RenderContextProfile
	run:           #RenderContextRun
	telemetry:     #RenderContextTelemetry
	provenance:    #RenderContextProvenance
	items:         [...#RenderContextItem]
	records:       [...#RenderContextRecord]
	coverage_gaps: [...#RenderContextCoverageGap]

	_runIDParity:              true & (C.provenance.run_id == C.run.run_id)
	_authorityRevisionParity:  true & (C.provenance.authority_revision == C.run.authority_revision)
	_terminalStateParity:      true & (C.provenance.terminal_state == C.run.terminal_state)
	_qualificationStateParity: true & (C.provenance.qualification_state == C.run.qualification_state)
	_semconvSchemaURLParity:   true & (C.provenance.semconv_schema_url == C.telemetry.semconv_schema_url)
	_itemCountParity:          true & (C.run.item_count == len(C.items))
	_recordCountParity:        true & (C.run.record_count == len(C.records))
	_gapCountParity:           true & (C.run.gap_count == len(C.coverage_gaps))
})

reportTemplate: close({
	filename:     "report.md"
	mediaType:    "text/markdown"
	renderer:     "weaver_v2_minijinja"
	templatePath: "semconv/templates/registry/report/report.md.j2"
	requiredSections: [
		"Provenance",
		"Run Identity & Authority",
		"Admitted Items",
		"Evidence Records",
		"Coverage Gaps",
		"Telemetry & Semconv Conformance",
	]
	requireDeterministicDoubleRender: true
	requireZeroHandEdit:              true
	requireSourceQualifiedRecords:    true
	requireExplicitCoverageGaps:      true
})

summaryTemplate: close({
	filename:     "summary.md"
	mediaType:    "text/markdown"
	renderer:     "weaver_v2_minijinja"
	templatePath: "semconv/templates/registry/report/summary.md.j2"
	requiredSections: [
		"Provenance",
		"Snapshot",
		"Item Highlights",
		"Coverage Gaps",
		"Telemetry & Semconv Summary",
	]
	requireDeterministicDoubleRender: true
	requireZeroHandEdit:              true
	requireMonitorState:              true
	requireQualificationState:        true
})

redactionPolicy: close({
	failClosed:            true
	enforcesSpanRedaction: true
	semconvSchemaURL:      #SemconvSchemaURL
	forbiddenKeys: [
		"gen_ai.prompt",
		"gen_ai.completion",
		"gen_ai.tool.call.arguments",
	]
	scanPreRenderInputs:  true
	scanPostRenderOutput: true
})
