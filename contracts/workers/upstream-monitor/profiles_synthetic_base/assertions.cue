package syntheticbase

forbiddenAttractors: [
	"real external network endpoints used in synthetic-base zero-network fixtures instead of RFC 2606 *.example",
	"synthetic-base registered as a production catalog leaf in monitoring.cue or registry.cue before cloning",
	"execution procedure or upstream evidence read before normative CUE contracts",
	"discovery channel record used as sole basis for a non-lead item or trend endpoint",
	"trend item citing duplicate origin, duplicate record, undated record, or non-chronological sourceDate",
	"empty items admitted with zero coverage gaps",
	"material coverage gap coerced into terminal_success or unchanged suppression",
	"terminal_state conflated with qualification_state",
	"non-contiguous, non-monotonic, or unadmitted Macro FSM transition accepted in plantState",
	"out-of-Git runtime anti-windup ledger committed into Git or missing leaseExpiresAt while activeLeaseRunID is set",
	"report.md or summary.md hand-edited instead of rendered deterministically via Weaver V2 MiniJinja",
	"unredacted GenAI prompt, completion, or tool-call argument payload leaked into telemetry or rendered artifacts",
	"publication_revision included inside manifest.json creating a Git hash cycle",
	"latest.json updated before manifest.json seals exact Git blob SHAs of report.md, summary.md, and evidence.json",
	"latest.json carrying publication_revision equal to authority_revision",
	"post-seal mutation of an immutable run directory under runs/<run_id>/",
	"funding or capital signals treated as substituting for admitted engineering mechanism or industrial problem evidence",
	"automated NLP or monitoring outputs promoted directly to prototype-ready instead of proposed poc-candidate",
]

validationAssertions: close({
	profileIDExact:                         true
	rfc2606ZeroNetworkSourcesOnly:          true
	geminiActuatorBound:                    true
	authorityBeforeEvidenceEnforced:        true
	primaryBasisEnforcedForNonLead:         true
	trendOriginAndChronologyEnforced:       true
	plantFSMClosedAndValidated:             true
	telemetryReceiptRedactionEnforced:      true
	renderContextClosedAndMatched:          true
	weaverV2DoubleRenderDeterministic:      true
	manifestV3OmitsPublicationRevision:     true
	pointerRequiresDistinctPublicationRev:  true
	sealedRunCrossArtifactParityEnforced:   true
	runtimeAntiWindupKeptOutOfGit:          true
	normalizedResultsIntegrityVerified:     true
	pocHandoffAndPromotionBoundaryVerified: true
})

validationPlan: close({
	commands: [
		"cue fmt --check contracts/workers/upstream-monitor/profiles_synthetic_base/*.cue",
		"cue vet -c=false ./contracts/workers/upstream-monitor/profiles_synthetic_base",
		"cue vet -c -d '#RunEvidence' ./contracts/workers/upstream-monitor/profiles_synthetic_base contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/synthetic-run.json",
		"cue vet -c -d '#RunEvidence' ./contracts/workers/upstream-monitor/profiles_synthetic_base contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/synthetic-run-blocked.json",
		"cue vet -c -d '#RuntimeAntiWindupState' ./contracts/workers/upstream-monitor:upstreammonitor contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/runtime-anti-windup-valid.json",
		"python3 scripts/render_run_bundle.py --profile-pkg ./contracts/workers/upstream-monitor/profiles_synthetic_base --evidence contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/synthetic-run.json --render-context-def '#RenderContext' --check-dir contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/expected",
		"python3 scripts/verify_run_bundle.py --bundle-dir <bundle_dir> --manifest contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/synthetic-manifest.json --pointer contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/synthetic-latest.json --profile-pkg ./contracts/workers/upstream-monitor/profiles_synthetic_base",
		"cue vet -c -d '#Run' ./monitoring/results contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/synthetic-result-run.json",
		"cue vet -c -d '#POCHandoffBundle' ./contracts/projects/engineering-pocs:engineeringpocs contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/synthetic-poc-handoff.json",
		"cue vet -c -d '#PrototypeReadyPromotionGate' ./contracts/projects/engineering-pocs:engineeringpocs contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/synthetic-poc-promote.json",
	]
	zeroNetworkGuarantee: "All sources, records, and verification fixtures use RFC 2606 *.example identifiers and local files so every gate runs deterministically offline."
})
