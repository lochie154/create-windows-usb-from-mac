#!/bin/bash
# create-windows-usb.sh
# Creates a bootable Windows USB drive from an ISO on macOS (Apple Silicon compatible)
# Handles the >4GB install.wim split for FAT32/UEFI compatibility
# Usage: ./create-windows-usb.sh /path/to/windows.iso

set -euo pipefail

# --- Colors ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

info()  { echo -e "${CYAN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
ok()    { echo -e "${GREEN}[ OK ]${NC} $1"; }
err()   { echo -e "${RED}[ERR ]${NC} $1"; }

# --- Preflight checks ---
if [[ $EUID -eq 0 ]]; then
    err "Don't run this as root. The script will sudo when needed."
    exit 1
fi

if [[ $# -lt 1 ]]; then
    err "Usage: $0 /path/to/windows.iso"
    exit 1
fi

ISO_PATH="$1"

if [[ ! -f "$ISO_PATH" ]]; then
    err "ISO file not found: $ISO_PATH"
    exit 1
fi

if [[ "${ISO_PATH##*.}" != "iso" ]]; then
    warn "File doesn't have .iso extension. Proceeding anyway..."
fi

# Check for wimlib
if ! command -v wimlib-imagex &> /dev/null; then
    warn "wimlib not found. It's needed to split install.wim for FAT32 compatibility."
    read -rp "Install wimlib via Homebrew now? [y/N]: " install_wim
    if [[ "$install_wim" =~ ^[Yy]$ ]]; then
        if ! command -v brew &> /dev/null; then
            err "Homebrew not found. Install it first: https://brew.sh"
            exit 1
        fi
        brew install wimlib
        ok "wimlib installed."
    else
        err "wimlib is required. Install with: brew install wimlib"
        exit 1
    fi
fi

# --- List available disks ---
echo ""
info "Listing available external disks..."
echo ""
diskutil list external
echo ""

# --- Select target disk ---
read -rp "Enter the target disk identifier (e.g. disk2): " TARGET_DISK

if [[ -z "$TARGET_DISK" ]]; then
    err "No disk specified."
    exit 1
fi

# Normalize: strip /dev/ prefix if provided
TARGET_DISK="${TARGET_DISK#/dev/}"

DISK_PATH="/dev/$TARGET_DISK"
RDISK_PATH="/dev/r$TARGET_DISK"

# Safety: refuse to write to internal disk
if [[ "$TARGET_DISK" == "disk0" || "$TARGET_DISK" == "disk1" ]]; then
    err "Refusing to operate on $TARGET_DISK — this is likely your internal drive."
    exit 1
fi

# Verify the disk exists
if ! diskutil info "$DISK_PATH" &> /dev/null; then
    err "Disk $DISK_PATH not found."
    exit 1
fi

# Show disk info for confirmation
DISK_SIZE=$(diskutil info "$DISK_PATH" | grep "Disk Size" | awk -F: '{print $2}' | xargs)
echo ""
warn "TARGET: $DISK_PATH ($DISK_SIZE)"
warn "ALL DATA ON THIS DISK WILL BE ERASED."
echo ""
read -rp "Type 'YES' to confirm: " CONFIRM

if [[ "$CONFIRM" != "YES" ]]; then
    info "Aborted."
    exit 0
fi

# --- Format the USB drive ---
info "Formatting $DISK_PATH as MBR / FAT32 (label: WININSTALL)..."
# Use MBR scheme for broadest UEFI boot compat
sudo diskutil eraseDisk MS-DOS "WININSTALL" MBR "$DISK_PATH"
ok "Disk formatted."

# Give the system a moment to settle
sleep 2

# Determine the USB mount point
USB_MOUNT="/Volumes/WININSTALL"
if [[ ! -d "$USB_MOUNT" ]]; then
    err "USB mount point not found at $USB_MOUNT. Check diskutil output."
    exit 1
fi

# --- Mount the ISO ---
# First, detach any stale mounts of this ISO
info "Checking for stale ISO mounts..."
STALE_DEV=$(hdiutil info 2>/dev/null | grep -B 20 "$ISO_PATH" | grep '/dev/disk' | head -1 | awk '{print $1}' || true)
if [[ -n "$STALE_DEV" ]]; then
    warn "Found stale mount on $STALE_DEV — detaching..."
    hdiutil detach "$STALE_DEV" -force 2>/dev/null || true
    sleep 2
fi

info "Mounting ISO..."
ISO_MOUNT_OUTPUT=$(hdiutil attach "$ISO_PATH" -readonly -noverify 2>&1)
# hdiutil output is tab-separated: /dev/diskN\t\t/Volumes/NAME
# Extract the /Volumes/... mount point
ISO_MOUNT=$(echo "$ISO_MOUNT_OUTPUT" | grep '/Volumes/' | sed 's/.*\(\/Volumes\/.*\)/\1/' | tail -1 || true)

if [[ -z "$ISO_MOUNT" ]] || [[ ! -d "$ISO_MOUNT" ]]; then
    err "Failed to mount ISO. Output was:"
    echo "$ISO_MOUNT_OUTPUT"
    exit 1
fi
ok "ISO mounted at: $ISO_MOUNT"

# --- Copy files (excluding install.wim) ---
info "Copying files to USB (this will take several minutes)..."
# Use rsync, exclude the large install.wim
rsync -ah --progress --exclude='sources/install.wim' "$ISO_MOUNT/" "$USB_MOUNT/"
ok "Base files copied."

# --- Handle install.wim ---
WIM_PATH="$ISO_MOUNT/sources/install.wim"

if [[ ! -f "$WIM_PATH" ]]; then
    warn "No sources/install.wim found — might be install.esd instead."
    # Check for install.esd (some ISOs use this; it's usually <4GB)
    ESD_PATH="$ISO_MOUNT/sources/install.esd"
    if [[ -f "$ESD_PATH" ]]; then
        ESD_SIZE=$(stat -f%z "$ESD_PATH")
        if (( ESD_SIZE > 4294967295 )); then
            warn "install.esd is >4GB. Splitting..."
            wimlib-imagex split "$ESD_PATH" "$USB_MOUNT/sources/install.swm" 3800
            ok "install.esd split into .swm chunks."
        else
            info "install.esd is under 4GB, copying directly..."
            cp "$ESD_PATH" "$USB_MOUNT/sources/"
            ok "install.esd copied."
        fi
    else
        warn "No install.wim or install.esd found. The ISO structure may be non-standard."
    fi
else
    WIM_SIZE=$(stat -f%z "$WIM_PATH")
    WIM_SIZE_GB=$(echo "scale=2; $WIM_SIZE / 1073741824" | bc)
    info "install.wim size: ${WIM_SIZE_GB}GB"

    if (( WIM_SIZE > 4294967295 )); then
        info "install.wim exceeds 4GB — splitting into .swm chunks (max 3800MB each)..."
        wimlib-imagex split "$WIM_PATH" "$USB_MOUNT/sources/install.swm" 3800
        ok "install.wim split successfully."
    else
        info "install.wim is under 4GB — copying directly..."
        cp "$WIM_PATH" "$USB_MOUNT/sources/"
        ok "install.wim copied."
    fi
fi

# --- Cleanup ---
info "Unmounting ISO..."
hdiutil detach "$ISO_MOUNT" -quiet 2>/dev/null || true
ok "ISO unmounted."

info "Syncing USB..."
sync

echo ""
echo -e "${GREEN}============================================${NC}"
echo -e "${GREEN}  Bootable Windows USB created successfully  ${NC}"
echo -e "${GREEN}============================================${NC}"
echo ""
info "You can now eject the USB with:"
echo "    diskutil eject $DISK_PATH"
echo ""
info "To boot from it on a target PC:"
echo "  - Plug in the USB"
echo "  - Enter BIOS/UEFI boot menu (usually F12, F2, or DEL at startup)"
echo "  - Select the USB drive (UEFI mode)"
echo ""
