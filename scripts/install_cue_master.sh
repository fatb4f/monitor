#!/usr/bin/env bash
# Install and verify the pinned cue-lang/cue master binary defined in scripts/cue_pin.env.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PIN_FILE="${SCRIPT_DIR}/cue_pin.env"

if [[ ! -f "${PIN_FILE}" ]]; then
  printf 'ERROR: Pin file not found: %s\n' "${PIN_FILE}" >&2
  exit 1
fi

# Preserve any caller environment overrides before sourcing defaults from cue_pin.env.
_override_module_version="${CUE_MODULE_VERSION:-}"
_override_module_sum="${CUE_MODULE_SUM:-}"
_override_commit_sha="${CUE_COMMIT_SHA:-}"
_override_language_version="${CUE_LANGUAGE_VERSION:-}"

# shellcheck source=scripts/cue_pin.env
source "${PIN_FILE}"

CUE_MODULE_VERSION="${_override_module_version:-${CUE_MODULE_VERSION}}"
CUE_MODULE_SUM="${_override_module_sum:-${CUE_MODULE_SUM}}"
CUE_COMMIT_SHA="${_override_commit_sha:-${CUE_COMMIT_SHA}}"
CUE_LANGUAGE_VERSION="${_override_language_version:-${CUE_LANGUAGE_VERSION}}"

# Pre-check Go >= 1.26.0 (fail fast if Go is missing, stale, or blocked by GOTOOLCHAIN=local).
if ! command -v go >/dev/null 2>&1; then
  printf 'ERROR: go executable not found on PATH; Go >= 1.26.0 is required to install CUE %s.\n' \
    "${CUE_MODULE_VERSION}" >&2
  exit 1
fi

GO_VERSION_RAW="$(go version)"
if [[ "${GO_VERSION_RAW}" =~ go([0-9]+)\.([0-9]+)(\.([0-9]+))?([[:space:]]|-|$) ]]; then
  GO_MAJOR="${BASH_REMATCH[1]}"
  GO_MINOR="${BASH_REMATCH[2]}"
  GO_PATCH="${BASH_REMATCH[4]:-0}"
else
  printf 'ERROR: Unable to parse Go version from: %s\n' "${GO_VERSION_RAW}" >&2
  exit 1
fi

if (( GO_MAJOR < 1 || (GO_MAJOR == 1 && GO_MINOR < 26) )); then
  GO_TOOLCHAIN_VAL="${GOTOOLCHAIN:-$(go env GOTOOLCHAIN 2>/dev/null || printf 'unknown')}"
  printf "ERROR: Go >= 1.26.0 is required to build CUE %s (found go%s.%s.%s from '%s'; GOTOOLCHAIN=%s).\n" \
    "${CUE_MODULE_VERSION}" "${GO_MAJOR}" "${GO_MINOR}" "${GO_PATCH}" "${GO_VERSION_RAW}" "${GO_TOOLCHAIN_VAL}" >&2
  printf 'Upgrade Go to >= 1.26.0 (or unset GOTOOLCHAIN=local) and retry.\n' >&2
  exit 1
fi

CUE_INSTALL_DIR="${CUE_INSTALL_DIR:-${GOBIN:-${HOME}/.local/share/go/bin}}"
mkdir -p "${CUE_INSTALL_DIR}"
CUE_BIN_PATH="${CUE_INSTALL_DIR}/cue"

GOBIN="${CUE_INSTALL_DIR}" go install -trimpath "cuelang.org/go/cmd/cue@${CUE_MODULE_VERSION}"

if [[ ! -x "${CUE_BIN_PATH}" ]]; then
  printf 'ERROR: Expected installed cue binary at %s, but it is missing or not executable.\n' \
    "${CUE_BIN_PATH}" >&2
  exit 1
fi

INSTALLED_VERSION="$("${CUE_BIN_PATH}" version)"
if ! printf '%s\n' "${INSTALLED_VERSION}" | grep -Fxq -- "cue version ${CUE_MODULE_VERSION}"; then
  printf 'ERROR: Installed cue version mismatch.\nExpected line: cue version %s\nActual output:\n%s\n' \
    "${CUE_MODULE_VERSION}" "${INSTALLED_VERSION}" >&2
  exit 1
fi
if ! printf '%s\n' "${INSTALLED_VERSION}" | grep -Fxq -- "CUE language version ${CUE_LANGUAGE_VERSION}"; then
  printf 'ERROR: Installed CUE language version mismatch.\nExpected line: CUE language version %s\nActual output:\n%s\n' \
    "${CUE_LANGUAGE_VERSION}" "${INSTALLED_VERSION}" >&2
  exit 1
fi

INSTALLED_MODINFO="$(go version -m "${CUE_BIN_PATH}")"
EXPECTED_MOD_LINE=$'\tmod\tcuelang.org/go\t'"${CUE_MODULE_VERSION}"$'\t'"${CUE_MODULE_SUM}"
if ! printf '%s\n' "${INSTALLED_MODINFO}" | grep -Fxq -- "${EXPECTED_MOD_LINE}"; then
  printf 'ERROR: Installed cue binary failed Go module checksum verification.\n' >&2
  printf 'Expected: %s\n' "${EXPECTED_MOD_LINE}" >&2
  printf 'Actual module lines:\n' >&2
  printf '%s\n' "${INSTALLED_MODINFO}" | grep -E $'^\t(path|mod)\t' >&2 || true
  exit 1
fi

printf 'Installed CUE binary: %s\n' "${CUE_BIN_PATH}"
printf 'Verified module: cuelang.org/go %s (%s)\n' "${CUE_MODULE_VERSION}" "${CUE_MODULE_SUM}"
printf 'Commit SHA: %s\n' "${CUE_COMMIT_SHA}"
printf '%s\n' "${INSTALLED_VERSION}"
