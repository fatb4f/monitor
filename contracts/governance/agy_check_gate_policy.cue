// Monitor-specific CI check gate policy exported for `agy-admin guard merge --policy`.
// Matches agy-admin-golang contracts/ci/ci.cue:#CheckGatePolicy and binds the
// repository's required GitHub Actions check context (`validate`).
package governance

#MergeMethod: "merge" | "squash" | "rebase"

#CheckGatePolicy: close({
	requiredContexts:             [...string & !=""] & [_, ...]
	requireAllObservedChecksPass: bool
	requireStrictUpToDate:        bool
	requireBranchProtection:      bool
	requireConversationResolved:  bool
	requireLinearHistory:         bool
	requireSignedCommits:         bool
	requireAdminEnforced:         bool
	minApprovingReviews:          int & >=1
	requireLastPushApproval:      bool
	disallowDraft:                bool
	requireNoChangesRequested:    bool
	requireTelemetrySignOff:      bool
	requireRedactionClean:        bool
	allowedMergeMethods:          [...#MergeMethod] & [_, ...]
	expectedChecksExitCode:       0
})

monitorCheckGatePolicy: #CheckGatePolicy & {
	requiredContexts:             ["validate"]
	requireAllObservedChecksPass: true
	requireStrictUpToDate:        true
	requireBranchProtection:      true
	requireConversationResolved:  true
	requireLinearHistory:         false
	requireSignedCommits:         false
	requireAdminEnforced:         true
	minApprovingReviews:          1
	requireLastPushApproval:      true
	disallowDraft:                true
	requireNoChangesRequested:    true
	requireTelemetrySignOff:      true
	requireRedactionClean:        true
	allowedMergeMethods:          ["merge"]
	expectedChecksExitCode:       0
}
