package results

import (
	"time"
	"list"
	catalog "github.com/fatb4f/monitor:monitor"
	daily "github.com/fatb4f/monitor/contracts/workers/upstream-monitor/profiles_cyber_incidents:cyberwatch"
)

// A replay of a week with no daily publications can only establish a gap.
// This identity never authorizes insertion into a daily #Run index.
#WeeklyGapPublication: {
	let W = self
	review: daily.#WeeklyReview & {
		runs:        []
		assessments: []
		gaps:        ["No sealed publication in this week. Daily coverage is unknown."]
		sources:     {misp: status: "read", stix: status: "read"}
	}
	let checked = #CyberWeeklyReview & {review: W.review, findings: []}
	qualification: checked.qualification
	let task = catalog.tasks[daily.weeklyTask]
	_binding: task & {
		agent:     "projects/cyber-incidents/.agents/ttp-review/AGENTS.md"
		authority: "contracts/workers/upstream-monitor/profiles_cyber_incidents/contract.cue"
		cadence:   {frequency: "weekly", weekday: "monday"}
	}
	_registered: [for target in ["global-cyber-incidents", "canadian-surveillance"] {
		bound: true & list.Contains([for l in catalog.monitoringCatalog.leaves if list.Contains(l.taskRefs, daily.weeklyTask) {
			// TODO(cue-fix): under the old semantics the embedding below closed the
			// enclosing struct when the comprehension fired; it no longer does.
			l.id...
		}], target)
	}]
	_monday: "Mon" & time.FormatString("Mon", time.Parse("2006-01-02", W.review.monday))
	identity: {
		let I = self
		schema:             "factory.cyber-weekly-gap/v1"
		taskID:             daily.weeklyTask
		reviewDate:         W.review.monday
		scope:              "qualification"
		streams:            {"global-major-cyber": "unknown", "canadian-surveillance": "unknown"}
		normalizerRevision: string & =~"^[0-9a-f]{40}$"
		nativeSHA256:       string & =~"^[0-9a-f]{64}$"
		qualifiedSHA256:    string & =~"^[0-9a-f]{64}$"
		publicationID:      "weekly-gap/v1/\(I.reviewDate)/\(I.normalizerRevision)/\(I.nativeSHA256)/\(I.qualifiedSHA256)"
	}
}
