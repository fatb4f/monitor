#!/usr/bin/env bash
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
cd "${ROOT}"

# shellcheck source=scripts/cue_pin.env
source "${ROOT}/scripts/cue_pin.env"

# Resolve pinned CUE v0.19.0+, Weaver, and agy-admin deterministically across host XDG dirs and CI.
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

section() {
  printf '\n== %s ==\n' "$1"
}

section "CUE contracts (G1)"
"${CUE_BIN}" fmt --check ./... .agents/agy-admin.cue
"${CUE_BIN}" vet -c=false ./registry.cue
"${CUE_BIN}" vet -c=false ./contracts/architecture ./oss-landscapes/contracts
"${CUE_BIN}" vet -c ./contracts/governance
"${CUE_BIN}" vet -c cue.mod/gen/otel_semconv/semconv_gen.cue
"${CUE_BIN}" vet -c=false ./contracts/projects/engineering-pocs:engineeringpocs
"${CUE_BIN}" vet -c=false ./contracts/world/engineering-signals:engineeringsignals
"${CUE_BIN}" vet -c=false ./contracts/world/industrial-signals:industrialsignals
"${CUE_BIN}" vet -c=false ./contracts/world/industrial-constraints:industrialconstraints
"${CUE_BIN}" vet -c=false ./contracts/world/canada-clean-energy:cleanenergy
"${CUE_BIN}" vet -c=false ./contracts/world/canada-climate-readiness:climatereadiness
"${CUE_BIN}" vet -c=false ./contracts/world/financial-signals:financialsignals
"${CUE_BIN}" vet -c=false ./contracts/world/resource-allocation:resourceallocation
"${CUE_BIN}" vet -c=false ./contracts/world/financial-opportunities:financialopportunities
"${CUE_BIN}" vet -c=false ./contracts/state:state
"${CUE_BIN}" vet -c=false ./contracts/workers/upstream-monitor:upstreammonitor
"${CUE_BIN}" vet -c=false ./contracts/workers/upstream-monitor/profiles_oss_landscapes
"${CUE_BIN}" vet -c=false ./contracts/workers/upstream-monitor/profiles_ctrl
"${CUE_BIN}" vet -c=false ./contracts/workers/upstream-monitor/profiles_epistemic_plant_bootstrap
"${CUE_BIN}" vet -c=false ./contracts/workers/upstream-monitor/profiles_biochemical_wearables
"${CUE_BIN}" vet -c=false ./contracts/workers/upstream-monitor/profiles_cyber_incidents
"${CUE_BIN}" vet -c=false ./contracts/workers/upstream-monitor/profiles_synthetic_base
"${CUE_BIN}" vet -c ./python-stack:pythonstack
"${CUE_BIN}" vet -c=false ./monitoring ./monitoring/results
"${CUE_BIN}" vet -c ./monitoring/montreal-maker-resources
"${CUE_BIN}" vet -c ./monitoring/nlp
"${CUE_BIN}" export . -e monitoringCatalog --out json >/dev/null
"${CUE_BIN}" export ./monitoring -e worktreeProfile >/dev/null
"${CUE_BIN}" export ./contracts/architecture -e upstreamMonitorDAG --out json >/dev/null
"${CUE_BIN}" export ./contracts/workers/upstream-monitor/profiles_synthetic_base -e publicContract --out json >/dev/null

section "AGY-Admin governance & Weaver V2 gates (G0, G2, G4, G5, G10)"
bash scripts/validate_agy_gates.sh

section "Synthetic upstream-monitor base template gates (G1, G3, G6, G7, G8, G9)"
python3 contracts/workers/upstream-monitor/profiles_synthetic_base/testdata/check.py

section "Catalog, packaging, profiles & Review Desk"
python3 scripts/project_monitoring_catalog.py --check
python3 monitoring/tests/check_catalog.py
python3 monitoring/results/generate_types.py --check
python3 python-stack/project_to_toml.py check monitoring/nlp
python3 python-stack/project_to_toml.py check monitoring/montreal-maker-resources
python3 monitoring/tests/check_montreal_maker_resources.py
python3 monitoring/tests/check_landscapes.py
python3 contracts/workers/upstream-monitor/profiles_biochemical_wearables/testdata/check.py
python3 -m monitoring.tests.check_results_desk --collections-only

section "Monitoring & NLP unit tests"
python3 -m unittest -v \
  monitoring.tests.test_nlp_pipeline \
  monitoring.tests.test_results \
  monitoring.tests.test_industrial_signals \
  monitoring.tests.test_constraints_results

section "Industrial signals historical audit"
python3 -m monitoring.results.industrial_audit >/dev/null

printf '\nAll monitor validation suites (G0-G11) passed.\n'
