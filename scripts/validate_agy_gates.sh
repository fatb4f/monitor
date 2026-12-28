#!/usr/bin/env bash
# Fail-closed governance gate runner for github.com/fatb4f/monitor.
# Exercises agy-admin-golang embedded CUE v0.18.1 gates (G0, G2, G4, G5, G10)
# with both positive admission fixtures and adversarial rejection mutations.
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "${ROOT}"

# shellcheck source=scripts/cue_pin.env
source "${ROOT}/scripts/cue_pin.env"

for candidate_dir in \
  "${HOME}/.local/bin" \
  "${HOME}/.local/share/cargo/bin" \
  "${CARGO_HOME:+${CARGO_HOME}/bin}" \
  "${HOME}/.local/share/go/bin" \
  "${GOBIN:-}"; do
  if [[ -n "${candidate_dir}" && -d "${candidate_dir}" ]]; then
    case ":${PATH}:" in
      *":${candidate_dir}:"*) ;;
      *) PATH="${candidate_dir}:${PATH}" ;;
    esac
  fi
done

if [[ -n "${CUE_BIN:-}" ]]; then
  if [[ "${CUE_BIN}" == */* ]]; then
    cue_bin_dir="$(dirname "${CUE_BIN}")"
    if [[ -d "${cue_bin_dir}" ]]; then
      cue_bin_dir="$(cd "${cue_bin_dir}" && pwd)"
      if [[ "${PATH}" != "${cue_bin_dir}:"* && "${PATH}" != "${cue_bin_dir}" ]]; then
        PATH="${cue_bin_dir}:${PATH}"
      fi
    fi
  fi
  if ! command -v "${CUE_BIN}" >/dev/null 2>&1; then
    printf 'ERROR: CUE_BIN=%s is not executable (pinned CUE %s / language %s required).\n' \
      "${CUE_BIN}" "${CUE_MODULE_VERSION}" "${CUE_LANGUAGE_VERSION}" >&2
    printf 'Run: bash scripts/install_cue_master.sh\n' >&2
    exit 1
  fi
else
  if ! CUE_BIN="$(command -v cue)"; then
    printf 'ERROR: cue binary not found on PATH (pinned CUE %s / language %s required).\n' \
      "${CUE_MODULE_VERSION}" "${CUE_LANGUAGE_VERSION}" >&2
    printf 'Run: bash scripts/install_cue_master.sh\n' >&2
    exit 1
  fi
fi
export PATH
export CUE_BIN

if ! CUE_VERSION_OUT="$("${CUE_BIN}" version 2>&1)"; then
  printf 'ERROR: failed to execute %s version:\n%s\n' "${CUE_BIN}" "${CUE_VERSION_OUT}" >&2
  printf 'Run: bash scripts/install_cue_master.sh\n' >&2
  exit 1
fi
if ! printf '%s\n' "${CUE_VERSION_OUT}" | grep -Eq 'CUE language version v0\.(19|[2-9][0-9])\.'; then
  printf 'ERROR: CUE v0.19.0+ is required (resolved CUE_BIN=%s).\n' "${CUE_BIN}" >&2
  printf 'Actual cue version:\n%s\n' "${CUE_VERSION_OUT}" >&2
  printf 'Run: bash scripts/install_cue_master.sh\n' >&2
  exit 1
fi
if [[ "${CUE_ALLOW_UNPINNED_V19:-0}" != "1" ]]; then
  if ! printf '%s\n' "${CUE_VERSION_OUT}" | grep -Fxq -- "cue version ${CUE_MODULE_VERSION}" \
    && ! printf '%s\n' "${CUE_VERSION_OUT}" | grep -Eq "^[[:space:]]*vcs\.revision[[:space:]]+${CUE_COMMIT_SHA}[[:space:]]*$"; then
    printf 'ERROR: CUE binary does not match pinned master build %s (commit %s).\n' \
      "${CUE_MODULE_VERSION}" "${CUE_COMMIT_SHA}" >&2
    printf 'Resolved CUE_BIN=%s\n' "${CUE_BIN}" >&2
    printf 'Actual cue version:\n%s\n' "${CUE_VERSION_OUT}" >&2
    printf 'Run: bash scripts/install_cue_master.sh\n' >&2
    exit 1
  fi
fi

resolve_agy_admin() {
  if [[ -n "${AGY_ADMIN_BIN:-}" && -x "${AGY_ADMIN_BIN}" ]]; then
    printf '%s\n' "${AGY_ADMIN_BIN}"
    return 0
  fi
  if command -v agy-admin >/dev/null 2>&1; then
    command -v agy-admin
    return 0
  fi
  if [[ -x "${HOME}/.gemini/config/plugins/agy-admin/scripts/agy-admin.sh" ]]; then
    printf '%s\n' "${HOME}/.gemini/config/plugins/agy-admin/scripts/agy-admin.sh"
    return 0
  fi
  printf 'ERROR: agy-admin binary not found on PATH or plugin dir.\n' >&2
  return 1
}

AGY_ADMIN_BIN="$(resolve_agy_admin)"
export AGY_ADMIN_BIN

resolve_weaver() {
  if [[ -n "${WEAVER_BIN:-}" && -x "${WEAVER_BIN}" ]]; then
    printf '%s\n' "${WEAVER_BIN}"
    return 0
  fi
  if command -v weaver >/dev/null 2>&1; then
    command -v weaver
    return 0
  fi
  printf 'ERROR: weaver binary not found on PATH or WEAVER_BIN.\n' >&2
  return 1
}

WEAVER_BIN="$(resolve_weaver)"
export WEAVER_BIN

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

TREE_POLICY_JSON="${TMP_DIR}/monitor-tree-policy.json"
GATE_POLICY_JSON="${TMP_DIR}/monitor-check-gate-policy.json"
"${CUE_BIN}" export ./contracts/governance -e monitorTreePolicy --out json > "${TREE_POLICY_JSON}"
"${CUE_BIN}" export ./contracts/governance -e monitorCheckGatePolicy --out json > "${GATE_POLICY_JSON}"

FIXTURES="${ROOT}/contracts/governance/testdata"
PASSED=0
REJECTED=0

expect_pass() {
  local label="$1"
  shift
  local out
  if ! out="$("$@" 2>&1)"; then
    printf 'FAIL [expected pass] %s:\n%s\n' "${label}" "${out}" >&2
    exit 1
  fi
  PASSED=$((PASSED + 1))
}

expect_fail() {
  local label="$1"
  shift
  local out
  if out="$("$@" 2>&1)"; then
    printf 'FAIL [expected rejection] %s unexpectedly succeeded:\n%s\n' "${label}" "${out}" >&2
    exit 1
  fi
  REJECTED=$((REJECTED + 1))
}

# --- G0: Workspace Policy Overlay (.agents/agy-admin.cue) ---
expect_pass "G0 workspace policy check" "${AGY_ADMIN_BIN}" policy check --workspace "${ROOT}"

BAD_WS="${TMP_DIR}/bad-ws"
mkdir -p "${BAD_WS}/.agents"
printf 'unknownGuardField: true\n' > "${BAD_WS}/.agents/agy-admin.cue"
expect_fail "G0 adversarial unknown overlay key" "${AGY_ADMIN_BIN}" policy check --workspace "${BAD_WS}"

# --- G2: Git Worktree Seed & Monitor Tree Policy ---
expect_pass "G2 valid monitor worktree seed" \
  "${AGY_ADMIN_BIN}" guard seed --input "${FIXTURES}/agy-seed-valid.json" --policy "${TREE_POLICY_JSON}"

python3 - "${FIXTURES}/agy-seed-valid.json" "${TMP_DIR}" <<'PY'
import copy, json, pathlib, sys
base = json.loads(pathlib.Path(sys.argv[1]).read_text())
out = pathlib.Path(sys.argv[2])

mutations = {
    "seed-dirty.json": lambda d: d["treeSnapshot"].__setitem__("untracked", ["scratch.tmp"]),
    "seed-secret.json": lambda d: d["treeSnapshot"]["entries"].append({"path": ".env.local", "kind": "file", "mode": "0600"}),
    "seed-disallowed-root.json": lambda d: d["treeSnapshot"]["entries"].append({"path": "rogue/file.txt", "kind": "file", "mode": "0644"}),
    "seed-host-plugins.json": lambda d: d["treeSnapshot"]["entries"].append({"path": ".agents/plugins.json", "kind": "file", "mode": "0644"}),
    "seed-commit-mismatch.json": lambda d: d.__setitem__("baseCommit", "9" * 40),
    "seed-worker-from-main.json": lambda d: (d.__setitem__("baseRef", "refs/heads/main"), d["treeSnapshot"].__setitem__("ref", "refs/heads/main")),
    "seed-unlocked-integration.json": lambda d: (d.__setitem__("baseRef", "refs/heads/main"), d["treeSnapshot"].__setitem__("ref", "refs/heads/main"), d.__setitem__("targetRole", "integration"), d.__setitem__("targetBranch", "integration/main"), d.__setitem__("locked", False)),
}
for name, fn in mutations.items():
    data = copy.deepcopy(base)
    fn(data)
    (out / name).write_text(json.dumps(data, indent=2) + "\n")
PY

for bad in seed-dirty.json seed-secret.json seed-disallowed-root.json seed-host-plugins.json seed-commit-mismatch.json seed-worker-from-main.json seed-unlocked-integration.json; do
  expect_fail "G2 adversarial ${bad}" \
    "${AGY_ADMIN_BIN}" guard seed --input "${TMP_DIR}/${bad}" --policy "${TREE_POLICY_JSON}"
done

# --- G2b: Worktree Topology Hygiene ---
expect_pass "G2b valid worktree topology" \
  "${AGY_ADMIN_BIN}" guard topology --input "${FIXTURES}/agy-topology-valid.json"

python3 - "${FIXTURES}/agy-topology-valid.json" "${TMP_DIR}" <<'PY'
import copy, json, pathlib, sys
base = json.loads(pathlib.Path(sys.argv[1]).read_text())
out = pathlib.Path(sys.argv[2])
unpruned = copy.deepcopy(base)
unpruned["worktrees"][2]["mergedIntoIntegration"] = True
(out / "topo-unpruned-merged.json").write_text(json.dumps(unpruned, indent=2) + "\n")
PY

expect_fail "G2b adversarial unpruned merged worker worktree" \
  "${AGY_ADMIN_BIN}" guard topology --input "${TMP_DIR}/topo-unpruned-merged.json"

# --- G4: Weaver V2 Semconv, Formatted CUE Projection & Live-Check ---
expect_pass "G4 Weaver V2 registry check (--future)" \
  "${WEAVER_BIN}" registry check --v2 --future -r "${ROOT}/semconv/model" --diagnostic-format json
expect_pass "G4 Weaver V2 semconv check + formatted CUE parity" \
  python3 scripts/render_run_bundle.py --check-semconv-gen

LIVE_CHECK_VALID_JSON="${TMP_DIR}/live-check-valid.out.json"
LIVE_CHECK_VALID_ERR="${TMP_DIR}/live-check-valid.err"
if ! "${WEAVER_BIN}" registry live-check --v2 \
    --config "${ROOT}/semconv/live-check.weaver.toml" \
    -r "${ROOT}/semconv/model" \
    --advice-policies builtin://otel.rego \
    --advice-policies "${ROOT}/semconv/policies/live_check/strict_enums.rego" \
    --input-source "${ROOT}/semconv/testdata/live-check-valid.json" \
    --input-format json \
    --format json \
    --no-stream > "${LIVE_CHECK_VALID_JSON}" 2> "${LIVE_CHECK_VALID_ERR}"; then
  printf 'FAIL [expected pass] G4 Weaver V2 live-check valid span:\n%s\n%s\n' \
    "$(cat "${LIVE_CHECK_VALID_ERR}")" "$(cat "${LIVE_CHECK_VALID_JSON}")" >&2
  exit 1
fi
expect_pass "G4 Weaver V2 live-check valid span assertions (matched monitor.run.stage, 0 violations)" \
  python3 - "${LIVE_CHECK_VALID_JSON}" <<'PY'
import json, pathlib, sys
report = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
stats = report["statistics"]
seen_stage = stats.get("seen_registry_spans", {}).get("monitor.run.stage", 0)
violations = stats.get("advice_level_counts", {}).get("violation", 0)
non_reg_attrs = stats.get("seen_non_registry_attributes", {})
matcher_errors = [m for m in stats.get("matchers", []) if m.get("errors", 0) > 0]
if seen_stage < 1:
    raise SystemExit(f"expected seen_registry_spans['monitor.run.stage'] >= 1, got {seen_stage}")
if violations != 0:
    raise SystemExit(f"expected 0 violations on live-check-valid.json, got {violations}")
if non_reg_attrs:
    raise SystemExit(f"expected no non-registry attributes, got {non_reg_attrs}")
if matcher_errors:
    raise SystemExit(f"unexpected matcher errors: {matcher_errors}")
PY

LIVE_CHECK_BAD_JSON="${TMP_DIR}/live-check-invalid-enum.out.json"
LIVE_CHECK_BAD_ERR="${TMP_DIR}/live-check-invalid-enum.err"
if "${WEAVER_BIN}" registry live-check --v2 \
    --config "${ROOT}/semconv/live-check.weaver.toml" \
    -r "${ROOT}/semconv/model" \
    --advice-policies builtin://otel.rego \
    --advice-policies "${ROOT}/semconv/policies/live_check/strict_enums.rego" \
    --input-source "${ROOT}/semconv/testdata/live-check-invalid-enum.json" \
    --input-format json \
    --format json \
    --no-stream > "${LIVE_CHECK_BAD_JSON}" 2> "${LIVE_CHECK_BAD_ERR}"; then
  printf 'FAIL [expected rejection] G4 Weaver V2 live-check bogus enum unexpectedly succeeded:\n%s\n' \
    "$(cat "${LIVE_CHECK_BAD_JSON}")" >&2
  exit 1
fi
if ! python3 - "${LIVE_CHECK_BAD_JSON}" <<'PY'
import json, pathlib, sys
report = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
stats = report["statistics"]
seen_stage = stats.get("seen_registry_spans", {}).get("monitor.run.stage", 0)
violations = stats.get("advice_level_counts", {}).get("violation", 0)
if seen_stage < 1:
    raise SystemExit(f"expected seen_registry_spans['monitor.run.stage'] >= 1, got {seen_stage}")
if violations < 1:
    raise SystemExit(f"expected >= 1 violation on live-check-invalid-enum.json, got {violations}")
found_enum_violation = False
for sample in report.get("samples", []):
    span = sample.get("span")
    if not span:
        continue
    for attr in span.get("attributes", []):
        for adv in attr.get("live_check_result", {}).get("all_advice", []):
            ctx = adv.get("context") or {}
            if (
                adv.get("level") == "violation"
                and adv.get("id") == "undefined_enum_variant"
                and ctx.get("attribute_key") == "monitor.fsm.state"
                and ctx.get("attribute_value") == "BOGUS_STATE"
            ):
                found_enum_violation = True
if not found_enum_violation:
    raise SystemExit("expected undefined_enum_variant violation for monitor.fsm.state=BOGUS_STATE")
PY
then
  printf 'FAIL [expected rejection] G4 Weaver V2 live-check bogus enum did not report expected violation:\n%s\n%s\n' \
    "$(cat "${LIVE_CHECK_BAD_ERR}")" "$(cat "${LIVE_CHECK_BAD_JSON}")" >&2
  exit 1
fi
REJECTED=$((REJECTED + 1))

# --- G5: OTel GenAI Span Redaction ---
expect_pass "G5 clean redacted span" \
  "${AGY_ADMIN_BIN}" guard span --input "${FIXTURES}/agy-span-clean.json" --redaction=true
expect_fail "G5 adversarial gen_ai.prompt leak" \
  "${AGY_ADMIN_BIN}" guard span --input "${FIXTURES}/agy-span-leaky.json" --redaction=true

printf '{"gen_ai.operation.name":"execute_tool","gen_ai.completion":"secret completion"}\n' > "${TMP_DIR}/span-completion.json"
printf '{"gen_ai.operation.name":"execute_tool","gen_ai.tool.call.arguments":"{\\"token\\":\\"x\\"}"}\n' > "${TMP_DIR}/span-args.json"
expect_fail "G5 adversarial gen_ai.completion leak" \
  "${AGY_ADMIN_BIN}" guard span --input "${TMP_DIR}/span-completion.json" --redaction=true
expect_fail "G5 adversarial gen_ai.tool.call.arguments leak" \
  "${AGY_ADMIN_BIN}" guard span --input "${TMP_DIR}/span-args.json" --redaction=true

# --- G10: Basic Workflow Envelope & CI Merge Readiness ---
expect_pass "G10 valid basic workflow envelope" \
  "${AGY_ADMIN_BIN}" guard workflow --input "${FIXTURES}/agy-workflow-valid.json"
expect_pass "G10 valid CI merge readiness (ALLOW_MERGE)" \
  "${AGY_ADMIN_BIN}" guard merge --input "${FIXTURES}/agy-ci-merge-valid.json" --policy "${GATE_POLICY_JSON}"

python3 - "${FIXTURES}/agy-workflow-valid.json" "${FIXTURES}/agy-ci-merge-valid.json" "${TMP_DIR}" <<'PY'
import copy, json, pathlib, sys
wf_base = json.loads(pathlib.Path(sys.argv[1]).read_text())
ci_base = json.loads(pathlib.Path(sys.argv[2]).read_text())
out = pathlib.Path(sys.argv[3])

wf_sha_bad = copy.deepcopy(wf_base)
wf_sha_bad["pullRequest"]["headCommit"] = "c" * 40
wf_sha_bad["pullRequest"]["graphqlPR"]["headRefOid"] = "c" * 40
wf_sha_bad["pullRequest"]["cliView"]["headRefOid"] = "c" * 40
(out / "wf-sha-mismatch.json").write_text(json.dumps(wf_sha_bad, indent=2) + "\n")

wf_span_bad = copy.deepcopy(wf_base)
wf_span_bad["telemetrySpan"]["attributes"]["gen_ai.prompt"] = "raw prompt leak"
(out / "wf-span-leak.json").write_text(json.dumps(wf_span_bad, indent=2) + "\n")

wf_no_milestone = copy.deepcopy(wf_base)
del wf_no_milestone["planning"]["parentIssue"]["milestone"]
(out / "wf-missing-milestone.json").write_text(json.dumps(wf_no_milestone, indent=2) + "\n")

ci_draft = copy.deepcopy(ci_base)
ci_draft["workflow"]["pullRequest"]["draft"] = True
ci_draft["workflow"]["pullRequest"]["graphqlPR"]["isDraft"] = True
ci_draft["workflow"]["pullRequest"]["cliView"]["isDraft"] = True
(out / "ci-draft-hold.json").write_text(json.dumps(ci_draft, indent=2) + "\n")

ci_missing_check = copy.deepcopy(ci_base)
ci_missing_check["graphqlCheckRuns"] = []
ci_missing_check["cliChecks"]["checks"] = []
(out / "ci-missing-check.json").write_text(json.dumps(ci_missing_check, indent=2) + "\n")

ci_stale_telemetry = copy.deepcopy(ci_base)
ci_stale_telemetry["telemetry"]["fresh"] = False
(out / "ci-stale-telemetry.json").write_text(json.dumps(ci_stale_telemetry, indent=2) + "\n")

ci_unredacted = copy.deepcopy(ci_base)
ci_unredacted["telemetry"]["redactionClean"] = False
(out / "ci-unredacted.json").write_text(json.dumps(ci_unredacted, indent=2) + "\n")
PY

expect_fail "G10 adversarial workflow SHA mismatch" \
  "${AGY_ADMIN_BIN}" guard workflow --input "${TMP_DIR}/wf-sha-mismatch.json"
expect_fail "G10 adversarial workflow span redaction leak" \
  "${AGY_ADMIN_BIN}" guard workflow --input "${TMP_DIR}/wf-span-leak.json"
expect_fail "G10 adversarial workflow missing parent milestone" \
  "${AGY_ADMIN_BIN}" guard workflow --input "${TMP_DIR}/wf-missing-milestone.json"
expect_fail "G10 adversarial draft PR (HOLD)" \
  "${AGY_ADMIN_BIN}" guard merge --input "${TMP_DIR}/ci-draft-hold.json" --policy "${GATE_POLICY_JSON}"
expect_fail "G10 adversarial missing required check" \
  "${AGY_ADMIN_BIN}" guard merge --input "${TMP_DIR}/ci-missing-check.json" --policy "${GATE_POLICY_JSON}"
expect_fail "G10 adversarial stale telemetry sign-off" \
  "${AGY_ADMIN_BIN}" guard merge --input "${TMP_DIR}/ci-stale-telemetry.json" --policy "${GATE_POLICY_JSON}"
expect_fail "G10 adversarial unredacted telemetry sign-off" \
  "${AGY_ADMIN_BIN}" guard merge --input "${TMP_DIR}/ci-unredacted.json" --policy "${GATE_POLICY_JSON}"

printf 'AGY-Admin governance gates passed: %d positive admissions, %d adversarial rejections.\n' "${PASSED}" "${REJECTED}"
