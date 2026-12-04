#!/usr/bin/env python3
# mkbootimg, quel tanto che serve a shim/build.sh: intestazione Android v2.
#
# Riscritto perche' il contenitore in cui lavoro e' stato sostituito e il download di AOSP non
# passa dal proxy. Fa una cosa sola: impacchetta kernel, ramdisk e dtb in un'immagine di avvio
# v2. Verificato ricostruendo apollo-k206.img byte per byte.
import argparse, hashlib, struct, sys

def pad(f, n, page):
    f.write(b'\0' * ((page - (n & (page - 1))) & (page - 1)))

def part(path):
    if not path:
        return b''
    with open(path, 'rb') as h:
        return h.read()

def osver(v, p):
    a, b, c = ([int(x) for x in v.split('.')] + [0, 0])[:3]
    y, m = [int(x) for x in p.split('-')][:2]
    return ((a << 14 | b << 7 | c) << 11) | ((y - 2000) << 4 | m)

ap = argparse.ArgumentParser()
ap.add_argument('--kernel'); ap.add_argument('--ramdisk'); ap.add_argument('--second')
ap.add_argument('--dtb'); ap.add_argument('--recovery_dtbo')
ap.add_argument('--cmdline', default=''); ap.add_argument('--board', default='')
ap.add_argument('--base', type=lambda s: int(s, 0), default=0x10000000)
ap.add_argument('--kernel_offset', type=lambda s: int(s, 0), default=0x00008000)
ap.add_argument('--ramdisk_offset', type=lambda s: int(s, 0), default=0x01000000)
ap.add_argument('--second_offset', type=lambda s: int(s, 0), default=0x00f00000)
ap.add_argument('--tags_offset', type=lambda s: int(s, 0), default=0x00000100)
ap.add_argument('--dtb_offset', type=lambda s: int(s, 0), default=0x01f00000)
ap.add_argument('--pagesize', type=lambda s: int(s, 0), default=2048)
ap.add_argument('--header_version', type=int, default=0)
ap.add_argument('--os_version', default='0.0.0'); ap.add_argument('--os_patch_level', default='1970-01')
ap.add_argument('-o', '--output', required=True)
a = ap.parse_args()

k, r, s2, dtb = part(a.kernel), part(a.ramdisk), part(a.second), part(a.dtb)
rdtbo = part(a.recovery_dtbo)
base, ps, hv = a.base, a.pagesize, a.header_version

sha = hashlib.sha1()
for blob in (k, r, s2):
    sha.update(blob); sha.update(struct.pack('<I', len(blob)))
if hv > 0:
    sha.update(rdtbo); sha.update(struct.pack('<I', len(rdtbo)))
if hv > 1:
    sha.update(dtb); sha.update(struct.pack('<I', len(dtb)))
ident = sha.digest().ljust(32, b'\0')

hdr = b'ANDROID!' + struct.pack('<8I',
    len(k), base + a.kernel_offset, len(r), base + a.ramdisk_offset if r else 0,
    len(s2), base + a.second_offset if s2 else 0, base + a.tags_offset, ps)
hdr += struct.pack('<2I', hv, osver(a.os_version, a.os_patch_level))
hdr += a.board.encode().ljust(16, b'\0')[:16]
hdr += a.cmdline.encode().ljust(512, b'\0')[:512]
hdr += ident
hdr += b'\0' * 1024                                     # extra cmdline
if hv > 0:
    hdr += struct.pack('<IQ', len(rdtbo), base + 0 if rdtbo else 0)
    hdr += struct.pack('<I', 1648 if hv == 1 else 1660)  # header size
if hv > 1:
    hdr += struct.pack('<IQ', len(dtb), base + a.dtb_offset if dtb else 0)

with open(a.output, 'wb') as f:
    f.write(hdr); pad(f, len(hdr), ps)
    for blob in (k, r, s2):
        if blob:
            f.write(blob); pad(f, len(blob), ps)
    if hv > 1 and dtb:
        f.write(dtb); pad(f, len(dtb), ps)
