package monitoring

import state "github.com/fatb4f/monitor/contracts/state"

// Project-local worktree profile for the Montréal maker resources leaf.
worktreeProfile: state.#ProjectWorktreeProfile & {
	project: "monitoring"
	checkout: {
		sparseDirs: ["monitoring", "cue.mod", "contracts/architecture", "contracts/state", "python-stack"]
		requiredFiles: [
			"AGENTS.md",
			"monitoring/AGENTS.md",
			"monitoring/contract.cue",
			"monitoring/worktree.cue",
			"monitoring/montreal-maker-resources/contract.cue",
			"monitoring/montreal-maker-resources/sources.cue",
			"monitoring/montreal-maker-resources/profile.cue",
			"monitoring/tests/check_montreal_maker_resources.py",
			"cue.mod/module.cue",
			"contracts/state/project-worktree.cue",
			"contracts/state/tracker.cue",
			"python-stack/packaging.cue",
			"python-stack/project_to_toml.py",
		]
	}
	environment: projectDirectory: "monitoring/montreal-maker-resources"
}
