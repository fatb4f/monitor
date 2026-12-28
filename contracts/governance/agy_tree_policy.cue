// Monitor-specific tree hygiene policy exported for `agy-admin guard seed --policy`.
// Matches agy-admin-golang contracts/tree/tree.cue:#TreePolicy while permitting
// github.com/fatb4f/monitor's repository roots and preserving secret/clean-tree bans.
package governance

#TreePolicy: close({
	allowedRoots:          [...string & !=""] & [_, ...]
	forbiddenPrefixes:     [...string & !=""]
	forbiddenFileNames:    [...string & !=""]
	forbiddenFilePrefixes: [...string & !=""]
	requireCleanWorktree:  bool
	requireTrackedOnly:    bool
})

monitorTreePolicy: #TreePolicy & {
	allowedRoots: [
		"AGENTS.md",
		"README.md",
		"academic",
		"contracts",
		"cue.mod",
		"landscape-schedule.cue",
		"monitoring",
		"monitoring.cue",
		"oss-landscapes",
		"projects",
		"python-stack",
		"registry.cue",
		"scripts",
		"semconv",
		"world",
		".agents",
		".github",
		".gitignore",
	]
	forbiddenPrefixes: [
		".agents/plugins.json",
		".passage/",
		".ssh/",
		"secrets/",
		".env/",
		"bin/",
		"semconv/dist/",
	]
	forbiddenFileNames: [
		".env",
		"id_rsa",
		"id_ed25519",
		".netrc",
	]
	forbiddenFilePrefixes: [
		".env.",
	]
	requireCleanWorktree: true
	requireTrackedOnly:   true
}
