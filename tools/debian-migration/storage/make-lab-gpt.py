import struct, sys, zlib

path = sys.argv[1] if len(sys.argv) > 1 else "gpt-test.img"
SECTOR = 512
TOTAL = 48 * 1024 * 1024 // SECTOR
P1_START, P1_SECTORS = 2048, 16384
P2_START, P2_SECTORS = 18432, TOTAL - 18432 - 34
LINUX_FS = bytes.fromhex('af3dc60f838472478e793d69d8477de4')

def part(name, start, sectors):
    e = bytearray(128)
    e[0:16] = LINUX_FS
    e[16:32] = b'\x22' * 16
    struct.pack_into('<Q', e, 32, start)
    struct.pack_into('<Q', e, 40, start + sectors - 1)
    struct.pack_into('<Q', e, 48, 0)
    n = name.encode('utf-16le')[:72]
    e[56:56 + len(n)] = n
    return bytes(e)

entries = part('pmOS_boot', P1_START, P1_SECTORS) + part('pmOS_root', P2_START, P2_SECTORS)
entries = entries.ljust(128 * 128, b'\x00')

def gpt_header(current_lba, backup_lba, entries_lba):
    h = bytearray(92)
    h[0:8] = b'EFI PART'
    struct.pack_into('<I', h, 8, 0x00010000)   # revision 1.0
    struct.pack_into('<I', h, 12, 92)          # header size
    struct.pack_into('<I', h, 16, 0)           # header CRC (zero while computing)
    struct.pack_into('<I', h, 20, 0)           # reserved
    struct.pack_into('<Q', h, 24, current_lba)
    struct.pack_into('<Q', h, 32, backup_lba)
    struct.pack_into('<Q', h, 40, 34)
    struct.pack_into('<Q', h, 48, TOTAL - 34)
    h[56:72] = b'\x11' * 16
    struct.pack_into('<Q', h, 72, entries_lba)
    struct.pack_into('<I', h, 80, 128)                              # number of entries
    struct.pack_into('<I', h, 84, 128)                              # size of each entry
    struct.pack_into('<I', h, 88, zlib.crc32(entries) & 0xffffffff)  # entries array CRC32
    struct.pack_into('<I', h, 16, zlib.crc32(bytes(h)) & 0xffffffff) # header CRC32 last
    return bytes(h)

with open(path, 'wb') as f:
    f.truncate(TOTAL * SECTOR)
    mbr = bytearray(SECTOR)
    mbr[446 + 4] = 0xEE
    struct.pack_into('<I', mbr, 446 + 8, 1)
    struct.pack_into('<I', mbr, 446 + 12, TOTAL - 1)
    mbr[510] = 0x55
    mbr[511] = 0xAA
    f.seek(0); f.write(bytes(mbr))
    f.seek(1 * SECTOR); f.write(gpt_header(1, TOTAL - 1, 2))
    f.seek(2 * SECTOR); f.write(entries)
    f.seek((TOTAL - 34) * SECTOR); f.write(entries)
    f.seek((TOTAL - 1) * SECTOR); f.write(gpt_header(TOTAL - 1, 1, TOTAL - 34))
print('wrote', path)

# self-validate
data = open(path, 'rb').read()
h = data[SECTOR:2 * SECTOR]
assert h[0:8] == b'EFI PART', 'header magic'
hdr = bytearray(h[:92])
stored = struct.unpack_from('<I', hdr, 16)[0]
struct.pack_into('<I', hdr, 16, 0)
assert zlib.crc32(bytes(hdr)) & 0xffffffff == stored, 'header crc'
assert struct.unpack_from('<I', h, 84)[0] == 128, 'entry size'
assert struct.unpack_from('<I', h, 88)[0] == (zlib.crc32(data[2 * SECTOR:2 * SECTOR + 128 * 128]) & 0xffffffff), 'entries crc'
for i in range(2):
    e = data[2 * SECTOR + i * 128:2 * SECTOR + (i + 1) * 128]
    assert e[0:16] == LINUX_FS, 'entry type'
    print('entry', i, 'start', struct.unpack_from('<Q', e, 32)[0], 'last', struct.unpack_from('<Q', e, 40)[0])
print('GPT SELF-VALIDATION OK')
