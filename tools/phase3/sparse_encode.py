#!/usr/bin/env python3
"""Minimal Android sparse-image encoder (stdlib only).

Used to test whether the OnePlus ABL accepts the sparse flash protocol, and as
a fallback to pre-sparsify an image when `fastboot flash` cannot resparse a large
raw image itself.

Usage:
  python tools/phase3/sparse_encode.py IN.img OUT.sparse.img [--block 4096]

Format reference: system/core/libsparse/sparse_format.h
  sparse_header (28 bytes, little endian):
    u32 magic 0xed26ff3a, u16 major 1, u16 minor 0, u16 file_hdr_sz 28,
    u16 chunk_hdr_sz 12, u32 blk_sz, u32 total_blks, u32 total_chunks,
    u32 image_checksum (0)
  chunk_header (12 bytes): u16 type, u16 reserved, u32 chunk_sz,
    u32 total_sz (chunk header + payload)
    CHUNK_TYPE_RAW 0xCAC1, CHUNK_TYPE_FILL 0xCAC2, CHUNK_TYPE_DONT_CARE 0xCAC3
"""
import argparse
import struct
import sys

SPARSE_MAGIC = 0xED26FF3A
CHUNK_RAW = 0xCAC1
CHUNK_FILL = 0xCAC2
CHUNK_DONT_CARE = 0xCAC3


def encode(data, block_size=4096):
    total_blocks = (len(data) + block_size - 1) // block_size
    padded = data + b"\x00" * (total_blocks * block_size - len(data))

    chunks = []  # list of (type, chunk_sz, payload_bytes)
    raw = bytearray()
    raw_blocks = 0
    fill_blocks = 0

    def flush_raw():
        nonlocal raw, raw_blocks
        if raw_blocks:
            chunks.append((CHUNK_RAW, raw_blocks, bytes(raw)))
            raw = bytearray()
            raw_blocks = 0

    def flush_fill():
        nonlocal fill_blocks
        if fill_blocks:
            chunks.append((CHUNK_FILL, fill_blocks, b"\x00" * 4))
            fill_blocks = 0

    for i in range(total_blocks):
        block = padded[i * block_size:(i + 1) * block_size]
        if block == b"\x00" * block_size:
            flush_raw()
            fill_blocks += 1
        else:
            flush_fill()
            raw.extend(block)
            raw_blocks += 1
    flush_raw()
    flush_fill()

    out = bytearray()
    out += struct.pack("<IHHHHIIII", SPARSE_MAGIC, 1, 0, 28, 12, block_size,
                       total_blocks, len(chunks), 0)
    for ctype, csz, payload in chunks:
        out += struct.pack("<HHII", ctype, 0, csz, 12 + len(payload))
        out += payload
    return bytes(out), total_blocks, len(chunks)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("infile")
    ap.add_argument("outfile")
    ap.add_argument("--block", type=int, default=4096)
    args = ap.parse_args()
    data = open(args.infile, "rb").read()
    blob, total_blocks, total_chunks = encode(data, args.block)
    with open(args.outfile, "wb") as f:
        f.write(blob)
    print(f"input={len(data)} B blocks={total_blocks} chunks={total_chunks} "
          f"sparse={len(blob)} B ratio={len(blob)/max(1,len(data)):.3f} "
          f"magic=0x{SPARSE_MAGIC:08x}")


if __name__ == "__main__":
    sys.exit(main())
