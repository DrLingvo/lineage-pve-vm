#!/usr/bin/env bash
# Prepares a fresh Ubuntu 24.04 VM as the LineageOS build machine and
# registers it as a self-hosted GitHub Actions runner.
#
# Usage (as root):
#   ./scripts/runner-setup.sh <RUNNER_REGISTRATION_TOKEN>
#
# Token: GitHub repo > Settings > Actions > Runners > New self-hosted runner.

# ============================ CONFIG ================================
GITHUB_REPO_URL="${GITHUB_REPO_URL:-https://github.com/DrLingvo/lineage-pve-vm}"
RUNNER_USER="${RUNNER_USER:-builder}"
RUNNER_NAME="${RUNNER_NAME:-$(hostname)-lineage}"
RUNNER_LABELS="${RUNNER_LABELS:-lineage}"
RUNNER_DIR="${RUNNER_DIR:-/opt/actions-runner}"
ZRAM_PERCENT="${ZRAM_PERCENT:-50}"          # zram swap as % of RAM
GIT_NAME="${GIT_NAME:-lineage-pve-vm builder}"
GIT_EMAIL="${GIT_EMAIL:-builder@localhost}"
# ====================================================================

set -euo pipefail
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"
banner "runner-setup"

[[ $EUID -eq 0 ]] || die "Run as root."
TOKEN="${1:-}"
[[ -n "$TOKEN" ]] || die "Usage: $0 <RUNNER_REGISTRATION_TOKEN>"

# --- sanity checks ----------------------------------------------------
. /etc/os-release
[[ "${ID}" == "ubuntu" ]] || warn "Tested on Ubuntu 24.04, found ${PRETTY_NAME}."
mem_gb=$(( $(awk '/MemTotal/ {print $2}' /proc/meminfo) / 1024 / 1024 ))
cpus=$(nproc)
mkdir -p "${WORK_ROOT}"
disk_gb=$(df -BG --output=avail "${WORK_ROOT}" | tail -1 | tr -dc '0-9')
log "CPU: ${cpus}, RAM: ${mem_gb} GB, free disk at ${WORK_ROOT}: ${disk_gb} GB"
(( mem_gb >= 30 )) || warn "Less than 32 GB RAM: the build may OOM (zram helps)."
(( disk_gb >= 350 )) || warn "Less than 350 GB free: sync + build + ccache may not fit."

# --- packages ----------------------------------------------------------
log "Installing build dependencies"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q \
    bc bison build-essential ccache curl erofs-utils flex g++-multilib gcc-multilib \
    git git-lfs gnupg gperf imagemagick kmod protobuf-compiler python3-protobuf \
    lib32readline-dev lib32z1-dev libdw-dev libelf-dev libgnutls28-dev lz4 \
    libsdl1.2-dev libssl-dev libxml2 libxml2-utils lzop pngcrush rsync schedtool \
    squashfs-tools xsltproc xxd yasm zip unzip zlib1g-dev \
    python-is-python3 python3-ply \
    mtools dosfstools xorriso \
    jq openssh-client zram-tools

# --- zram swap ---------------------------------------------------------
log "Configuring zram swap (${ZRAM_PERCENT}% of RAM)"
sed -i "s/^#\?PERCENT=.*/PERCENT=${ZRAM_PERCENT}/" /etc/default/zramswap
sed -i "s/^#\?ALGO=.*/ALGO=zstd/" /etc/default/zramswap
systemctl restart zramswap || warn "zramswap restart failed"

# --- repo tool ---------------------------------------------------------
log "Installing repo"
curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo -o /usr/local/bin/repo
chmod 0755 /usr/local/bin/repo

# --- build user --------------------------------------------------------
if ! id "${RUNNER_USER}" &>/dev/null; then
    log "Creating user ${RUNNER_USER}"
    useradd -m -s /bin/bash "${RUNNER_USER}"
fi
chown -R "${RUNNER_USER}:${RUNNER_USER}" "${WORK_ROOT}"

sudo -u "${RUNNER_USER}" -H bash -c "
    set -e
    git config --global user.name  '${GIT_NAME}'
    git config --global user.email '${GIT_EMAIL}'
    git config --global trailer.changeid.key 'Change-Id'
    git config --global color.ui false
    git lfs install
    mkdir -p '${CCACHE_DIR}'
    CCACHE_DIR='${CCACHE_DIR}' ccache -M '${CCACHE_SIZE}'
    [ -f ~/.ssh/id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519
"

# --- GitHub Actions runner --------------------------------------------
log "Installing GitHub Actions runner into ${RUNNER_DIR}"
runner_ver=$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest | jq -r .tag_name | sed 's/^v//')
[[ -n "$runner_ver" && "$runner_ver" != "null" ]] || die "Could not determine runner version."
mkdir -p "${RUNNER_DIR}"
if [[ ! -x "${RUNNER_DIR}/config.sh" ]]; then
    curl -fsSL "https://github.com/actions/runner/releases/download/v${runner_ver}/actions-runner-linux-x64-${runner_ver}.tar.gz" \
        | tar -xz -C "${RUNNER_DIR}"
fi
chown -R "${RUNNER_USER}:${RUNNER_USER}" "${RUNNER_DIR}"

if [[ ! -f "${RUNNER_DIR}/.runner" ]]; then
    sudo -u "${RUNNER_USER}" -H "${RUNNER_DIR}/config.sh" --unattended \
        --url "${GITHUB_REPO_URL}" --token "${TOKEN}" \
        --name "${RUNNER_NAME}" --labels "${RUNNER_LABELS}" --replace
else
    log "Runner already configured, skipping registration."
fi

cd "${RUNNER_DIR}"
./svc.sh install "${RUNNER_USER}" || true
./svc.sh start

log "Done. Runner '${RUNNER_NAME}' (labels: self-hosted, ${RUNNER_LABELS}) is online."
log "Public SSH key of ${RUNNER_USER} (add to Proxmox if you use PVE_ISO_TARGET):"
cat "/home/${RUNNER_USER}/.ssh/id_ed25519.pub"
