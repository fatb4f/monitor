package standards

import (
	"list"
	oss "github.com/fatb4f/monitor/contracts/workers/upstream-monitor/profiles_oss_landscapes:ossmonitor"
)

// This leaf selects independent scopes from the existing weekly schedule.
// Source lists, history and comparison semantics stay with the OSS profile.
ids: ["mitre", "nist", "owasp", "oasis-open", "misp"]
#Scopes: {
	let S = self
	for key in ids {
		(key): (oss.#Registration & {
			// NOTE(cue-fix): the spread operator below may not be needed: it only matters
			// if the value is a closed struct, or closes a nested struct at a path which
			// the enclosing struct also declares.
			id: key...
		})...
		_request: true & list.Contains(S[key].requests, "security-standards-\(key)")
	}
}

policy: {
	access:              "public-read-only"
	acquisition:         ["published-reference", "sealed-watch"]
	reporting:           "aggregate"
	targeting:           false
	intrusiveCollection: false
}
