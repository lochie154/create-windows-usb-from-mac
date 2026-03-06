# create-windows-usb

A bash script to create a bootable Windows USB drive from an ISO on macOS (Apple Silicon compatible).

Handles the common FAT32 limitation where `install.wim` exceeds 4GB by automatically splitting it using `wimlib`.

## Requirements

- macOS (tested on Apple Silicon / Sequoia)
- [Homebrew](https://brew.sh)
- `wimlib` (the script will offer to install it for you)
- A USB drive (8GB+ recommended)
- A Windows `.iso` file

## Usage

```bash
git clone https://github.com/YOUR_USERNAME/create-windows-usb.git
cd create-windows-usb
chmod +x create-windows-usb.sh
./create-windows-usb.sh /path/to/windows.iso
```

The script will:

1. Check for `wimlib` and offer to install it via Homebrew if missing
2. List your external disks
3. Ask you to select the target USB drive
4. Confirm before erasing (you must type `YES`)
5. Format the USB as MBR/FAT32
6. Mount the ISO and copy all files
7. Automatically split `install.wim` if it exceeds 4GB
8. Clean up and report success

## Booting from the USB

1. Plug the USB into the target PC
2. Enter the BIOS/UEFI boot menu (usually **F12**, **F2**, or **DEL** at startup)
3. Select the USB drive in **UEFI mode**
4. Follow the Windows installer

> **Note:** This creates a bootable USB for x86/x64 PCs. Apple Silicon Macs cannot natively boot Windows from USB — use [UTM](https://mac.getutm.app) or [Parallels](https://www.parallels.com) for that.

## Troubleshooting

### `Resource busy` when mounting ISO

The ISO is still attached from a previous attempt. Find and detach it:

```bash
hdiutil info | grep image-path
hdiutil detach /dev/diskN -force
```

Replace `diskN` with the disk shown in the output. The script attempts to handle this automatically, but a manual detach may be needed if it was mounted outside the script.

### Script exits silently after "Checking for stale ISO mounts"

This was a bug in earlier versions caused by `set -e` and `grep` returning exit code 1 on no match. Make sure you have the latest version of the script.

### `wimlib` not found

Install it manually:

```bash
brew install wimlib
```

### USB not showing up in disk list

- Unplug and replug the USB drive
- Check it appears in `diskutil list external`
- Try a different USB port

### `install.wim` not found

Some Windows ISOs use `install.esd` instead of `install.wim`. The script handles both formats. If neither is found, the ISO may be non-standard or corrupted — try re-downloading it from [Microsoft's official site](https://www.microsoft.com/software-download/windows11).

### Slow copy speeds

USB flash drive write speeds vary wildly. Expect 5–10 minutes on a decent USB 3.0 drive, up to 20+ minutes on cheaper drives. The `rsync --progress` output shows live transfer rates.

### Format fails or USB mount point not found

- Make sure no other app is using the USB drive (close Finder windows, eject in Disk Utility)
- Try formatting manually first: `sudo diskutil eraseDisk MS-DOS "WININSTALL" MBR /dev/diskN`

## Safety

- Only lists external disks — won't show your internal drive
- Refuses to operate on `disk0` or `disk1`
- Requires explicit `YES` confirmation before erasing anything
- Does not run as root (uses `sudo` only for `diskutil` commands)

## License

MIT
