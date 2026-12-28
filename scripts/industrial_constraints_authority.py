"""Resolve the native event-watch authority from its declared original Git tree."""

import json
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

# Historical pre-extraction contract revisions imported verbatim from
# fatb4f/factory@9235fd4. Only these explicit origin revisions may fall back
# to the committed tree's contracts/world/industrial-constraints snapshot when
# the standalone monitor repository does not contain factory's prior Git graph.
FACTORY_ORIGIN_CONTRACT_REVISIONS = frozenset({
    "78fc67411aad8f1a6a47d2d71898e98900d574d5",
    "ac5721ecc3e19167757ef0c4be686d0863604418",
    "7580eb3a8a7302d9e1b63e217742fcc0bace3892",
    "3fdc4f9b3f4f8c5bc8b838deadc7d32f74d48f01",
    "b5aef69c512e17d111a496ded80b1a8a32ce7e39",
})


def verify_contract_revision(repo, manifest, tree, evidence, *, retained=False):
    directory = "contracts/world/industrial-constraints"
    revision = manifest["contractRevision"]
    if manifest["contractPath"] != f"{directory}/contract.cue" or not re.fullmatch("[0-9a-f]{40}", revision):
        raise ValueError("invalid native contract reference")
    env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
    env.update(GIT_NO_REPLACE_OBJECTS="1", GIT_GRAFT_FILE=os.devnull, GIT_NO_LAZY_FETCH="1")

    def git(*args):
        return subprocess.check_output(["git", "-c", "advice.graftFileDeprecated=false", *args], cwd=repo, env=env)

    exists = subprocess.run(
        ["git", "-c", "advice.graftFileDeprecated=false", "cat-file", "-e", revision],
        cwd=repo, env=env, capture_output=True,
    ).returncode == 0

    if exists:
        if retained and git("cat-file", "-t", revision).strip() == b"blob":
            # A seal may identify contract.cue by blob rather than commit.
            if git("rev-parse", f"{tree}:{manifest['contractPath']}").decode().strip() != revision:
                raise ValueError("declared contract blob differs from the sealed tree")
            revision = tree
        git("merge-base", "--is-ancestor", revision, tree)
    elif retained and revision in FACTORY_ORIGIN_CONTRACT_REVISIONS:
        revision = tree
    else:
        raise ValueError(f"unknown native contract revision: {revision}")

    with TemporaryDirectory() as temp:
        root = Path(temp)
        files = []
        for entry in git("ls-tree", "-z", f"{revision}:{directory}").split(b"\0"):
            if not entry:
                continue
            metadata, raw_name = entry.split(b"\t", 1)
            name = os.fsdecode(raw_name)
            if not name.endswith(".cue"):
                continue
            mode, kind, oid = metadata.decode().split()
            if kind != "blob" or mode != "100644":
                raise ValueError("unexpected native contract object")
            (root / name).write_bytes(git("cat-file", "blob", oid))
            files.append(name)
        if "contract.cue" not in files:
            raise ValueError("native contract file missing at declared revision")
        (root / "cue.mod").mkdir()
        (root / "cue.mod/module.cue").write_bytes(git("cat-file", "blob", f"{revision}:cue.mod/module.cue"))
        cue_env = {**os.environ, "CUE_REGISTRY": "none"}
        authority = subprocess.check_output(
            [os.environ.get("CUE_BIN", "cue"), "export", *files, "-e", "{id: contract.id, phase: contract.execution.phase}"],
            cwd=root, env=cue_env,
        )
        if json.loads(authority) != {"id": "world.industrial-constraints", "phase": manifest["phase"]}:
            raise ValueError("native phase or domain differs at declared revision")
        payload = {"manifest": manifest, "evidence": evidence}
        qualified = subprocess.check_output(
            [os.environ.get("CUE_BIN", "cue"), "export", *files, "json:", "-", "-d",
             "{manifest: #EventWatchRunManifest, evidence: [...#EventWatchEvidenceRecord]}"],
            cwd=root, env=cue_env, input=json.dumps(payload, allow_nan=False).encode(),
        )
        if json.loads(qualified) != payload:
            raise ValueError("incomplete manifest or evidence at declared native revision")
