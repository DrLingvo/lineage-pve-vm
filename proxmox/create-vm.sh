#!/usr/bin/env bash
# Creates the LineageOS VM on a Proxmox VE host (run on the host as root).
#
# Usage: ./create-vm.sh [ISO_VOLUME]
#   ISO_VOLUME e.g. local:iso/lineage-23.2-20261205-UNOFFICIAL-virtio_x86_64.iso
#   If omitted, the newest lineage-*virtio_x86_64.iso on ISO_STORAGE is used.

SCRIPT_VERSION="1.0.0"

# ============================ CONFIG ================================
VMID="${VMID:-9100}"
VM_NAME="${VM_NAME:-lineage-mirror}"
CORES="${CORES:-4}"
MEMORY_MB="${MEMORY_MB:-8192}"
DISK_STORAGE="${DISK_STORAGE:-local-lvm}"
ISO_STORAGE="${ISO_STORAGE:-local}"
SYSTEM_DISK_GB="${SYSTEM_DISK_GB:-16}"     # >= 13 GiB for Virtual A/B
DATA_DISK_GB="${DATA_DISK_GB:-128}"        # userdata: apps + restored data
BRIDGE="${BRIDGE:-vmbr0}"
DISPLAY_MODE="${DISPLAY_MODE:-virgl}"      # virgl (3D, needs libgl1 libegl1) | std (Swiftshader)
START_AFTER_CREATE="${START_AFTER_CREATE:-false}"
# ====================================================================

set -euo pipefail
echo "=================================================================="
echo " lineage-pve-vm create-vm v${SCRIPT_VERSION}"
echo "=================================================================="

die() { echo "ERROR: $*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "Run as root on the Proxmox host."
command -v qm >/dev/null || die "qm not found: this is not a Proxmox VE host."
qm status "${VMID}" &>/dev/null && die "VMID ${VMID} already exists. Set VMID=<free id>."

ISO="${1:-}"
if [[ -z "$ISO" ]]; then
    ISO=$(pvesm list "${ISO_STORAGE}" --content iso | awk '{print $1}' \
          | grep -E 'lineage-.*virtio_x86_64\.iso$' | sort | tail -1 || true)
    [[ -n "$ISO" ]] || die "No lineage ISO on storage '${ISO_STORAGE}'. Upload it or pass the volume id."
fi
echo "ISO: ${ISO}"

case "${DISPLAY_MODE}" in
    virgl)
        for pkg in libgl1 libegl1; do
            dpkg -s "$pkg" &>/dev/null || die "VirGL needs '$pkg' on the host: apt install libgl1 libegl1"
        done
        VGA="virtio-gl,memory=256" ;;
    std) VGA="virtio,memory=64" ;;
    *) die "DISPLAY_MODE must be virgl or std" ;;
esac

# Disks must be VirtIO block (vda = system, vdb = userdata), the ISO on SATA.
qm create "${VMID}" \
    --name "${VM_NAME}" \
    --ostype l26 \
    --machine q35 \
    --bios ovmf \
    --efidisk0 "${DISK_STORAGE}:1,efitype=4m,pre-enrolled-keys=0" \
    --cpu host \
    --cores "${CORES}" \
    --memory "${MEMORY_MB}" \
    --balloon 0 \
    --virtio0 "${DISK_STORAGE}:${SYSTEM_DISK_GB},discard=on" \
    --virtio1 "${DISK_STORAGE}:${DATA_DISK_GB},discard=on" \
    --sata0 "${ISO},media=cdrom" \
    --boot "order=sata0;virtio0" \
    --net0 "virtio,bridge=${BRIDGE}" \
    --vga "${VGA}" \
    --tablet 1 \
    --audio0 "device=AC97,driver=spice" \
    --serial0 socket \
    --description "LineageOS standby mirror (lineage-pve-vm). ISO: ${ISO}"

echo "VM ${VMID} created."
echo "Next: start it, pick 'Install LineageOS' in the boot menu, follow README step 4."
echo "After installation detach the ISO:"
echo "  qm set ${VMID} --delete sata0 --boot order=virtio0"

if [[ "${START_AFTER_CREATE}" == "true" ]]; then
    qm start "${VMID}"
    echo "VM started. Open the console in the Proxmox UI."
fi
