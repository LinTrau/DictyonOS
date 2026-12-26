#!/usr/bin/env bash
# dictyonos/scripts/make-bootable-image.sh -- build the self-bootable disk image.
#
# This is a thin front end for the flake output packages.bootImage (see
# boot-image.nix): it builds the image if needed and prints the path to the raw
# disk image file, dictyonos-bootable.img. The image contains a FAT32 partition
# with Limine (BIOS stage 1 in the MBR), limine.conf, the multiboot2 kernel copy
# and the stage-1 initramfs, plus the standard ext2 rootfs as partition 2. Boot
# it with scripts/run-vm.sh in image mode:
#
#   DICTYONOS_BOOT_IMAGE="$(scripts/make-bootable-image.sh)" AUTO=1 scripts/run-vm.sh
#   # or simply:
#   AUTO=1 nix run .#boot-image
#
# Usage:
#   scripts/make-bootable-image.sh                 build and print the image path
#   scripts/make-bootable-image.sh -o OUT.img      also copy the image to OUT.img
#   scripts/make-bootable-image.sh -h, --help      this text
#
# The image is built from the already-pinned kernel, initramfs, rootfs and sixos
# configuration; nothing is rebuilt except the small kernel copy patch. The
# result is a raw MBR disk image (not compressed); compress it yourself if you
# need to ship it, e.g. zstd -19 --rm OUT.img.
set -euo pipefail

usage() {
  awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "${BASH_SOURCE[0]}"
}

out=""
while [ $# -gt 0 ]; do
  case "$1" in
    -o|--output)
      [ $# -ge 2 ] || { echo "make-bootable-image: $1 needs a path" >&2; exit 2; }
      out="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "make-bootable-image: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
image="$(nix build --no-link --print-out-paths "$repo#bootImage")/dictyonos-bootable.img"

if [ -n "$out" ]; then
  mkdir -p "$(dirname "$out")"
  cp --reflink=auto "$image" "$out"
  echo "$out"
else
  echo "$image"
fi
