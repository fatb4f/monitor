#!/usr/bin/env python3
"""End-to-end positive and adversarial qualification harness for profiles_synthetic_base.

Exercises gates G1 (CUE core/FSM/DAG/semconv), G3 (#RunEvidence + #RuntimeAntiWindupState),
G6 (Weaver V2 + MiniJinja deterministic render parity), G7 (#RunBundleManifestV3 Git blob SHA
and #SealedRun non-self-referential seal), G8 (monitoring/results.#Run + artifact_integrity.py),
and G9 (engineering-pocs #POCHandoffBundle + #PrototypeReadyPromotionGate).
"""

from __future__ import annotations

import copy
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
PROFILE = HERE.parent
ROOT = PROFILE.parents[3]
PROFILE_PKG = f"./{PROFILE.relative_to(ROOT)}"
MIN_CUE_VERSION = (0, 19, 0)

sys.path.insert(0, str(ROOT / "scripts"))
import artifact_integrity  # noqa: E402


def _parse_cue_version(text: str) -> tuple[int, int, int] | None:
    for pattern in (
        r"CUE language version v(\d+)\.(\d+)\.(\d+)",
        r"cue version v(\d+)\.(\d+)\.(\d+)",
    ):
        match = re.search(pattern, text)
        if match:
            return (int(match.group(1)), int(match.group(2)), int(match.group(3)))
    return None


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
                raise SystemExit(
                    f"FAIL: CUE_BIN is set to {env_val!r} but is not executable "
                    f"(CUE >= v{'.'.join(map(str, MIN_CUE_VERSION))} required; "
                    "run: bash scripts/install_cue_master.sh)"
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
        ver = _parse_cue_version(out)
        checked.append(f"{candidate} ({ver})")
        if proc.returncode == 0 and ver is not None and ver >= MIN_CUE_VERSION:
            return str(candidate)
    raise SystemExit(
        f"FAIL: CUE >= v{'.'.join(map(str, MIN_CUE_VERSION))} not found; "
        f"checked: {', '.join(checked) or 'none'}. "
        "Run: bash scripts/install_cue_master.sh"
    )


CUE_BIN = resolve_cue_bin()


def run_cmd(cmd: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, check=False)


def cue_vet(pkg: str, definition: str, payload: dict, label: str, expect_ok: bool) -> None:
    with tempfile.TemporaryDirectory(prefix="synth-vet-") as tmp:
        path = Path(tmp) / "input.json"
        path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
        res = run_cmd([CUE_BIN, "vet", "-c", "-d", definition, pkg, str(path)])
    if expect_ok and res.returncode != 0:
        raise SystemExit(f"FAIL [expected pass] {label}:\n{res.stderr}{res.stdout}")
    if not expect_ok and res.returncode == 0:
        raise SystemExit(f"FAIL [expected rejection] {label}: unexpectedly passed")


def expect_cmd(label: str, cmd: list[str], expect_ok: bool) -> None:
    res = run_cmd(cmd)
    if expect_ok and res.returncode != 0:
        raise SystemExit(f"FAIL [expected pass] {label}:\n{res.stderr}{res.stdout}")
    if not expect_ok and res.returncode == 0:
        raise SystemExit(f"FAIL [expected rejection] {label}: unexpectedly passed\n{res.stdout}")


def main() -> None:
    passed = 0
    rejected = 0

    def ok_vet(pkg: str, defn: str, data: dict, label: str) -> None:
        nonlocal passed
        cue_vet(pkg, defn, data, label, expect_ok=True)
        passed += 1

    def bad_vet(pkg: str, defn: str, data: dict, label: str) -> None:
        nonlocal rejected
        cue_vet(pkg, defn, data, label, expect_ok=False)
        rejected += 1

    def ok_cmd(label: str, cmd: list[str]) -> None:
        nonlocal passed
        expect_cmd(label, cmd, expect_ok=True)
        passed += 1

    def bad_cmd(label: str, cmd: list[str]) -> None:
        nonlocal rejected
        expect_cmd(label, cmd, expect_ok=False)
        rejected += 1

    # --- G1: Core CUE, DAG export, semconv_gen.cue, publicContract ---
    ok_cmd("G1 vet profiles_synthetic_base", [CUE_BIN, "vet", "-c=false", PROFILE_PKG])
    ok_cmd("G1 export publicContract", [CUE_BIN, "export", PROFILE_PKG, "-e", "publicContract", "--out", "json"])
    ok_cmd("G1 export upstreamMonitorDAG", [CUE_BIN, "export", "./contracts/architecture", "-e", "upstreamMonitorDAG", "--out", "json"])
    ok_cmd("G1 vet semconv_gen.cue", [CUE_BIN, "vet", "-c", "cue.mod/gen/otel_semconv/semconv_gen.cue"])

    # --- G3: #RunEvidence & #RuntimeAntiWindupState (positive + 12 adversarial) ---
    run = json.loads((HERE / "synthetic-run.json").read_text(encoding="utf-8"))
    blocked = json.loads((HERE / "synthetic-run-blocked.json").read_text(encoding="utf-8"))
    ledger = json.loads((HERE / "runtime-anti-windup-valid.json").read_text(encoding="utf-8"))

    ok_vet(PROFILE_PKG, "#RunEvidence", run, "G3 happy-path synthetic-run.json")
    ok_vet(PROFILE_PKG, "#RunEvidence", blocked, "G3 blocked synthetic-run-blocked.json")
    ok_vet("./contracts/workers/upstream-monitor:upstreammonitor", "#RuntimeAntiWindupState", ledger, "G3 out-of-Git anti-windup ledger")

    # Evidence & Plant/FSM adversarial cases
    bad_source_channel = copy.deepcopy(run)
    bad_source_channel["records"]["spec-v1"]["channel"] = "nonexistent"
    bad_vet(PROFILE_PKG, "#RunEvidence", bad_source_channel, "G3 wrong source/channel pair")

    bad_date = copy.deepcopy(run)
    bad_date["records"]["spec-v1"]["sourceDate"] = "2026-02-30"
    bad_vet(PROFILE_PKG, "#RunEvidence", bad_date, "G3 impossible calendar date")

    bad_discovery_primary = copy.deepcopy(run)
    bad_discovery_primary["items"]["lead-draft-cadence-notice"]["disposition"] = "changed"
    bad_vet(PROFILE_PKG, "#RunEvidence", bad_discovery_primary, "G3 discovery-only non-lead claim")

    bad_trend_origin = copy.deepcopy(run)
    bad_trend_origin["records"]["spec-v2"]["origin"] = bad_trend_origin["records"]["spec-v1"]["origin"]
    bad_vet(PROFILE_PKG, "#RunEvidence", bad_trend_origin, "G3 duplicate trend origin")

    bad_trend_order = copy.deepcopy(run)
    bad_trend_order["records"]["spec-v2"]["sourceDate"] = "2026-09-01"
    bad_vet(PROFILE_PKG, "#RunEvidence", bad_trend_order, "G3 non-chronological trend")

    bad_empty_no_gap = copy.deepcopy(run)
    bad_empty_no_gap["items"] = {}
    bad_empty_no_gap["coverageGaps"] = []
    bad_vet(PROFILE_PKG, "#RunEvidence", bad_empty_no_gap, "G3 empty items without coverage gap")

    bad_redaction = copy.deepcopy(run)
    bad_redaction["telemetry"]["redaction_clean"] = False
    bad_vet(PROFILE_PKG, "#RunEvidence", bad_redaction, "G3 telemetry redaction_clean=false")

    bad_fsm_jump = copy.deepcopy(run)
    bad_fsm_jump["plantState"]["transitions"] = [
        {
            "from": "DISCOVERED",
            "event": "E_GATE_PASS",
            "to": "PROMOTED",
            "observedAt": "2026-12-27T12:00:01Z",
        }
    ]
    bad_vet(PROFILE_PKG, "#RunEvidence", bad_fsm_jump, "G3 illegal FSM jump DISCOVERED->PROMOTED")

    bad_fsm_time = copy.deepcopy(run)
    bad_fsm_time["plantState"]["transitions"][1]["observedAt"] = "2026-12-27T11:59:00Z"
    bad_vet(PROFILE_PKG, "#RunEvidence", bad_fsm_time, "G3 non-monotonic FSM transition timestamps")

    bad_promoted_hold = copy.deepcopy(run)
    bad_promoted_hold["plantState"]["gates"]["mergeDecision"] = "HOLD"
    bad_vet(PROFILE_PKG, "#RunEvidence", bad_promoted_hold, "G3 PROMOTED state with mergeDecision=HOLD")

    bad_ledger_git = copy.deepcopy(ledger)
    bad_ledger_git["committedToGit"] = True
    bad_vet("./contracts/workers/upstream-monitor:upstreammonitor", "#RuntimeAntiWindupState", bad_ledger_git, "G3 anti-windup committedToGit=true")

    bad_ledger_no_ttl = copy.deepcopy(ledger)
    del bad_ledger_no_ttl["leaseExpiresAt"]
    bad_vet("./contracts/workers/upstream-monitor:upstreammonitor", "#RuntimeAntiWindupState", bad_ledger_no_ttl, "G3 active lease missing leaseExpiresAt")

    # --- G6: Weaver V2 + MiniJinja Render Parity & Redaction ---
    ok_cmd(
        "G6 Weaver V2 deterministic render check",
        [
            sys.executable,
            "scripts/render_run_bundle.py",
            "--profile-pkg",
            PROFILE_PKG,
            "--evidence",
            str(HERE / "synthetic-run.json"),
            "--render-context-def",
            "#RenderContext",
            "--check-dir",
            str(HERE / "expected"),
        ],
    )

    with tempfile.TemporaryDirectory(prefix="synth-g6-") as tmp:
        tampered_dir = Path(tmp) / "expected"
        shutil.copytree(HERE / "expected", tampered_dir)
        report_path = tampered_dir / "report.md"
        report_path.write_text(report_path.read_text(encoding="utf-8") + " ", encoding="utf-8")
        bad_cmd(
            "G6 adversarial 1-byte tampered report.md",
            [
                sys.executable,
                "scripts/render_run_bundle.py",
                "--profile-pkg",
                PROFILE_PKG,
                "--evidence",
                str(HERE / "synthetic-run.json"),
                "--render-context-def",
                "#RenderContext",
                "--check-dir",
                str(tampered_dir),
            ],
        )

        leaky_ev = copy.deepcopy(run)
        leaky_ev["items"]["changed-render-determinism-spec"]["summary"] = "Leaked gen_ai.prompt content"
        leaky_path = Path(tmp) / "leaky-evidence.json"
        leaky_path.write_text(json.dumps(leaky_ev, indent=2) + "\n", encoding="utf-8")
        bad_cmd(
            "G6 adversarial gen_ai.prompt leakage in render input",
            [
                sys.executable,
                "scripts/render_run_bundle.py",
                "--profile-pkg",
                PROFILE_PKG,
                "--evidence",
                str(leaky_path),
                "--out-dir",
                str(Path(tmp) / "out"),
            ],
        )

    # --- G7: #RunBundleManifestV3 Git Blob SHA & #SealedRun ---
    manifest = json.loads((HERE / "synthetic-manifest.json").read_text(encoding="utf-8"))
    pointer = json.loads((HERE / "synthetic-latest.json").read_text(encoding="utf-8"))

    with tempfile.TemporaryDirectory(prefix="synth-g7-") as tmp:
        bundle_dir = Path(tmp) / "bundle"
        bundle_dir.mkdir()
        shutil.copy2(HERE / "expected" / "report.md", bundle_dir / "report.md")
        shutil.copy2(HERE / "expected" / "summary.md", bundle_dir / "summary.md")
        shutil.copy2(HERE / "synthetic-run.json", bundle_dir / "evidence.json")

        ok_cmd(
            "G7 verify_run_bundle positive + #SealedRun",
            [
                sys.executable,
                "scripts/verify_run_bundle.py",
                "--bundle-dir",
                str(bundle_dir),
                "--manifest",
                str(HERE / "synthetic-manifest.json"),
                "--pointer",
                str(HERE / "synthetic-latest.json"),
                "--profile-pkg",
                PROFILE_PKG,
            ],
        )

        # Adversarial 1: manifest containing publication_revision (hash cycle)
        bad_manifest_cycle = copy.deepcopy(manifest)
        bad_manifest_cycle["publication_revision"] = "3333333333333333333333333333333333333333"
        bad_manifest_path = Path(tmp) / "manifest-cycle.json"
        bad_manifest_path.write_text(json.dumps(bad_manifest_cycle, indent=2) + "\n", encoding="utf-8")
        bad_cmd(
            "G7 adversarial manifest.publication_revision hash cycle",
            [
                sys.executable,
                "scripts/verify_run_bundle.py",
                "--bundle-dir",
                str(bundle_dir),
                "--manifest",
                str(bad_manifest_path),
                "--pointer",
                str(HERE / "synthetic-latest.json"),
            ],
        )

        # Adversarial 2: self-referential pointer (publication_revision == authority_revision)
        bad_pointer = copy.deepcopy(pointer)
        bad_pointer["publication_revision"] = bad_pointer["authority_revision"]
        bad_pointer_path = Path(tmp) / "pointer-selfref.json"
        bad_pointer_path.write_text(json.dumps(bad_pointer, indent=2) + "\n", encoding="utf-8")
        bad_cmd(
            "G7 adversarial self-referential pointer",
            [
                sys.executable,
                "scripts/verify_run_bundle.py",
                "--bundle-dir",
                str(bundle_dir),
                "--manifest",
                str(HERE / "synthetic-manifest.json"),
                "--pointer",
                str(bad_pointer_path),
                "--profile-pkg",
                PROFILE_PKG,
            ],
        )

        # Adversarial 3: terminal_state mismatch in #SealedRun
        bad_manifest_state = copy.deepcopy(manifest)
        bad_manifest_state["terminal_state"] = "coverage_gap"
        bad_manifest_state_path = Path(tmp) / "manifest-state.json"
        bad_manifest_state_path.write_text(json.dumps(bad_manifest_state, indent=2) + "\n", encoding="utf-8")
        bad_cmd(
            "G7 adversarial #SealedRun terminal_state mismatch",
            [
                sys.executable,
                "scripts/verify_run_bundle.py",
                "--bundle-dir",
                str(bundle_dir),
                "--manifest",
                str(bad_manifest_state_path),
                "--pointer",
                str(HERE / "synthetic-latest.json"),
                "--profile-pkg",
                PROFILE_PKG,
            ],
        )

        # Adversarial 4: tampered bundle file byte -> Git blob SHA mismatch
        (bundle_dir / "summary.md").write_text("tampered\n", encoding="utf-8")
        bad_cmd(
            "G7 adversarial Git blob SHA mismatch",
            [
                sys.executable,
                "scripts/verify_run_bundle.py",
                "--bundle-dir",
                str(bundle_dir),
                "--manifest",
                str(HERE / "synthetic-manifest.json"),
            ],
        )

    # --- G8: Normalized monitoring/results.#Run & artifact_integrity.py ---
    result_run = json.loads((HERE / "synthetic-result-run.json").read_text(encoding="utf-8"))
    ok_vet("./monitoring/results", "#Run", result_run, "G8 normalized monitoring/results.#Run")

    res_bundle_dir = HERE / "synthetic-result-bundle"
    res_manifest = json.loads((res_bundle_dir / "manifest.json").read_text(encoding="utf-8"))
    verified = artifact_integrity.verified_artifacts(
        res_manifest, lambda name: (res_bundle_dir / name).read_bytes()
    )
    if set(verified) != set(res_manifest["artifacts"]):
        raise SystemExit("FAIL G8 artifact_integrity verified role set mismatch")
    passed += 1

    bad_res_gap = copy.deepcopy(result_run)
    bad_res_gap["gaps"] = [{"kind": "missing-source", "summary": "Gap under complete coverage"}]
    bad_vet("./monitoring/results", "#Run", bad_res_gap, "G8 coverage=complete with gaps")

    bad_res_claim = copy.deepcopy(result_run)
    bad_res_claim["results"][0]["kind"] = "supported-claim"
    bad_res_claim["results"][0]["assessment"] = "supported"
    bad_vet("./monitoring/results", "#Run", bad_res_claim, "G8 supported-claim without decisionRef")

    try:
        artifact_integrity.verified_artifacts(
            res_manifest,
            lambda name: b"tampered" if name == "report.md" else (res_bundle_dir / name).read_bytes(),
        )
    except ValueError as exc:
        if "artifact_digest_mismatch" not in str(exc):
            raise SystemExit(f"FAIL G8 unexpected error on tampered digest: {exc}")
        rejected += 1
    else:
        raise SystemExit("FAIL G8 tampered SHA-256 manifest unexpectedly passed")

    # --- G9: engineering-pocs #POCHandoffBundle & #PrototypeReadyPromotionGate ---
    poc_handoff = json.loads((HERE / "synthetic-poc-handoff.json").read_text(encoding="utf-8"))
    poc_promote = json.loads((HERE / "synthetic-poc-promote.json").read_text(encoding="utf-8"))
    poc_pkg = "./contracts/projects/engineering-pocs:engineeringpocs"

    ok_vet(poc_pkg, "#POCHandoffBundle", poc_handoff, "G9 POC handoff bundle (proposed)")
    ok_vet(poc_pkg, "#PrototypeReadyPromotionGate", poc_promote, "G9 POC prototype-ready promotion gate")

    bad_poc_autopromote = copy.deepcopy(poc_handoff)
    bad_poc_autopromote["candidates"][0]["pocState"] = "prototype-ready"
    bad_vet(poc_pkg, "#POCHandoffBundle", bad_poc_autopromote, "G9 handoff auto-promoting past proposed")

    bad_poc_funding = copy.deepcopy(poc_handoff)
    bad_poc_funding["candidates"][0]["priorityBoost"]["priorityWeightOnly"] = False
    bad_vet(poc_pkg, "#POCHandoffBundle", bad_poc_funding, "G9 funding priorityWeightOnly=false")

    bad_poc_inv_gap = copy.deepcopy(poc_promote)
    bad_poc_inv_gap["coverageGaps"][0]["invalidatesRationale"] = True
    bad_vet(poc_pkg, "#PrototypeReadyPromotionGate", bad_poc_inv_gap, "G9 promotion with invalidatesRationale=true gap")

    bad_poc_reject = copy.deepcopy(poc_promote)
    bad_poc_reject["reviewerDecision"]["decision"] = "reject"
    bad_vet(poc_pkg, "#PrototypeReadyPromotionGate", bad_poc_reject, "G9 promotion with reviewer reject")

    print(
        f"Synthetic base template gates (G1/G3/G6/G7/G8/G9) passed: "
        f"{passed} positive admissions, {rejected} adversarial rejections."
    )


if __name__ == "__main__":
    main()
