#!/usr/bin/env bash
# Shared helpers for lineage-pve-vm scripts. Source, do not execute.

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_VERSION="$(tr -d '[:space:]' < "${REPO_ROOT}/VERSION")"

# shellcheck source=SCRIPTDIR/../config.env
source "${REPO_ROOT}/config.env"

log()  { printf '\033[1;34m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
warn() { printf '\033[1;33m[%s] WARN:\033[0m %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
die()  { printf '\033[1;31m[%s] ERROR:\033[0m %s\n' "$(date +%H:%M:%S)" "$*" >&2; exit 1; }

banner() {
    # $1 = script name
    echo "=================================================================="
    echo " lineage-pve-vm v${PROJECT_VERSION}  -  $1"
    echo "=================================================================="
}

is_true() { [[ "${1,,}" =~ ^(1|y|yes|true|on)$ ]]; }

# GitHub Actions step summary (no-op outside Actions)
summary() { [[ -n "${GITHUB_STEP_SUMMARY:-}" ]] && echo "$*" >> "${GITHUB_STEP_SUMMARY}"; return 0; }
