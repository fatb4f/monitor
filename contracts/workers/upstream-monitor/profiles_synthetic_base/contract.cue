package syntheticbase

import (
	"list"
	"struct"
	"time"
	core "github.com/fatb4f/monitor/contracts/workers/upstream-monitor:upstreammonitor"
)

#ID:            string & =~"^[a-z0-9]+(-[a-z0-9]+)*$"
#ExampleURL:    string & =~"^https://([a-z0-9-]+\\.)+example(/[^[:space:]<>]*)?$"
#Text:          core.#NonEmptyString
#RunID:         core.#RunID
#Day:           string & =~"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"
#SourceChannel: {source: #ID, channel: #ID}
#Stream:        "baseline" | "changed" | "trend"
#Disposition:   "baseline" | "changed" | "lead"

profile: close({
	id:          "synthetic-base"
	task:        "projects.synthetic-monitor-template.upstream-monitor"
	authority:   "contracts/workers/upstream-monitor/profiles_synthetic_base/contract.cue"
	agent:       "projects/synthetic-monitor-template/.agents/AGENTS.md"
	publication: "projects/synthetic-monitor-template/upstream-monitor"
	focus:       "Zero-network canonical reference profile exercising Macro FSM, Weaver V2 MiniJinja rendering, V3 bundle sealing, and fail-closed redaction invariants"
	streams:     ["baseline", "changed", "trend"]
	actuator:    core.GeminiActuator
})

#Record: close({
	source:      #ID
	channel:     #ID
	origin:      #ID
	url:         #ExampleURL
	record:      #Text
	revision:    #Text
	selector:    #Text
	sourceDate?: #Day

	if sourceDate != _|_ {
		_validSourceDate: time.Parse("2006-01-02", sourceDate)
	}
})

#TrendSpan: close({
	indicator: #Text
	earlier:   #ID
	later:     #ID
	change:    #Text
})

#Item: close({
	stream:      #Stream
	disposition: #Disposition
	title:       #Text
	summary:     #Text
	decision:    core.#ImpactDecision
	severity:    core.#Severity
	sources?:    [#ID, ...#ID]
	refs:        [#ID, ...#ID] & list.UniqueItems()
	trend?:      #TrendSpan

	if stream == "baseline" {
		disposition: "baseline" | "lead"
		trend?:      _|_
	}
	if stream == "changed" {
		disposition: "changed" | "lead"
		trend?:      _|_
	}
	if stream == "trend" {
		disposition: "baseline" | "changed"
		trend!:      #TrendSpan
	}
})

#CoverageGap: close({
	source:               #ID
	channel:              #ID
	severity:             "material" | "informational"
	invalidatesRationale: bool
	reason:               #Text
	next:                 #Text
})

#RunEvidence: close({
	let E = self
	schema:              "factory.synthetic-base.upstream-watch/v1"
	profile_id:          profile.id
	run_id:              #RunID
	checkedAt:           time.Time & =~"Z$"
	authority_revision:  core.#CommitSHA
	subject_revision:    core.#CommitSHA
	previous_run:        null | #RunID
	terminal_state:      core.#TerminalState
	qualification_state: core.#QualificationState
	additionalSources?:  #Channels
	records: [#ID]: #Record
	items: [#ID]:   #Item
	coverageGaps: [...#CoverageGap]
	plantState: core.#PlantState & {
		authority_revision:  E.authority_revision
		subject_revision:    E.subject_revision
		terminal_state:      E.terminal_state
		qualification_state: E.qualification_state
		previous_run:        E.previous_run
	}
	telemetry: core.#RunTelemetryReceipt & {
		redaction_clean:    true
		semconv_schema_url: #SemconvSchemaURL
	}

	_validRunID: time.Parse("20060102T150405Z", E.run_id)
	if E.previous_run != null {
		_validPrevRunID: time.Parse("20060102T150405Z", E.previous_run)
		_orderedRunID:   true & (E.previous_run < E.run_id)
	}

	if len(E.coverageGaps) == 0 {
		items: struct.MinFields(1)
	}

	let materialGaps = [for g in E.coverageGaps if g.severity == "material" {g}]
	let invalidatingGaps = [for g in E.coverageGaps if g.invalidatesRationale {g}]
	if len(materialGaps) > 0 {
		terminal_state: "coverage_gap"
	}
	if E.plantState.state == "PROMOTED" {
		_noInvalidatingGaps: true & (len(invalidatingGaps) == 0)
	}

	let extraSources = {
		if E.additionalSources != _|_ {
			E.additionalSources
		}
	}
	let catalog = sources & extraSources
	let sourceNames = [for s, _ in catalog {s}]
	let recordIDs = [for id, _ in E.records {id}]
	let roles = {
		for id, r in E.records {
			(id): catalog[r.source][r.channel].role
		}
	}

	_recordChecks: {
		for recID, r in E.records {
			(recID): {
				sourceKnown:  true & list.Contains(sourceNames, r.source)
				channelKnown: true & list.Contains([for ch, _ in catalog[r.source] {ch}], r.channel)
			}
		}
	}

	_gapChecks: [
		for g in E.coverageGaps {
			sourceKnown:  true & list.Contains(sourceNames, g.source)
			channelKnown: true & list.Contains([for ch, _ in catalog[g.source] {ch}], g.channel)
		},
	]

	_itemChecks: {
		for itemID, item in E.items {
			(itemID): {
				refsExist: [for ref in item.refs {true & list.Contains(recordIDs, ref)}]
				if item.sources != _|_ {
					sourcesKnown: [for s in item.sources {true & list.Contains(sourceNames, s)}]
				}
				if item.disposition != "lead" {
					primaryBasis: [for ref in item.refs {true & (roles[ref] != "discovery")}]
				}
				if item.stream == "trend" {
					let t = item.trend
					let earlier = E.records[t.earlier]
					let later = E.records[t.later]
					earlierExists:       true & list.Contains(recordIDs, t.earlier)
					laterExists:         true & list.Contains(recordIDs, t.later)
					earlierInRefs:       true & list.Contains(item.refs, t.earlier)
					laterInRefs:         true & list.Contains(item.refs, t.later)
					earlierPrimaryBasis: true & (roles[t.earlier] != "discovery")
					laterPrimaryBasis:   true & (roles[t.later] != "discovery")
					earlierDated:        true & list.Contains([for f, _ in earlier {f}], "sourceDate")
					laterDated:          true & list.Contains([for f, _ in later {f}], "sourceDate")
					chronological:       true & (earlier.sourceDate < later.sourceDate)
					distinctOrigin:      true & (earlier.origin != later.origin)
					distinctRecord:      true & (earlier.record != later.record)
				}
			}
		}
	}
})

#Manifest: core.#RunBundleManifestV3 & {
	let M = self
	profile_id:  profile.id
	run_id:      #RunID
	_validRunID: time.Parse("20060102T150405Z", M.run_id)
	artifacts: [
		{kind: "report", filename: "report.md", mediaType: "text/markdown", gitBlobSHA: core.#GitObjectSHA},
		{kind: "summary", filename: "summary.md", mediaType: "text/markdown", gitBlobSHA: core.#GitObjectSHA},
		{kind: "evidence", filename: "evidence.json", mediaType: "application/json", gitBlobSHA: core.#GitObjectSHA},
	]
}

#Pointer: core.#LatestRunPointer & {
	let P = self
	profile_id:            profile.id
	run_id:                #RunID
	_validRunID:           time.Parse("20060102T150405Z", P.run_id)
	bundle_path:           "\(profile.publication)/runs/\(P.run_id)"
	manifest_path:         "\(P.bundle_path)/manifest.json"
	authority_revision!:   core.#CommitSHA
	publication_revision!: core.#CommitSHA
	_nonSelfReferential:   true & (P.publication_revision != P.authority_revision)
}

#SealedRun: close({
	let S = self
	evidence: #RunEvidence
	manifest: #Manifest
	pointer:  #Pointer

	_runIDParity:              true & (S.evidence.run_id == S.manifest.run_id) & (S.manifest.run_id == S.pointer.run_id)
	_profileIDParity:          true & (S.evidence.profile_id == S.manifest.profile_id) & (S.manifest.profile_id == S.pointer.profile_id)
	_authorityRevisionParity:  true & (S.evidence.authority_revision == S.manifest.authority_revision) & (S.manifest.authority_revision == S.pointer.authority_revision)
	_subjectRevisionParity:    true & (S.evidence.subject_revision == S.manifest.subject_revision)
	_terminalStateParity:      true & (S.evidence.terminal_state == S.manifest.terminal_state)
	_qualificationStateParity: true & (S.evidence.qualification_state == S.manifest.qualification_state)
	_nonSelfReferentialSeal:   true & (S.pointer.publication_revision != S.pointer.authority_revision) & (S.pointer.publication_revision != S.manifest.authority_revision)
})

_exportProfile:              profile
_exportSources:              sources
_exportSeedWatch:            seedWatch
_exportSourcePolicy:         sourcePolicy
_exportReportTemplate:       reportTemplate
_exportSummaryTemplate:      summaryTemplate
_exportRedactionPolicy:      redactionPolicy
_exportPublicationPlan:      publicationPlan
_exportPublicationAdmission: publicationAdmission
_exportForbiddenAttractors:  forbiddenAttractors
_exportValidationAssertions: validationAssertions
_exportValidationPlan:       validationPlan

publicContract: close({
	apiVersion:           "factory.upstream-monitor.synthetic-base/v1"
	kind:                 "SyntheticBaseUpstreamMonitorProfile"
	operational:          true
	profile:              _exportProfile
	sources:              _exportSources
	seedWatch:            _exportSeedWatch
	sourcePolicy:         _exportSourcePolicy
	actuator:             core.GeminiActuator
	controlInvariants:    core.#ControlInvariants
	reportTemplate:       _exportReportTemplate
	summaryTemplate:      _exportSummaryTemplate
	redactionPolicy:      _exportRedactionPolicy
	publicationPlan:      _exportPublicationPlan
	publicationAdmission: _exportPublicationAdmission
	forbiddenAttractors:  _exportForbiddenAttractors
	validationAssertions: _exportValidationAssertions
	validationPlan:       _exportValidationPlan
})
