package syntheticbase

import core "github.com/fatb4f/monitor/contracts/workers/upstream-monitor:upstreammonitor"

#ChannelRole: "primary" | "discovery" | "pinned_external_semantics"

#Channel: close({
	role:     #ChannelRole
	url:      #ExampleURL
	mode:     core.#ChannelMode
	required: bool
})

#Channels: [#ID]: [#ID]: #Channel

// Zero-network RFC 2606 *.example source catalog for deterministic validation,
// offline rendering, and cloneable production monitor scaffolding.
sources: #Channels & {
	"spec-authority": {
		releases: {
			role:     "primary"
			url:      "https://spec.synthetic.example/releases"
			mode:     "active-baseline"
			required: true
		}
		advisories: {
			role:     "primary"
			url:      "https://spec.synthetic.example/advisories"
			mode:     "release-watch"
			required: false
		}
	}
	"signal-feed": {
		announcements: {
			role:     "discovery"
			url:      "https://signals.synthetic.example/announcements"
			mode:     "forecast"
			required: false
		}
	}
	"pinned-schema": {
		contract: {
			role:     "pinned_external_semantics"
			url:      "https://schema.synthetic.example/v1/contract"
			mode:     "pinned-authority"
			required: true
		}
	}
}

// Every declared seed reference must resolve to an existing (source, channel) pair.
#SeedRef: #SourceChannel & or([
	for sourceID, channels in sources
	for channelID, _ in channels {
		{source: sourceID, channel: channelID}
	},
])

seedWatch: [#SeedRef, ...#SeedRef] & [
	{source: "spec-authority", channel: "releases"},
	{source: "spec-authority", channel: "advisories"},
	{source: "signal-feed", channel: "announcements"},
	{source: "pinned-schema", channel: "contract"},
]

sourcePolicy: close({
	zeroNetworkFixturesOnly:              true
	reservedDomainStandard:               "RFC 2606 (*.example)"
	upstreamEvidenceOnly:                 true
	channelNamesScopedBySource:           true
	pinnedExternalSemanticsNotAuthority:  true
	discoveryRequiresPrimaryForNonLead:   true
	discoveryForbiddenForTrendEndpoints:  true
	missingRequiredChannelBecomesGap:     true
	forbidCoercingOutageToUnchangedState: true
})
