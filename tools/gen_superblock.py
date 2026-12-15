#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Generate the ASMLGGUF superblock + the pinned constants for merge.bat.

Use this when you want a pure-CMD merge for a quant other than UD-IQ4_XS:
it prints the constant block to paste into a copy of merge.bat and writes
the matching superblock file.

    python3 gen_superblock.py --gguf-sz 20516282464 --ple-sz 11520258240 \
                              --base-sz 105234432 --out superblock-iq4xs.bin
"""
import argparse
import struct

SUPER_OFF = 104 * 1024 * 1024
SB_SIZE = 4096
MAGIC = b"ASMLGGUF"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gguf-sz", type=int, required=True, help="shard 1 size in bytes")
    ap.add_argument("--ple-sz", type=int, required=True, help="shard 2 (PLE) size in bytes")
    ap.add_argument("--base-sz", type=int, default=105234432, help="base.iso size in bytes")
    ap.add_argument("--out", help="write the 4096-byte superblock here")
    a = ap.parse_args()

    gguf_off = SUPER_OFF + SB_SIZE
    ple_off = ((gguf_off + a.gguf_sz + 4095) // 4096) * 4096
    end = ple_off + a.ple_sz
    final = ((end + 65535) // 65536) * 65536

    print("layout for shard1=%d shard2=%d" % (a.gguf_sz, a.ple_sz))
    print("  SUPER_OFF    %d" % SUPER_OFF)
    print("  GGUF_OFF     %d" % gguf_off)
    print("  PLE_OFF      %d" % ple_off)
    print("  FINAL        %d  (%.2f GiB)" % (final, final / 2 ** 30))
    print()
    print("paste into merge.bat:")
    print('set "BASE_PAD=%d"' % (SUPER_OFF - a.base_sz))
    print('set "GGUF_SZ=%d"' % a.gguf_sz)
    print('set "PLE_PAD=%d"' % (ple_off - gguf_off - a.gguf_sz))
    print('set "PLE_SZ=%d"' % a.ple_sz)
    print('set "TAIL_PAD=%d"' % (final - end))
    print('set "FINAL_SZ=%d"' % final)

    if a.out:
        sb = struct.pack("<8sQQQQ", MAGIC, a.gguf_sz, gguf_off, a.ple_sz, ple_off)
        with open(a.out, "wb") as f:
            f.write(sb + b"\x00" * (SB_SIZE - len(sb)))
        print("\nwrote %s (%d bytes)" % (a.out, SB_SIZE))


if __name__ == "__main__":
    main()