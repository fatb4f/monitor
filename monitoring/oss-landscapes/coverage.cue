@extern(embed)

package coverage

import (
	"strings"
	oss "github.com/fatb4f/monitor/contracts/workers/upstream-monitor/profiles_oss_landscapes:ossmonitor"
)

// The directory records ARE the task inputs. No second hand-maintained list.
_records: _ @embed(glob=*/registration.json)
_records: [string]: oss.#Registration
landscapes: {
	for path, record in _records {
		// NOTE(cue-fix): the spread operator below may not be needed: it only matters
		// if the value is a closed struct, or closes a nested struct at a path which
		// the enclosing struct also declares.
		(strings.TrimSuffix(path, "/registration.json")): record...
	}
}
