package results

import (
	"list"
	catalog "github.com/fatb4f/monitor:monitor"
	signals "github.com/fatb4f/monitor/contracts/world/industrial-signals:industrialsignals"
)

#OutcomeGap: {
	"source-unavailable":                    "source-unavailable"
	"source-inaccessible":                   "source-inaccessible"
	"source-machine-unreadable":             "machine-unreadable"
	"record-acquired-identity-unresolved":   "identity-unresolved"
	"record-acquired-evidence-insufficient": "other" | "relationship-unresolved"
	"expected-follow-through-unavailable":   "follow-through-missing"
}

// An event-watch manifest is the domain's admitted record. An applicable
// channel and its acquisition outcome still have to support each observation.
#IndustrialSignals: {
	let W = self
	target:   "industrial-signals"
	artifact: #RunFields.artifact
	manifest: signals.#RunManifest
	_phase:   "event-watch" & signals.contract.execution.phase
	_task: catalog.tasks["world.industrial-signals.monitor"] & {
		authority: "contracts/world/industrial-signals/contract.cue"
		agent:     "world/industrial-signals/.agents/AGENTS.md"
	}
	let m = W.manifest
	_recordPublishers: {for event in m.events {
		let p = event.provenance
		(p.source): (p.channel): (p.recordID): (p.revision): (p.publisher & #Text)...
	}}
	_attempts: [for a in m.acquisition {
		let source = signals.industrialSources[a.source]
		channel: true & list.Contains([for key, _ in source.channels {
			// TODO(cue-fix): under the old semantics the embedding below closed the
			// enclosing struct when the comprehension fired; it no longer does.
			key...
		}], a.channel)
		mode: true & list.Contains(source.acquisition.modes, a.mode)
		beforeGeneration: true & ((#UTCOrder & {
			// NOTE(cue-fix): the spread operator below may not be needed: it only matters
			// if the value is a closed struct, or closes a nested struct at a path which
			// the enclosing struct also declares.
			input: a.acquiredAt...
		}).value <= (#UTCOrder & {
			// NOTE(cue-fix): the spread operator below may not be needed: it only matters
			// if the value is a closed struct, or closes a nested struct at a path which
			// the enclosing struct also declares.
			input: m.generatedAt...
		}).value)
		if a.outcome != "record-acquired" {
			let gaps = [for g in m.coverageGaps
			if g.source != _|_ && g.channel != _|_ && g.gapKind != _|_
			if g.source == a.source && g.channel == a.channel
			if (g.gapKind & #OutcomeGap[a.outcome]) != _|_
			if (a.gapKind & g.gapKind) != _|_ || a.gapKind == _|_
			if a.followThroughStage == _|_ || (a.followThroughStage & g.followThroughStage) != _|_ {
				// TODO(cue-fix): under the old semantics the embedding below closed the
				// enclosing struct when the comprehension fired; it no longer does.
				g...
			}]
			gapRecorded: true & (len(gaps) > 0)
		}
	}]
	_gaps: [for g in m.coverageGaps {
		id:          g.id & #Text
		description: g.description & #Text
		if g.source != _|_ && g.channel != _|_ {
			channel: true & list.Contains([for key, _ in signals.industrialSources[g.source].channels {
				// TODO(cue-fix): under the old semantics the embedding below closed the
				// enclosing struct when the comprehension fired; it no longer does.
				key...
			}], g.channel)
		}
	}]
	_gapsUnique: true & list.UniqueItems([for g in m.coverageGaps {
		// TODO(cue-fix): under the old semantics the embedding below closed the
		// enclosing struct when the comprehension fired; it no longer does.
		g.id...
	}])
	// A failure to acquire all selected channels cannot establish an empty successful watch.
	let successful = [for a in m.acquisition if a.outcome == "record-acquired" {
		// TODO(cue-fix): under the old semantics the embedding below closed the
		// enclosing struct when the comprehension fired; it no longer does.
		a...
	}]
	_attempted:         true & (len(m.acquisition) > 0)
	_emptyWatchOutcome: true & (len(successful) > 0 || m.outcome == "source_gap")
	_noEventsNoGaps:    true & (m.outcome != "no_material_events" || len(m.coverageGaps) == 0)
	_partialHasGaps:    true & (len(successful) >= len(m.acquisition) || len(m.coverageGaps) > 0)

	run: #RegisteredRun & {
		schemaVersion:   "factory.monitoring-run/v1"
		taskID:          W._task.id
		targetID:        W.target
		runID:           m.runID
		upstreamOutcome: m.outcome
		generatedAt:     m.generatedAt
		artifact:        W.artifact
		publication:     "admitted"
		industrial: {
			providers: {for a in m.acquisition {
				let src = signals.industrialSources[a.source]
				if src.acquisition.provider != _|_ {
					// NOTE(cue-fix): the spread operator below may not be needed: it only matters
					// if the value is a closed struct, or closes a nested struct at a path which
					// the enclosing struct also declares.
					(a.source): src.acquisition.provider...
				}
			}}
			acquisition:  m.acquisition
			coverageGaps: m.coverageGaps
		}
		gaps: [for g in m.coverageGaps {"\(g.id) — \(g.description)"}]
		if len(successful) == 0 {coverage: "blocked"}
		if len(successful) > 0 && len(m.coverageGaps) > 0 {coverage: "partial"}
		if len(successful) > 0 && len(m.coverageGaps) == 0 {coverage: "complete"}
		results: [for i, event in m.events {
			let p = event.provenance
			let ch = signals.industrialSources[p.source].channels[p.channel]
			_use: ch.admissionUse & "source-qualified-candidate"
			if ch.expectedDetails != _|_ {_detailAllowed: true & list.Contains(ch.expectedDetails, event.detail.kind)}

			_inTime: true & ((#EarliestObservationOrder & {
				// NOTE(cue-fix): the spread operator below may not be needed: it only matters
				// if the value is a closed struct, or closes a nested struct at a path which
				// the enclosing struct also declares.
				input: p.observedAt...
			}).value <= (#UTCOrder & {
				// NOTE(cue-fix): the spread operator below may not be needed: it only matters
				// if the value is a closed struct, or closes a nested struct at a path which
				// the enclosing struct also declares.
				input: p.acquiredAt...
			}).value)
			let matching = [
				for a in successful
				if a.source == p.source && a.channel == p.channel
				if a.recordID != _|_ && a.revision != _|_ && a.observedSurface != _|_
				if a.recordID == p.recordID && a.revision == p.revision
				if a.observedSurface == p.observedSurface && a.acquiredAt == p.acquiredAt {
					// TODO(cue-fix): under the old semantics the embedding below closed the
					// enclosing struct when the comprehension fired; it no longer does.
					a...
				},
			]
			_attemptCount:    1 & len(matching)
			schemaVersion:    "factory.monitoring-result/v1"
			itemID:           event.id
			kind:             "observation"
			assessment:       "unassessed"
			title:            event.headline
			summary:          event.headline
			observedAt:       p.observedAt
			industrialDetail: event.detail
			source: {
				family:     p.source
				publisher:  p.publisher
				channel:    p.channel
				recordID:   p.recordID
				uri:        p.recordID & #URL
				revision:   p.revision
				acquiredAt: p.acquiredAt
			}
			evidence: [{
				// NOTE(cue-fix): the spread operator below may not be needed: it only matters
				// if the value is a closed struct, or closes a nested struct at a path which
				// the enclosing struct also declares.
				uri:     W.artifact.uri...
				locator: "/events/\(i)"
				role:    "basis"
			}]
		}]
	}
}

// These diagnostic codes describe missing inputs independently. The publication
// path always vets the full domain manifest and mapping, even when no gap is listed.
#IndustrialSignalInputs: {
	manifest: signals.#RunManifest
	reasons: [
		if manifest.acquisition == _|_ {"missing-acquisition-attempts"},
		for e in manifest.events if e.provenance.recordID !~ "^https?://" {"missing-source-uri"},
		for e in manifest.events if e.provenance.observedAt == _|_ {"missing-observation-time"},
		for e in manifest.events
		if !list.Contains([for source, s in signals.industrialSources for channel, _ in s.channels {"\(source)/\(channel)"}], "\(e.provenance.source)/\(e.provenance.channel)") {"unregistered-source-channel"},
	]
}
