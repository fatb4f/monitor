package syntheticbase

publicationPlan: close({
	repository: "fatb4f/monitor"
	root:       "projects/synthetic-monitor-template/upstream-monitor"
	bundle: close({
		directoryPattern: "projects/synthetic-monitor-template/upstream-monitor/runs/<run_id>/"
		artifacts: close({
			report:   {filename: "report.md", mediaType: "text/markdown"}
			summary:  {filename: "summary.md", mediaType: "text/markdown"}
			evidence: {filename: "evidence.json", mediaType: "application/json"}
		})
		manifest: close({
			filename:                  "manifest.json"
			mediaType:                 "application/json"
			apiVersion:                "factory.upstream-monitor.run-bundle/v3"
			kind:                      "UpstreamMonitorRunBundle"
			profile_id:                "synthetic-base"
			requireAuthorityRevision:  true
			requireSubjectRevision:    true
			requireQualificationState: true
			forbidPublicationRevision: true
			blobHashAlgorithm:         "git-blob-sha1"
		})
		exportUnit: "directory"
		immutable:  true
	})
	latestPointer: close({
		path:                               "projects/synthetic-monitor-template/upstream-monitor/latest.json"
		mediaType:                          "application/json"
		apiVersion:                         "factory.upstream-monitor.latest-run/v2"
		kind:                               "LatestUpstreamMonitorRun"
		recordAuthorityRevision:            true
		recordPublicationRevision:          true
		requirePublicationRevisionDistinct: true
		publicationRevisionMeaning:         "commit that seals manifest.json; must differ from authority_revision and never self-reference the latest-pointer commit"
	})
	writeOrder: [
		"report.md",
		"summary.md",
		"evidence.json",
		"manifest.json",
		"latest.json",
	]
	requireAuthorityRead:                                        true
	requireRequiredSourcesResolvedOrExplicitlyUnresolved:        true
	requireDeterministicWeaverRender:                            true
	requireRunBundle:                                            true
	requireBundleManifestLast:                                   true
	requireLatestPointerAfterManifest:                           true
	requireAuthorityRevisionFromPrePublicationAuthoritySnapshot: true
	requirePublicationRevisionFromManifestSealCommit:            true
	forbidPublicationRevisionInManifest:                         true
	forbidSelfReferentialLatestPointerRevision:                  true
	forbidRunArtifactsOutsideBundle:                             true
	forbidMutableLatestArtifactCopies:                           true
	forbidPostSealMutation:                                      true
})

publicationAdmission: close({
	runBundleEnabled:           true
	evidenceEnabled:            true
	summariesEnabled:           true
	manifestsEnabled:           true
	latestPointersEnabled:      true
	requireOperationalContract: true
	requireWeaverV2Renderer:    true
	requireCompleteBundle:      true
	requireSealedRunVet:        true
	requireCleanRedaction:      true
})
