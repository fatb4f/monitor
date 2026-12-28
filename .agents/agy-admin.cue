// Per-workspace agy-admin guard policy overlay for github.com/fatb4f/monitor.
// Validated fail-closed against agy-admin's embedded CUE v0.18.1 #WorkspacePolicyOverlay.
// MUST remain CUE v0.18.1-compatible (plain literals only; no @version(v0.19.0) or v0.19-only constructs) while agy-admin-golang stays on embedded v0.18.1.
// Run: agy-admin policy check --workspace .

maxTurnInvocations: 25
maxSwarmSteps:      80
maxSubagents:       3
maxReadLines:       300
largeFileBytes:     32768
disableSubagentMcp: true
gdriveMode:         "readonly-only"

blockedCommands: [
	{
		id:       "block-force-push"
		pattern:  "git\\s+push\\b.*(--force|-f\\b|--force-with-lease)"
		decision: "deny"
		reason:   "Force pushes are disallowed in github.com/fatb4f/monitor."
	},
	{
		id:       "block-hard-reset"
		pattern:  "git\\s+reset\\s+--hard\\b"
		decision: "deny"
		reason:   "Destructive git reset --hard is disallowed; use isolated worktrees."
	},
	{
		id:       "block-clean-fdx"
		pattern:  "git\\s+clean\\s+-[a-zA-Z]*f[a-zA-Z]*d"
		decision: "deny"
		reason:   "Destructive git clean -fd is disallowed."
	},
]
