#!/usr/bin/env python3
"""Deterministic Weaver V2 semconv checker and run-bundle Markdown renderer.

Supports two fail-closed modes:
1. --check-semconv-gen:
   Runs `weaver registry check --v2`, regenerates `semconv_gen.cue` into a
   temporary directory, formats it with `cue fmt` (v0.19.0+), vets it with
   `cue vet -c`, and verifies byte-for-byte equality against
   `cue.mod/gen/otel_semconv/semconv_gen.cue`.
2. Bundle rendering mode (--profile-pkg + --evidence + --out-dir / --check-dir):
   Exports `publicContract` via `cue export`, computes `evidence_sha256`,
   optionally vets the closed render context against `--render-context-def`,
   rejects forbidden redaction keys in all inputs, serializes canonical
   JSON-subset YAML under top-level `params:`, runs `weaver registry generate
   --v2 ... report` TWICE asserting byte-for-byte SHA-256 determinism, runs a
   post-render redaction denylist scan, and writes or checks `report.md` and
   `summary.md`.
"""

from __future__ import annotations

import argparse
import difflib
from hashlib import sha256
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
DEFAULT_REGISTRY_DIR = REPO_ROOT / "semconv" / "model"
DEFAULT_TEMPLATES_DIR = REPO_ROOT / "semconv" / "templates"
DEFAULT_SEMCONV_GEN = REPO_ROOT / "cue.mod" / "gen" / "otel_semconv" / "semconv_gen.cue"

MIN_CUE_VERSION = (0, 19, 0)
MIN_WEAVER_VERSION = (0, 30, 0)

FORBIDDEN_REDACTION_KEYS = (
    "gen_ai.prompt",
    "gen_ai.completion",
    "gen_ai.tool.call.arguments",
)

POST_RENDER_SECRET_PATTERNS = (
    ("private_key_block", re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----")),
    ("bearer_header", re.compile(r"Authorization:\s*Bearer\s+\S+", re.IGNORECASE)),
    ("github_classic_token", re.compile(r"\bgh[pousr]_[A-Za-z0-9]{20,}\b")),
    ("github_fine_grained_token", re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}\b")),
    ("google_api_key", re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")),
    ("openai_secret_key", re.compile(r"\bsk-[A-Za-z0-9]{20,}\b")),
    ("slack_token", re.compile(r"\bxox[baprs]-[A-Za-z0-9-]{10,}\b")),
)

RENDERED_ARTIFACTS = ("report.md", "summary.md")


class RenderError(RuntimeError):
    """Fail-closed rendering or validation error."""


def _unique_object(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    obj: dict[str, Any] = {}
    for key, value in pairs:
        if key in obj:
            raise RenderError(f"duplicate JSON key: {key!r}")
        obj[key] = value
    return obj


def _reject_nonfinite(token: str) -> Any:
    raise RenderError(f"non-finite JSON constant rejected: {token!r}")


def _load_json_bytes(raw: bytes, label: str) -> Any:
    try:
        return json.loads(
            raw.decode("utf-8"),
            object_pairs_hook=_unique_object,
            parse_constant=_reject_nonfinite,
        )
    except RenderError:
        raise
    except Exception as exc:
        raise RenderError(f"failed to parse strict JSON from {label}: {exc}") from exc


def _read_regular_file(path: Path) -> bytes:
    resolved_parent = path.parent.resolve()
    if not resolved_parent.is_dir():
        raise RenderError(f"parent directory does not exist: {path.parent}")
    dir_fd = os.open(resolved_parent, os.O_DIRECTORY | os.O_RDONLY)
    try:
        fd = os.open(path.name, os.O_RDONLY | os.O_NOFOLLOW, dir_fd=dir_fd)
        with os.fdopen(fd, "rb") as stream:
            mode = os.fstat(stream.fileno()).st_mode
            if not stat.S_ISREG(mode):
                raise RenderError(f"expected regular file: {path}")
            return stream.read()
    except OSError as exc:
        raise RenderError(f"cannot safely read regular file {path}: {exc}") from exc
    finally:
        os.close(dir_fd)


def _candidate_binaries(env_var: str, binary_name: str, extra_dirs: list[Path]) -> list[Path]:
    env_val = os.environ.get(env_var, "").strip()
    if env_val:
        p = Path(env_val)
        if p.is_file() and os.access(p, os.X_OK):
            return [p]
        which = shutil.which(env_val)
        if which:
            return [Path(which)]
        raise RenderError(f"{env_var} is set to {env_val!r} but is not executable")

    candidates: list[Path] = []
    seen: set[Path] = set()
    search_dirs: list[Path] = list(extra_dirs)
    for entry in os.environ.get("PATH", "").split(os.pathsep):
        if entry:
            search_dirs.append(Path(entry))
    for directory in search_dirs:
        candidate = directory / binary_name
        try:
            resolved = candidate.resolve()
        except OSError:
            continue
        if resolved in seen:
            continue
        if candidate.is_file() and os.access(candidate, os.X_OK):
            seen.add(resolved)
            candidates.append(candidate)
    return candidates


def _parse_version(text: str, pattern: str) -> tuple[int, int, int] | None:
    match = re.search(pattern, text)
    if not match:
        return None
    return (int(match.group(1)), int(match.group(2)), int(match.group(3)))


def resolve_cue_bin() -> str:
    home = Path.home()
    extra = []
    if os.environ.get("GOBIN"):
        extra.append(Path(os.environ["GOBIN"]))
    extra.extend([
        home / ".local" / "share" / "go" / "bin",
        home / ".local" / "bin",
    ])
    candidates = _candidate_binaries("CUE_BIN", "cue", extra)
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
    raise RenderError(
        f"CUE >= v{'.'.join(map(str, MIN_CUE_VERSION))} not found; checked: {', '.join(checked) or 'none'}"
    )


def resolve_weaver_bin() -> str:
    home = Path.home()
    extra = []
    if os.environ.get("CARGO_HOME"):
        extra.append(Path(os.environ["CARGO_HOME"]) / "bin")
    extra.extend([
        home / ".local" / "share" / "cargo" / "bin",
        home / ".local" / "bin",
    ])
    candidates = _candidate_binaries("WEAVER_BIN", "weaver", extra)
    checked: list[str] = []
    for candidate in candidates:
        proc = subprocess.run(
            [str(candidate), "--version"],
            capture_output=True,
            text=True,
            check=False,
        )
        out = proc.stdout + "\n" + proc.stderr
        ver = _parse_version(out, r"weaver\s+v?(\d+)\.(\d+)\.(\d+)")
        checked.append(f"{candidate} ({ver})")
        if proc.returncode == 0 and ver is not None and ver >= MIN_WEAVER_VERSION:
            return str(candidate)
    raise RenderError(
        f"Weaver >= v{'.'.join(map(str, MIN_WEAVER_VERSION))} not found; checked: {', '.join(checked) or 'none'}"
    )


def _run_cmd(cmd: list[str], cwd: Path = REPO_ROOT) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        raise RenderError(f"command failed (exit {proc.returncode}): {' '.join(cmd)}\n{detail}")
    return proc


def read_registry_schema_url(registry_dir: Path) -> str:
    manifest_path = registry_dir / "manifest.yaml"
    raw = _read_regular_file(manifest_path).decode("utf-8")
    for line in raw.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        match = re.match(r"^schema_url\s*:\s*(.+?)\s*$", stripped)
        if match:
            val = match.group(1).strip().strip("'\"")
            if val:
                return val
    raise RenderError(f"schema_url not found in {manifest_path}")


def scan_forbidden_redaction_keys(
    value: Any,
    path: str = "$",
    *,
    scan_string_values: bool = True,
) -> list[str]:
    hits: list[str] = []
    if isinstance(value, dict):
        for k, v in value.items():
            k_str = str(k)
            k_lower = k_str.lower()
            for forbidden in FORBIDDEN_REDACTION_KEYS:
                if k_lower == forbidden or forbidden in k_lower:
                    hits.append(f"{path}.{k_str} (forbidden key {forbidden!r})")
            hits.extend(
                scan_forbidden_redaction_keys(
                    v,
                    f"{path}.{k_str}",
                    scan_string_values=scan_string_values,
                )
            )
    elif isinstance(value, list):
        for idx, item in enumerate(value):
            hits.extend(
                scan_forbidden_redaction_keys(
                    item,
                    f"{path}[{idx}]",
                    scan_string_values=scan_string_values,
                )
            )
    elif scan_string_values and isinstance(value, str):
        v_lower = value.lower()
        for forbidden in FORBIDDEN_REDACTION_KEYS:
            if forbidden in v_lower:
                hits.append(f"{path} (forbidden token {forbidden!r} in value)")
    return hits


def scan_rendered_markdown(text: str, filename: str) -> list[str]:
    hits: list[str] = []
    lower = text.lower()
    for forbidden in FORBIDDEN_REDACTION_KEYS:
        if forbidden in lower:
            hits.append(f"{filename}: forbidden redaction key {forbidden!r} leaked into output")
    for label, pattern in POST_RENDER_SECRET_PATTERNS:
        if pattern.search(text):
            hits.append(f"{filename}: forbidden secret pattern {label!r} matched in output")
    return hits


def _normalize_records(evidence: dict[str, Any]) -> list[dict[str, str]]:
    out: list[dict[str, str]] = []
    raw_records = evidence.get("records")
    if isinstance(raw_records, dict):
        for rec_id, rec in raw_records.items():
            if not isinstance(rec, dict):
                raise RenderError(f"evidence.records[{rec_id!r}] must be an object")
            out.append({
                "id": str(rec_id),
                "source": str(rec.get("source", "")),
                "channel": str(rec.get("channel", "")),
                "origin": str(rec.get("origin", rec.get("source", ""))),
                "record": str(rec.get("record", rec.get("version", rec.get("head_commit", "")))),
                "revision": str(rec.get("revision", rec.get("head_commit", rec.get("status", "")))),
                "selector": str(rec.get("selector", "")),
                "url": str(rec.get("url", "")),
                "source_date": str(rec.get("sourceDate", rec.get("source_date", ""))),
            })
    elif isinstance(raw_records, list):
        for idx, rec in enumerate(raw_records):
            if not isinstance(rec, dict):
                raise RenderError(f"evidence.records[{idx}] must be an object")
            out.append({
                "id": str(rec.get("id", f"record-{idx}")),
                "source": str(rec.get("source", "")),
                "channel": str(rec.get("channel", "")),
                "origin": str(rec.get("origin", rec.get("source", ""))),
                "record": str(rec.get("record", rec.get("version", rec.get("head_commit", "")))),
                "revision": str(rec.get("revision", rec.get("head_commit", rec.get("status", "")))),
                "selector": str(rec.get("selector", "")),
                "url": str(rec.get("url", "")),
                "source_date": str(rec.get("sourceDate", rec.get("source_date", ""))),
            })
    elif isinstance(evidence.get("sourceState"), list):
        for idx, obs in enumerate(evidence["sourceState"]):
            if not isinstance(obs, dict):
                continue
            src = str(obs.get("source", ""))
            ch = str(obs.get("channel", ""))
            ev_list = obs.get("evidence") if isinstance(obs.get("evidence"), list) else []
            out.append({
                "id": f"{src}:{ch}" if src or ch else f"source-{idx}",
                "source": src,
                "channel": ch,
                "origin": src,
                "record": str(obs.get("version", obs.get("head_commit", obs.get("status", "")))),
                "revision": str(obs.get("head_commit", obs.get("status", ""))),
                "selector": "; ".join(str(e) for e in ev_list),
                "url": "",
                "source_date": "",
            })
    out.sort(key=lambda r: (r["id"], r["source"], r["channel"], r["record"]))
    return out


def _normalize_items(evidence: dict[str, Any]) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    raw_items = evidence.get("items")
    if isinstance(raw_items, dict):
        for item_id, item in raw_items.items():
            if not isinstance(item, dict):
                raise RenderError(f"evidence.items[{item_id!r}] must be an object")
            out.append(_extract_item(str(item_id), item))
    elif isinstance(raw_items, list):
        for idx, item in enumerate(raw_items):
            if not isinstance(item, dict):
                raise RenderError(f"evidence.items[{idx}] must be an object")
            out.append(_extract_item(str(item.get("id", f"item-{idx}")), item))
    else:
        for bucket in ("critical", "high", "notes", "noLocalAction"):
            entries = evidence.get(bucket)
            if isinstance(entries, list):
                for idx, item in enumerate(entries):
                    if isinstance(item, dict):
                        out.append(_extract_item(str(item.get("id", f"{bucket}-{idx}")), item))
    out.sort(key=lambda it: (it["id"], it["title"]))
    return out


def _extract_item(item_id: str, item: dict[str, Any]) -> dict[str, Any]:
    sources = item.get("sources")
    refs = item.get("refs")
    return {
        "id": item_id,
        "title": str(item.get("title", item_id)),
        "stream": str(item.get("stream", "")),
        "disposition": str(item.get("disposition", "")),
        "decision": str(item.get("decision", "")),
        "severity": str(item.get("severity", "")),
        "summary": str(item.get("summary", item.get("delta", ""))),
        "sources": sorted(str(s) for s in sources if s is not None) if isinstance(sources, list) else [],
        "refs": sorted(str(r) for r in refs if r is not None) if isinstance(refs, list) else [],
    }


def _normalize_coverage_gaps(evidence: dict[str, Any]) -> list[dict[str, Any]]:
    camel = evidence.get("coverageGaps")
    snake = evidence.get("coverage_gaps")
    if camel is not None and snake is not None and camel != snake:
        raise RenderError("evidence defines conflicting coverageGaps and coverage_gaps fields")
    raw_gaps = camel if camel is not None else (snake if snake is not None else [])
    if not isinstance(raw_gaps, list):
        raise RenderError("evidence coverageGaps/coverage_gaps must be a list")
    out: list[dict[str, Any]] = []
    for idx, gap in enumerate(raw_gaps):
        if not isinstance(gap, dict):
            raise RenderError(f"coverage_gaps[{idx}] must be an object")
        out.append({
            "source": str(gap.get("source", "")),
            "channel": str(gap.get("channel", "")),
            "severity": str(gap.get("severity", "material")),
            "invalidates_rationale": bool(
                gap.get("invalidatesRationale", gap.get("invalidates_rationale", False))
            ),
            "reason": str(gap.get("reason", "")),
            "next": str(gap.get("next", "")),
        })
    out.sort(key=lambda g: (g["source"], g["channel"], g["reason"], g["next"]))
    return out


def build_render_context(
    public_contract: dict[str, Any],
    evidence: dict[str, Any],
    evidence_sha256: str,
    registry_schema_url: str,
    telemetry_input: dict[str, Any] | None,
) -> dict[str, Any]:
    prof_obj = public_contract.get("profile") if isinstance(public_contract.get("profile"), dict) else {}
    pub_plan = (
        public_contract.get("publicationPlan")
        if isinstance(public_contract.get("publicationPlan"), dict)
        else {}
    )
    bundle_manifest = (
        pub_plan.get("bundle", {}).get("manifest", {})
        if isinstance(pub_plan.get("bundle"), dict)
        and isinstance(pub_plan.get("bundle", {}).get("manifest"), dict)
        else {}
    )

    contract_profile_id = str(
        prof_obj.get("id")
        or public_contract.get("profile_id")
        or bundle_manifest.get("profile_id")
        or ""
    )
    evidence_profile_id = str(evidence.get("profile_id", ""))
    if contract_profile_id and evidence_profile_id and contract_profile_id != evidence_profile_id:
        raise RenderError(
            f"profile_id mismatch: publicContract has {contract_profile_id!r}, "
            f"evidence has {evidence_profile_id!r}"
        )
    profile_id = evidence_profile_id or contract_profile_id
    if not profile_id:
        raise RenderError("unable to resolve profile_id from publicContract or evidence")

    run_id = str(evidence.get("run_id", ""))
    if not run_id:
        raise RenderError("evidence.run_id must be a non-empty string")

    authority_revision = str(evidence.get("authority_revision", ""))
    if not authority_revision:
        raise RenderError("evidence.authority_revision must be a non-empty string")

    plant_state = evidence.get("plantState") if isinstance(evidence.get("plantState"), dict) else {}
    if not plant_state and isinstance(evidence.get("plant_state"), dict):
        plant_state = evidence["plant_state"]

    items = _normalize_items(evidence)
    records = _normalize_records(evidence)
    coverage_gaps = _normalize_coverage_gaps(evidence)

    terminal_state = str(
        evidence.get("terminal_state")
        or plant_state.get("terminal_state")
        or ("coverage_gap" if coverage_gaps else "terminal_success")
    )
    qualification_state = str(
        evidence.get("qualification_state")
        or plant_state.get("qualification_state")
        or "observation_only"
    )
    fsm_state = str(
        plant_state.get("fsm_state")
        or plant_state.get("state")
        or evidence.get("fsm_state", "")
    )
    resolved_count_raw = plant_state.get("resolved_count")
    resolved_count = resolved_count_raw if isinstance(resolved_count_raw, int) else len(records)

    raw_evidence_telemetry = evidence.get("telemetry")
    if isinstance(raw_evidence_telemetry, dict):
        if (
            "redaction_clean" in raw_evidence_telemetry
            and raw_evidence_telemetry["redaction_clean"] is not True
        ):
            raise RenderError("evidence.telemetry.redaction_clean must be true (fail closed)")

    raw_telemetry: dict[str, Any]
    if telemetry_input is not None:
        raw_telemetry = telemetry_input
    elif isinstance(raw_evidence_telemetry, dict):
        raw_telemetry = raw_evidence_telemetry
    else:
        raw_telemetry = {}

    if "redaction_clean" in raw_telemetry and raw_telemetry["redaction_clean"] is not True:
        raise RenderError("telemetry.redaction_clean must be true (fail closed)")

    telemetry_schema_url = str(raw_telemetry.get("semconv_schema_url") or registry_schema_url)
    if telemetry_schema_url != registry_schema_url:
        raise RenderError(
            f"semconv_schema_url mismatch: telemetry has {telemetry_schema_url!r}, "
            f"registry manifest has {registry_schema_url!r}"
        )

    raw_spans = raw_telemetry.get("emitted_spans", [])
    if not isinstance(raw_spans, list):
        raise RenderError("telemetry.emitted_spans must be a list of strings")
    emitted_spans = list(dict.fromkeys(str(s) for s in raw_spans))

    profile_ctx = {
        "id": profile_id,
        "task": str(prof_obj.get("task", "")),
        "publication": str(prof_obj.get("publication", "")),
        "focus": str(prof_obj.get("focus", "")),
        "api_version": str(public_contract.get("apiVersion", "")),
        "kind": str(public_contract.get("kind", "")),
    }

    run_ctx = {
        "run_id": run_id,
        "profile_id": profile_id,
        "checked_at": str(evidence.get("checkedAt", evidence.get("checked_at", ""))),
        "authority_revision": authority_revision,
        "subject_revision": str(evidence.get("subject_revision", "")),
        "previous_run": evidence.get("previous_run", None),
        "terminal_state": terminal_state,
        "qualification_state": qualification_state,
        "fsm_state": fsm_state,
        "resolved_count": resolved_count,
        "gap_count": len(coverage_gaps),
        "item_count": len(items),
        "record_count": len(records),
    }

    telemetry_ctx = {
        "conversation_id": str(raw_telemetry.get("conversation_id", "")),
        "prompt_digest": str(raw_telemetry.get("prompt_digest", "")),
        "surface": str(raw_telemetry.get("surface", "")),
        "semconv_schema_url": telemetry_schema_url,
        "redaction_clean": True,
        "emitted_spans": emitted_spans,
    }

    provenance_ctx = {
        "profile_id": profile_id,
        "run_id": run_id,
        "authority_revision": authority_revision,
        "terminal_state": terminal_state,
        "qualification_state": qualification_state,
        "semconv_schema_url": telemetry_schema_url,
        "evidence_sha256": evidence_sha256,
        "redaction_clean": True,
    }

    return {
        "profile": profile_ctx,
        "run": run_ctx,
        "telemetry": telemetry_ctx,
        "provenance": provenance_ctx,
        "items": items,
        "records": records,
        "coverage_gaps": coverage_gaps,
    }


def check_semconv_gen(
    cue_bin: str,
    weaver_bin: str,
    registry_dir: Path,
    templates_dir: Path,
    semconv_gen_path: Path,
) -> None:
    _run_cmd([
        weaver_bin,
        "registry",
        "check",
        "--v2",
        "-r",
        str(registry_dir),
        "--diagnostic-format",
        "json",
    ])
    with TemporaryDirectory(prefix="monitor-semconv-check-") as tmp:
        out_dir = Path(tmp) / "otel_semconv"
        out_dir.mkdir()
        _run_cmd([
            weaver_bin,
            "registry",
            "generate",
            "--v2",
            "-r",
            str(registry_dir),
            "-t",
            str(templates_dir),
            "cue",
            str(out_dir),
        ])
        generated_path = out_dir / "semconv_gen.cue"
        if not generated_path.is_file():
            raise RenderError(f"Weaver did not generate expected file: {generated_path}")
        _run_cmd([cue_bin, "fmt", str(generated_path)])
        generated_bytes = generated_path.read_bytes()

    committed_bytes = _read_regular_file(semconv_gen_path)
    if generated_bytes != committed_bytes:
        diff = "".join(
            difflib.unified_diff(
                committed_bytes.decode("utf-8", errors="replace").splitlines(keepends=True),
                generated_bytes.decode("utf-8", errors="replace").splitlines(keepends=True),
                fromfile=str(semconv_gen_path),
                tofile="regenerated/semconv_gen.cue",
                n=3,
            )
        )
        raise RenderError(
            f"semconv_gen.cue drift detected against {semconv_gen_path}:\n{diff[:4000]}"
        )
    _run_cmd([cue_bin, "fmt", "--check", str(semconv_gen_path)])
    _run_cmd([cue_bin, "vet", "-c", str(semconv_gen_path)])
    digest = sha256(committed_bytes).hexdigest()
    print(f"semconv_gen.cue check passed (sha256:{digest})")


def _atomic_write_text(dest_dir: Path, filename: str, data: bytes) -> None:
    dest_dir.mkdir(parents=True, exist_ok=True)
    target = dest_dir / filename
    if target.is_symlink():
        raise RenderError(f"refusing to overwrite symlink: {target}")
    tmp_path = dest_dir / f".{filename}.tmp.{os.getpid()}"
    try:
        with tmp_path.open("wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp_path, target)
    finally:
        if tmp_path.exists():
            tmp_path.unlink()


def render_bundle(
    cue_bin: str,
    weaver_bin: str,
    profile_pkg: str,
    evidence_path: Path,
    registry_dir: Path,
    templates_dir: Path,
    out_dir: Path | None,
    check_dir: Path | None,
    telemetry_path: Path | None,
    render_context_def: str | None,
) -> None:
    if out_dir is None and check_dir is None:
        raise RenderError("at least one of --out-dir or --check-dir must be provided")

    evidence_bytes = _read_regular_file(evidence_path)
    evidence_sha256 = sha256(evidence_bytes).hexdigest()
    evidence = _load_json_bytes(evidence_bytes, str(evidence_path))
    if not isinstance(evidence, dict):
        raise RenderError("evidence payload must be a JSON object")

    telemetry_input: dict[str, Any] | None = None
    if telemetry_path is not None:
        telemetry_raw = _load_json_bytes(_read_regular_file(telemetry_path), str(telemetry_path))
        if not isinstance(telemetry_raw, dict):
            raise RenderError("telemetry payload must be a JSON object")
        telemetry_input = telemetry_raw

    # Export publicContract from the target profile CUE package.
    export_proc = _run_cmd([
        cue_bin,
        "export",
        profile_pkg,
        "-e",
        "publicContract",
        "--out",
        "json",
    ])
    public_contract = _load_json_bytes(
        export_proc.stdout.encode("utf-8"),
        f"{profile_pkg}:publicContract",
    )
    if not isinstance(public_contract, dict):
        raise RenderError(f"{profile_pkg} publicContract must export a JSON object")

    # Pre-render redaction scan across inputs (keys+values on evidence/telemetry; keys on publicContract).
    redaction_hits = []
    redaction_hits.extend(scan_forbidden_redaction_keys(evidence, "evidence", scan_string_values=True))
    if telemetry_input is not None:
        redaction_hits.extend(
            scan_forbidden_redaction_keys(telemetry_input, "telemetry", scan_string_values=True)
        )
    redaction_hits.extend(
        scan_forbidden_redaction_keys(public_contract, "publicContract", scan_string_values=False)
    )
    if redaction_hits:
        raise RenderError(
            "forbidden redaction key detected in render inputs:\n- " + "\n- ".join(redaction_hits)
        )

    registry_schema_url = read_registry_schema_url(registry_dir)
    render_context = build_render_context(
        public_contract=public_contract,
        evidence=evidence,
        evidence_sha256=evidence_sha256,
        registry_schema_url=registry_schema_url,
        telemetry_input=telemetry_input,
    )

    ctx_hits = scan_forbidden_redaction_keys(render_context, "render_context", scan_string_values=True)
    if ctx_hits:
        raise RenderError(
            "forbidden redaction key detected in assembled render context:\n- "
            + "\n- ".join(ctx_hits)
        )

    with TemporaryDirectory(prefix="monitor-render-") as tmp:
        tmp_path = Path(tmp)

        if render_context_def:
            ctx_json_path = tmp_path / "render_context.json"
            ctx_json_path.write_text(
                json.dumps(render_context, indent=2, sort_keys=True, allow_nan=False) + "\n",
                encoding="utf-8",
            )
            _run_cmd([
                cue_bin,
                "vet",
                "-c",
                "-d",
                render_context_def,
                profile_pkg,
                str(ctx_json_path),
            ])

        # JSON is valid YAML 1.2; Weaver v0.30.0 parses {"params": ...} directly without PyYAML.
        params_path = tmp_path / "params.yaml"
        params_payload = json.dumps(
            {"params": render_context},
            indent=2,
            sort_keys=True,
            allow_nan=False,
        ) + "\n"
        params_path.write_text(params_payload, encoding="utf-8")

        render_dir_1 = tmp_path / "render_1"
        render_dir_2 = tmp_path / "render_2"
        render_dir_1.mkdir()
        render_dir_2.mkdir()

        for target_dir in (render_dir_1, render_dir_2):
            _run_cmd([
                weaver_bin,
                "registry",
                "generate",
                "--v2",
                "-r",
                str(registry_dir),
                "-t",
                str(templates_dir),
                "--params",
                str(params_path),
                "report",
                str(target_dir),
            ])

        rendered: dict[str, bytes] = {}
        digests: dict[str, str] = {}
        for name in RENDERED_ARTIFACTS:
            b1 = _read_regular_file(render_dir_1 / name)
            b2 = _read_regular_file(render_dir_2 / name)
            d1 = sha256(b1).hexdigest()
            d2 = sha256(b2).hexdigest()
            if d1 != d2 or b1 != b2:
                raise RenderError(
                    f"nondeterministic Weaver render detected for {name}: "
                    f"pass1={d1} != pass2={d2}"
                )
            post_hits = scan_rendered_markdown(b1.decode("utf-8"), name)
            if post_hits:
                raise RenderError(
                    "post-render redaction denylist violation:\n- " + "\n- ".join(post_hits)
                )
            rendered[name] = b1
            digests[name] = d1

    if check_dir is not None:
        for name in RENDERED_ARTIFACTS:
            expected_path = check_dir / name
            expected_bytes = _read_regular_file(expected_path)
            actual_bytes = rendered[name]
            if actual_bytes != expected_bytes:
                diff = "".join(
                    difflib.unified_diff(
                        expected_bytes.decode("utf-8", errors="replace").splitlines(keepends=True),
                        actual_bytes.decode("utf-8", errors="replace").splitlines(keepends=True),
                        fromfile=str(expected_path),
                        tofile=f"rendered/{name}",
                        n=3,
                    )
                )
                raise RenderError(f"rendered output mismatch for {expected_path}:\n{diff[:4000]}")

    if out_dir is not None:
        for name in RENDERED_ARTIFACTS:
            _atomic_write_text(out_dir, name, rendered[name])

    summary_parts = [f"{name}=sha256:{digests[name][:12]}" for name in RENDERED_ARTIFACTS]
    mode_label = "checked" if check_dir is not None and out_dir is None else "rendered"
    print(f"Weaver V2 bundle {mode_label} deterministically ({', '.join(summary_parts)})")


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Deterministic Weaver V2 semconv checker and run-bundle renderer."
    )
    parser.add_argument(
        "--check-semconv-gen",
        action="store_true",
        help="Validate semconv registry and verify cue.mod/gen/otel_semconv/semconv_gen.cue parity.",
    )
    parser.add_argument("--profile-pkg", help="CUE profile package exporting publicContract.")
    parser.add_argument("--evidence", type=Path, help="Path to validated evidence.json.")
    parser.add_argument("--out-dir", type=Path, help="Directory to write report.md and summary.md.")
    parser.add_argument(
        "--check-dir",
        type=Path,
        help="Directory containing expected report.md and summary.md to verify byte-for-byte.",
    )
    parser.add_argument("--telemetry", type=Path, help="Optional JSON telemetry receipt file.")
    parser.add_argument(
        "--render-context-def",
        help="Optional CUE definition name in --profile-pkg to vet assembled render context.",
    )
    parser.add_argument(
        "--registry-dir",
        type=Path,
        default=DEFAULT_REGISTRY_DIR,
        help="Path to local Weaver V2 semconv registry directory.",
    )
    parser.add_argument(
        "--templates-dir",
        type=Path,
        default=DEFAULT_TEMPLATES_DIR,
        help="Path to Weaver V2 templates root directory.",
    )
    parser.add_argument(
        "--semconv-gen-path",
        type=Path,
        default=DEFAULT_SEMCONV_GEN,
        help="Path to committed semconv_gen.cue for --check-semconv-gen.",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv if argv is not None else sys.argv[1:])
    try:
        cue_bin = resolve_cue_bin()
        weaver_bin = resolve_weaver_bin()
        if args.check_semconv_gen:
            check_semconv_gen(
                cue_bin=cue_bin,
                weaver_bin=weaver_bin,
                registry_dir=args.registry_dir,
                templates_dir=args.templates_dir,
                semconv_gen_path=args.semconv_gen_path,
            )
            if not args.profile_pkg and not args.evidence:
                return 0

        if not args.profile_pkg or not args.evidence:
            raise RenderError(
                "specify --check-semconv-gen or provide --profile-pkg and --evidence"
            )
        render_bundle(
            cue_bin=cue_bin,
            weaver_bin=weaver_bin,
            profile_pkg=args.profile_pkg,
            evidence_path=args.evidence,
            registry_dir=args.registry_dir,
            templates_dir=args.templates_dir,
            out_dir=args.out_dir,
            check_dir=args.check_dir,
            telemetry_path=args.telemetry,
            render_context_def=args.render_context_def,
        )
        return 0
    except RenderError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
