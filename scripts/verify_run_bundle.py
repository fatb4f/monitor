#!/usr/bin/env python3
"""Verify G7 #RunBundleManifestV3 run bundles, Git blob SHAs, pointers, and #SealedRun.

Dedicated verifier for upstream-monitor directory bundles (separate from G8
`scripts/artifact_integrity.py` which verifies SHA-256 role-to-filename dicts).
"""

from __future__ import annotations

import argparse
from hashlib import sha1
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
from tempfile import TemporaryDirectory
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[1]
MIN_CUE_VERSION = (0, 19, 0)
REQUIRED_ARTIFACT_KINDS = frozenset({"report", "summary", "evidence"})
HEX40_RE = re.compile(r"^[0-9a-f]{40}$")
MANIFEST_API_VERSION = "factory.upstream-monitor.run-bundle/v3"
MANIFEST_KIND = "UpstreamMonitorRunBundle"
POINTER_API_VERSION = "factory.upstream-monitor.latest-run/v2"
POINTER_KIND = "LatestUpstreamMonitorRun"


class BundleVerificationError(RuntimeError):
    """Fail-closed run bundle verification error."""


def _unique_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    obj: dict[str, Any] = {}
    for key, value in pairs:
        if key in obj:
            raise BundleVerificationError(f"duplicate JSON key: {key!r}")
        obj[key] = value
    return obj


def _reject_nonfinite(token: str) -> Any:
    raise BundleVerificationError(f"non-finite JSON constant rejected: {token!r}")


def _load_strict_json(raw: bytes, label: str) -> Any:
    try:
        return json.loads(
            raw.decode("utf-8"),
            object_pairs_hook=_unique_object,
            parse_constant=_reject_nonfinite,
        )
    except BundleVerificationError:
        raise
    except Exception as exc:
        raise BundleVerificationError(f"invalid JSON in {label}: {exc}") from exc


def _read_regular_file(path: Path) -> bytes:
    if path.is_symlink():
        raise BundleVerificationError(f"symlink rejected: {path}")
    resolved_parent = path.parent.resolve()
    if not resolved_parent.is_dir():
        raise BundleVerificationError(f"directory does not exist: {path.parent}")
    dir_fd = os.open(resolved_parent, os.O_DIRECTORY | os.O_RDONLY)
    try:
        fd = os.open(path.name, os.O_RDONLY | os.O_NOFOLLOW, dir_fd=dir_fd)
        with os.fdopen(fd, "rb") as stream:
            mode = os.fstat(stream.fileno()).st_mode
            if not stat.S_ISREG(mode):
                raise BundleVerificationError(f"not a regular file: {path}")
            return stream.read()
    except OSError as exc:
        raise BundleVerificationError(f"unable to read regular file {path}: {exc}") from exc
    finally:
        os.close(dir_fd)


def _read_bundle_artifact(bundle_fd: int, bundle_dir: Path, filename: str) -> bytes:
    if not isinstance(filename, str) or not filename:
        raise BundleVerificationError("artifact filename must be a non-empty string")
    if "\x00" in filename or "/" in filename or "\\" in filename or filename in (".", ".."):
        raise BundleVerificationError(
            f"artifact filename must stay directly inside bundle directory (traversal rejected): {filename!r}"
        )
    try:
        fd = os.open(filename, os.O_RDONLY | os.O_NOFOLLOW, dir_fd=bundle_fd)
    except OSError as exc:
        raise BundleVerificationError(
            f"artifact missing or symlink rejected in {bundle_dir}: {filename!r} ({exc})"
        ) from exc
    with os.fdopen(fd, "rb") as stream:
        mode = os.fstat(stream.fileno()).st_mode
        if not stat.S_ISREG(mode):
            raise BundleVerificationError(f"artifact is not a regular file: {filename!r}")
        return stream.read()


def git_blob_sha1(data: bytes) -> str:
    header = f"blob {len(data)}\0".encode("ascii")
    return sha1(header + data).hexdigest()


def _parse_version(text: str, pattern: str) -> tuple[int, int, int] | None:
    match = re.search(pattern, text)
    if not match:
        return None
    return (int(match.group(1)), int(match.group(2)), int(match.group(3)))


def resolve_cue_bin() -> str:
    env_val = os.environ.get("CUE_BIN", "").strip()
    candidates: list[Path] = []
    if env_val:
        p = Path(env_val)
        if p.is_file() and os.access(p, os.X_OK):
            candidates = [p]
        else:
            which = shutil.which(env_val)
            if which:
                candidates = [Path(which)]
            else:
                raise BundleVerificationError(
                    f"CUE_BIN is set to {env_val!r} but is not executable"
                )
    else:
        home = Path.home()
        search_dirs: list[Path] = []
        if os.environ.get("GOBIN"):
            search_dirs.append(Path(os.environ["GOBIN"]))
        search_dirs.extend([
            home / ".local" / "share" / "go" / "bin",
            home / ".local" / "bin",
        ])
        for entry in os.environ.get("PATH", "").split(os.pathsep):
            if entry:
                search_dirs.append(Path(entry))
        seen: set[Path] = set()
        for directory in search_dirs:
            candidate = directory / "cue"
            try:
                resolved = candidate.resolve()
            except OSError:
                continue
            if resolved in seen:
                continue
            if candidate.is_file() and os.access(candidate, os.X_OK):
                seen.add(resolved)
                candidates.append(candidate)

    checked: list[str] = []
    for candidate in candidates:
        proc = subprocess.run(
            [str(candidate), "version"],
            capture_output=True,
            text=True,
            check=False,
        )
        out = proc.stdout + "\n" + proc.stderr
        ver = _parse_version(out, r"CUE language version v(\d+)\.(\d+)\.(\d+)")
        if ver is None:
            ver = _parse_version(out, r"cue version v(\d+)\.(\d+)\.(\d+)")
        checked.append(f"{candidate} ({ver})")
        if proc.returncode == 0 and ver is not None and ver >= MIN_CUE_VERSION:
            return str(candidate)
    raise BundleVerificationError(
        f"CUE >= v{'.'.join(map(str, MIN_CUE_VERSION))} not found; checked: {', '.join(checked) or 'none'}"
    )


def _require_non_empty_str(obj: dict[str, Any], field: str, label: str) -> str:
    val = obj.get(field)
    if not isinstance(val, str) or not val:
        raise BundleVerificationError(f"{label}.{field} must be a non-empty string")
    return val


def _require_hex40(obj: dict[str, Any], field: str, label: str) -> str:
    val = _require_non_empty_str(obj, field, label)
    if not HEX40_RE.fullmatch(val):
        raise BundleVerificationError(f"{label}.{field} must be a 40-char lowercase hex SHA: {val!r}")
    return val


def verify_run_bundle(
    bundle_dir: Path,
    manifest_path: Path,
    pointer_path: Path | None = None,
    profile_pkg: str | None = None,
) -> dict[str, Any]:
    norm_bundle_dir = Path(os.path.normpath(str(bundle_dir)))
    if norm_bundle_dir.is_symlink():
        raise BundleVerificationError(f"bundle directory cannot be a symlink: {bundle_dir}")
    if not norm_bundle_dir.is_dir():
        raise BundleVerificationError(f"bundle directory does not exist: {bundle_dir}")

    manifest = _load_strict_json(_read_regular_file(manifest_path), str(manifest_path))
    if not isinstance(manifest, dict):
        raise BundleVerificationError("manifest must be a JSON object")

    if manifest.get("apiVersion") != MANIFEST_API_VERSION:
        raise BundleVerificationError(
            f"manifest.apiVersion must be {MANIFEST_API_VERSION!r}, got {manifest.get('apiVersion')!r}"
        )
    if manifest.get("kind") != MANIFEST_KIND:
        raise BundleVerificationError(
            f"manifest.kind must be {MANIFEST_KIND!r}, got {manifest.get('kind')!r}"
        )
    if manifest.get("export_unit") != "directory":
        raise BundleVerificationError(
            f"manifest.export_unit must be 'directory', got {manifest.get('export_unit')!r}"
        )
    if "publication_revision" in manifest:
        raise BundleVerificationError(
            "manifest must NOT contain publication_revision (hash-cycle freedom invariant violated)"
        )

    run_id = _require_non_empty_str(manifest, "run_id", "manifest")
    profile_id = _require_non_empty_str(manifest, "profile_id", "manifest")
    authority_revision = _require_hex40(manifest, "authority_revision", "manifest")
    _require_hex40(manifest, "subject_revision", "manifest")
    _require_non_empty_str(manifest, "terminal_state", "manifest")
    _require_non_empty_str(manifest, "qualification_state", "manifest")

    artifacts = manifest.get("artifacts")
    if not isinstance(artifacts, list):
        raise BundleVerificationError("manifest.artifacts must be a list")

    seen_kinds: list[str] = []
    seen_filenames: set[str] = set()
    artifact_bytes: dict[str, bytes] = {}

    bundle_fd = os.open(norm_bundle_dir, os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY)
    try:
        for idx, entry in enumerate(artifacts):
            if not isinstance(entry, dict):
                raise BundleVerificationError(f"manifest.artifacts[{idx}] must be an object")
            kind = _require_non_empty_str(entry, "kind", f"manifest.artifacts[{idx}]")
            filename = _require_non_empty_str(entry, "filename", f"manifest.artifacts[{idx}]")
            _require_non_empty_str(entry, "mediaType", f"manifest.artifacts[{idx}]")
            expected_sha = _require_hex40(entry, "gitBlobSHA", f"manifest.artifacts[{idx}]")

            if kind in seen_kinds:
                raise BundleVerificationError(f"duplicate artifact kind in manifest: {kind!r}")
            if filename in seen_filenames:
                raise BundleVerificationError(f"duplicate artifact filename in manifest: {filename!r}")
            seen_kinds.append(kind)
            seen_filenames.add(filename)

            data = _read_bundle_artifact(bundle_fd, bundle_dir, filename)
            actual_sha = git_blob_sha1(data)
            if actual_sha != expected_sha:
                raise BundleVerificationError(
                    f"gitBlobSHA mismatch for {kind} ({filename}): "
                    f"expected {expected_sha}, got {actual_sha}"
                )
            artifact_bytes[kind] = data
    finally:
        os.close(bundle_fd)

    if set(seen_kinds) != REQUIRED_ARTIFACT_KINDS:
        raise BundleVerificationError(
            f"manifest.artifacts kinds must be exactly {sorted(REQUIRED_ARTIFACT_KINDS)}, "
            f"got {sorted(seen_kinds)}"
        )

    evidence = _load_strict_json(artifact_bytes["evidence"], "evidence artifact")
    if not isinstance(evidence, dict):
        raise BundleVerificationError("evidence artifact must be a JSON object")
    if "run_id" in evidence and evidence["run_id"] != run_id:
        raise BundleVerificationError(
            f"evidence.run_id ({evidence['run_id']!r}) != manifest.run_id ({run_id!r})"
        )
    if "profile_id" in evidence and evidence["profile_id"] != profile_id:
        raise BundleVerificationError(
            f"evidence.profile_id ({evidence['profile_id']!r}) != manifest.profile_id ({profile_id!r})"
        )
    if "authority_revision" in evidence and evidence["authority_revision"] != authority_revision:
        raise BundleVerificationError(
            f"evidence.authority_revision ({evidence['authority_revision']!r}) != "
            f"manifest.authority_revision ({authority_revision!r})"
        )

    pointer: dict[str, Any] | None = None
    if pointer_path is not None:
        pointer = _load_strict_json(_read_regular_file(pointer_path), str(pointer_path))
        if not isinstance(pointer, dict):
            raise BundleVerificationError("pointer must be a JSON object")
        if pointer.get("apiVersion") != POINTER_API_VERSION:
            raise BundleVerificationError(
                f"pointer.apiVersion must be {POINTER_API_VERSION!r}, got {pointer.get('apiVersion')!r}"
            )
        if pointer.get("kind") != POINTER_KIND:
            raise BundleVerificationError(
                f"pointer.kind must be {POINTER_KIND!r}, got {pointer.get('kind')!r}"
            )
        p_run_id = _require_non_empty_str(pointer, "run_id", "pointer")
        p_profile_id = _require_non_empty_str(pointer, "profile_id", "pointer")
        _require_non_empty_str(pointer, "bundle_path", "pointer")
        _require_non_empty_str(pointer, "manifest_path", "pointer")
        p_auth = _require_hex40(pointer, "authority_revision", "pointer")
        p_pub = _require_hex40(pointer, "publication_revision", "pointer")

        if p_run_id != run_id:
            raise BundleVerificationError(
                f"pointer.run_id ({p_run_id!r}) != manifest.run_id ({run_id!r})"
            )
        if p_profile_id != profile_id:
            raise BundleVerificationError(
                f"pointer.profile_id ({p_profile_id!r}) != manifest.profile_id ({profile_id!r})"
            )
        if p_auth != authority_revision:
            raise BundleVerificationError(
                f"pointer.authority_revision ({p_auth!r}) != manifest.authority_revision ({authority_revision!r})"
            )
        if p_pub == p_auth:
            raise BundleVerificationError(
                "pointer.publication_revision must differ from pointer.authority_revision "
                "(non-self-referential seal invariant violated)"
            )

    if profile_pkg is not None:
        if pointer is None:
            raise BundleVerificationError(
                "--profile-pkg requires --pointer to vet #SealedRun over {evidence, manifest, pointer}"
            )
        cue_bin = resolve_cue_bin()
        sealed_payload = {
            "evidence": evidence,
            "manifest": manifest,
            "pointer": pointer,
        }
        with TemporaryDirectory(prefix="monitor-verify-bundle-") as tmp:
            sealed_path = Path(tmp) / "sealed_run.json"
            sealed_path.write_text(
                json.dumps(sealed_payload, indent=2, sort_keys=True, allow_nan=False) + "\n",
                encoding="utf-8",
            )
            proc = subprocess.run(
                [cue_bin, "vet", "-c", "-d", "#SealedRun", profile_pkg, str(sealed_path)],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
                check=False,
            )
            if proc.returncode != 0:
                detail = (proc.stderr or proc.stdout).strip()
                raise BundleVerificationError(
                    f"cue vet -c -d #SealedRun failed for {profile_pkg}:\n{detail}"
                )

    return {
        "profile_id": profile_id,
        "run_id": run_id,
        "authority_revision": authority_revision,
        "artifact_count": len(artifacts),
        "pointer_verified": pointer is not None,
        "sealed_run_vetted": profile_pkg is not None,
    }


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Verify #RunBundleManifestV3 bundle integrity, Git blob SHAs, pointer parity, and #SealedRun."
    )
    parser.add_argument("--bundle-dir", type=Path, required=True, help="Run bundle directory.")
    parser.add_argument("--manifest", type=Path, required=True, help="Path to manifest.json.")
    parser.add_argument("--pointer", type=Path, help="Optional path to latest.json pointer.")
    parser.add_argument(
        "--profile-pkg",
        help="Optional CUE profile package defining #SealedRun to vet {evidence, manifest, pointer}.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    try:
        result = verify_run_bundle(
            bundle_dir=args.bundle_dir,
            manifest_path=args.manifest,
            pointer_path=args.pointer,
            profile_pkg=args.profile_pkg,
        )
        print(
            f"Verified run bundle {result['profile_id']}/{result['run_id']} "
            f"(artifacts={result['artifact_count']}, pointer={result['pointer_verified']}, "
            f"sealed_run_vet={result['sealed_run_vetted']})"
        )
        return 0
    except BundleVerificationError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
