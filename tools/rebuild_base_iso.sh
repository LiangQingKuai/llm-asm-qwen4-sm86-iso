#!/usr/bin/env bash
# Rebuild dist/base.iso from upstream llm.asm sources (Linux / WSL2 only).
#
# You need:
#   - nasm >= 2.16      (Ubuntu 22.04 ships 2.15.05, which rejects -w-reloc-abs-dword)
#   - mtools, xorriso, dosfstools
#   - the upstream repo checkout
#   - YOUR OWN copy of GSP.DAT (gsp_ga10x.bin extracted from an NVIDIA driver)
#
# This is what the prebuilt dist/base.iso was produced with. Reproducing it
# locally is the clean way to avoid redistributing NVIDIA's firmware blob.
#
#   ./rebuild_base_iso.sh /path/to/llm.asm  /path/to/gsp_ga10x.bin  out/base.iso
#
set -euo pipefail

REPO="${1:?usage: rebuild_base_iso.sh <llm.asm repo> <gsp_ga10x.bin> <out.iso>}"
GSP="${2:?missing gsp_ga10x.bin}"
OUT="${3:?missing output path}"

need() { command -v "$1" >/dev/null || { echo "missing tool: $1" >&2; exit 1; }; }
need nasm; need mformat; need mcopy; need mmd; need xorriso; need python3

NASM_V="$(nasm -v | awk '{print $3}')"
if [ "$(printf '%s\n2.16\n' "$NASM_V" | sort -V | head -1)" != "2.16" ]; then
    echo "nasm $NASM_V is too old, need >= 2.16 (build from https://www.nasm.us/pub/nasm/releasebuilds/)" >&2
    exit 1
fi

# Upstream manifest checks MODEL and FIRMWARE hashes; any Qwen3-0.6B Q8_0
# .asmbin satisfies the MODEL slot, it is not used by the Qwen35 payload.
MODEL="$(mktemp -d)/model.asmbin"
echo "[1/4] fetching the MODEL placeholder (Qwen3-0.6B Q8_0, ~30 s)"
(cd "$REPO" && GPU_EFI=1 bash scripts/ci_fetch_model.sh 0.6b q8_0 >/dev/null 2>&1 || true)
FOUND="$(find "$REPO" -name 'qwen3-0.6b-q8_0*.asmbin' -size +1M | head -1)"
[ -n "$FOUND" ] || { echo "could not fetch/export the MODEL placeholder" >&2; exit 1; }
cp -f "$FOUND" "$MODEL"

echo "[2/4] building BOOTX64_QWEN35.EFI"
make -C "$REPO/00-engine/baremetal" qwen35-efi TARGET=nvidia-ga10x MODEL="$MODEL" FIRMWARE="$GSP"

echo "[3/4] building the 100 MiB FAT32 ESP"
WORK="$(mktemp -d)"
mkdir -p "$WORK/optical"
truncate -s 100M "$WORK/optical/esp.img"
# mkfs.fat is the upstream tool; mformat is the mtools equivalent
if command -v mkfs.fat >/dev/null; then
    mkfs.fat -F 32 -n QWEN35EFI "$WORK/optical/esp.img" >/dev/null
else
    mformat -F -v QWEN35EFI -i "$WORK/optical/esp.img" ::
fi
mmd -i "$WORK/optical/esp.img" ::/EFI ::/EFI/BOOT
mcopy -i "$WORK/optical/esp.img" "$REPO/00-engine/baremetal/build/BOOTX64_QWEN35.EFI" ::/EFI/BOOT/BOOTX64.EFI
mcopy -i "$WORK/optical/esp.img" "$GSP" ::/GSP.DAT

echo "[4/4] building the El Torito UEFI ISO"
mkdir -p "$(dirname "$OUT")"
( cd "$WORK/optical" && xorriso -as mkisofs -quiet -V QWEN35BM -e esp.img -no-emul-boot -o "$OUT" . )

ls -l "$OUT"
xorriso -indev "$OUT" -report_el_torito plain | grep -E 'El Torito (boot img|img path)' || true
echo "done: $OUT ($(stat -c%s "$OUT") bytes, must be <= 109051904)"