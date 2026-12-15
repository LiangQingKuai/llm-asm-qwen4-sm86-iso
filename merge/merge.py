#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""llm.asm SM86 prebuild - merge a Qwen4-35B-A3B GGUF pair into a bootable ISO.

Cross-platform (Linux / macOS / Windows). Identical bytes to merge.ps1 and to
upstream 00-engine/baremetal/qwen35/pack_iso.sh:

    [0 .. 104 MiB)      base.iso
    [104 MiB .. +4096)  ASMLGGUF superblock: <8sQQQQ, magic/gguf_sz/gguf_off/ple_sz/ple_off
    [gguf_off ..)       shard 1
    [ple_off ..)        shard 2 (PLE table), 4096-aligned
    tail                zero pad to 64 KiB

Usage:
    python3 merge.py --base dist/base.iso --shard1 s1.gguf --shard2 s2.gguf --out llm-asm-x64-sm86.iso
"""
import argparse
import os
import shutil
import struct
import sys
import time

SUPER_OFF = 104 * 1024 * 1024
SB_SIZE = 4096
MAGIC = b"ASMLGGUF"
CHUNK = 16 * 1024 * 1024


def align_up(x, a):
    return ((x + a - 1) // a) * a


def human(n):
    n = float(n)
    for u in ("B", "KB", "MB", "GB", "TB"):
        if n < 1024 or u == "TB":
            return ("%d%s" % (n, u)) if u == "B" else ("%.2f%s" % (n, u))
        n /= 1024.0


def check_gguf(path, label):
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        head = f.read(24)
    if len(head) < 24 or head[:4] != b"GGUF":
        sys.exit("[FAIL] %s is not a GGUF file: %s" % (label, path))
    ver = struct.unpack("<I", head[4:8])[0]
    nt = struct.unpack("<Q", head[8:16])[0]
    print("  %-10s %14s  GGUF v%d  tensors=%d" % (label, human(size), ver, nt))
    return size


def stream(dst, src, label, done_before, total, t0):
    size = os.path.getsize(src)
    done = 0
    nxt = 0
    with open(src, "rb") as f:
        while True:
            buf = f.read(CHUNK)
            if not buf:
                break
            dst.write(buf)
            done += len(buf)
            if done >= nxt:
                el = max(time.time() - t0, 1e-6)
                print("    %-8s %9s / %9s   %5.1f%%   %5.0f MB/s" % (
                    label, human(done), human(size),
                    100.0 * (done_before + done) / total if total else 0.0,
                    done / el / (1 << 20)), flush=True)
                nxt = done + 1024 * 1024 * 1024
    if done != size:
        sys.exit("[FAIL] %s short read: %d of %d" % (label, done, size))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--base", required=True, help="dist/base.iso (105234432 bytes)")
    ap.add_argument("--shard1", required=True, help="...-00001-of-00002.gguf")
    ap.add_argument("--shard2", required=True, help="...-00002-of-00002.gguf (PLE shard)")
    ap.add_argument("--out", default="llm-asm-x64-sm86.iso")
    a = ap.parse_args()

    for p in (a.base, a.shard1, a.shard2):
        if not os.path.isfile(p):
            sys.exit("[FAIL] file not found: %s" % p)

    print("=== llm.asm SM86 prebuild - merge ===")
    gguf_sz = check_gguf(a.shard1, "shard 1")
    ple_sz = check_gguf(a.shard2, "shard 2")
    base_sz = os.path.getsize(a.base)
    if base_sz > SUPER_OFF:
        sys.exit("[FAIL] base.iso is %d bytes, larger than the 104 MiB superblock offset" % base_sz)
    print("  %-10s %14s  (limit %s)" % ("base.iso", human(base_sz), human(SUPER_OFF)))

    gguf_off = SUPER_OFF + SB_SIZE
    ple_off = align_up(gguf_off + gguf_sz, 4096)
    final_sz = align_up(ple_off + ple_sz, 65536)
    print("\n  layout:")
    print("    superblock @ %14d (0x%08X)" % (SUPER_OFF, SUPER_OFF))
    print("    shard 1    @ %14d  size %14d" % (gguf_off, gguf_sz))
    print("    shard 2    @ %14d  size %14d  (pad %d)" % (ple_off, ple_sz, ple_off - gguf_off - gguf_sz))
    print("    final ISO    %14d bytes  (%s)" % (final_sz, human(final_sz)))

    outdir = os.path.dirname(os.path.abspath(a.out)) or "."
    free = shutil.disk_usage(outdir).free
    if free < final_sz + (512 << 20):
        sys.exit("[FAIL] not enough free space in %s: need %s, have %s" % (outdir, human(final_sz), human(free)))

    tmp = a.out + ".part"
    t0 = time.time()
    with open(tmp, "wb") as dst:
        stream(dst, a.base, "base.iso", 0, gguf_sz + ple_sz, t0)
        pad = SUPER_OFF - base_sz
        if pad > 0:
            dst.write(b"\x00" * pad)
        sb = struct.pack("<8sQQQQ", MAGIC, gguf_sz, gguf_off, ple_sz, ple_off)
        dst.write(sb + b"\x00" * (SB_SIZE - len(sb)))
        assert dst.tell() == gguf_off
        stream(dst, a.shard1, "shard 1", 0, gguf_sz + ple_sz, t0)
        pad = ple_off - dst.tell()
        if pad > 0:
            dst.write(b"\x00" * pad)
        stream(dst, a.shard2, "shard 2", gguf_sz, gguf_sz + ple_sz, t0)
        pad = final_sz - dst.tell()
        if pad > 0:
            dst.write(b"\x00" * pad)
        dst.flush()
        os.fsync(dst.fileno())

    got = os.path.getsize(tmp)
    if got != final_sz:
        sys.exit("[FAIL] output size %d, expected %d" % (got, final_sz))
    os.replace(tmp, a.out)

    with open(a.out, "rb") as f:
        f.seek(SUPER_OFF)
        magic, gs, go, ps, po = struct.unpack("<8sQQQQ", f.read(40))
        print("\n  verify:")
        print("    magic=%r shard1=%d@%d shard2=%d@%d" % (magic, gs, go, ps, po))
        if (magic, gs, go, ps, po) != (MAGIC, gguf_sz, gguf_off, ple_sz, ple_off):
            sys.exit("[FAIL] superblock readback mismatch")
        for off in (gguf_off, ple_off):
            f.seek(off)
            if f.read(4) != b"GGUF":
                sys.exit("[FAIL] no GGUF magic at %d" % off)
            print("    offset %14d: GGUF ok" % off)
    print("\n[OK] %s  %d bytes (%s)" % (a.out, got, human(got)))


if __name__ == "__main__":
    main()