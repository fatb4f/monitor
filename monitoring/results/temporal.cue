package results

import "time"

// Fixed-width UTC strings compare chronologically across offsets and fractions.
#UTCOrder: {
	input: time.Time
	value: time.FormatString("2006-01-02T15:04:05.000000000Z", time.Parse(time.RFC3339Nano, input))
}

// A day has no source timezone. Compare the earliest possible civil instant
// (+14:00) without assigning an invented instant to the published result.
#EarliestObservationOrder: {
	let O = self
	input:     time.Time | #Day
	_earliest: #UTCOrder
	if len(input) == 10 {_earliest: input: "\(O.input)T00:00:00+14:00"}
	if len(input) != 10 {
		_earliest: {
			// NOTE(cue-fix): the spread operator below may not be needed: it only matters
			// if the value is a closed struct, or closes a nested struct at a path which
			// the enclosing struct also declares.
			input: O.input...
		}
	}
	value: _earliest.value
}
