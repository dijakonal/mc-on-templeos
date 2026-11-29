#!/usr/bin/env python3
"""Build the HolyCraft distribution CD (TempleOS-HolyCraft-DIST.ISO).

Starts from the pristine TempleOS.ISO (the official download) and adds
the distribution files as entries in the official ::/Home directory
(Home has exactly enough free slots for the five files plus the
zero-name terminator the kernel's directory walk needs).  The dist
CD's Once.HC is patched to auto-run the installer at boot, so booting
the CD on a TempleOS machine installs the game to the first writable
drive.  File data lives in the clusters of the sacrificed access log.

NOTE: never add a *directory* entry or fill a directory's last slot -
both freeze the kernel's boot-time directory walk.
"""
import os, struct, sys

BASE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(BASE)
sys.path.insert(0, os.path.join(ROOT, 'scripts'))
from redsea import RedSea
from tosz_compress import compress

SRC_ISO = os.path.join(ROOT, 'TempleOS.ISO')
DST_ISO = os.path.join(ROOT, 'TempleOS-HolyCraft-DIST.ISO')

ATLAS = os.path.join(ROOT, 'atlas.bin')
if not os.path.exists(ATLAS):
    ATLAS = os.path.join(ROOT, 'atlas_fallback.bin')

FILES = [                                   # (name in ::/Home, source path)
    ('HC-INSTALL.HC', os.path.join(ROOT, 'dist', 'Install.HC')),
    ('HC-GAME.HC',    os.path.join(ROOT, 'src', 'MCRAFT_GPU.HC')),
    ('HC-ATLAS.BIN',  ATLAS),
    ('HC-JVM.HC',     os.path.join(ROOT, 'src', 'JVM.HC')),
    ('HC-README.TXT', os.path.join(ROOT, 'dist', 'README.TXT')),
]
HOME_NAME = 'Home'

rs = RedSea(SRC_ISO)
d = bytearray(open(SRC_ISO, 'rb').read())
attr, name, log_clus, log_size = rs.find('Demo/WebLogDemo/access_170622.log')
print(f"sacrificing {name}: clus={log_clus} size={log_size}")
blocks_avail = log_size // 512

payloads = []
need = 0
for cdname, path in FILES:
    data = open(path, 'rb').read()
    payloads.append((cdname, data, path))
    need += (len(data) + 511) // 512
assert need < blocks_avail, f"dist too big for the log: {need} >= {blocks_avail}"
print(f"dist payload: {need} blocks of {blocks_avail} available")

# ---- file data, contiguous in the sacrificed log ----
file_clus = {}
cur = log_clus
for nm, data, path in payloads:
    file_clus[nm] = cur
    off = cur * 512
    d[off:off + len(data)] = data
    pad = (-len(data)) % 512
    d[off + len(data):off + len(data) + pad] = b'\x00' * pad
    cur += (len(data) + 511) // 512

# datetime: copy from StartOS.HC.Z's root entry
root_off = rs.root_clus * 512
dt = b'\x00' * 8
for k in range(0, 1536, 64):
    b = d[root_off + k:root_off + k + 64]
    if b[2:40].split(b'\x00')[0] == b'StartOS.HC.Z':
        dt = b[56:64]
        break

def entry(attr, nm, clus, size):
    e = struct.pack('<H', attr)
    e += nm.ljust(38, b'\x00')
    e += struct.pack('<QQ', clus, size)
    return e + dt

# ---- file entries in the official ::/Home directory (Home has 8 slots,
# 2 used; our 5 files leave the zero terminator in the last slot) ----
hattr, hname, hclus, hsize = rs.find(HOME_NAME)
home_off = hclus * 512
wrote = 0
for k in range(0, hsize, 64):
    if wrote >= len(payloads):
        break
    b = d[home_off + k:home_off + k + 64]
    if b[2:40].split(b'\x00')[0]:
        continue
    nm, data, path = payloads[wrote]
    d[home_off + k:home_off + k + 64] = entry(0x0C00, nm.encode(),
                                              file_clus[nm], len(data))
    wrote += 1
assert wrote == len(payloads), "not enough free Home slots"
print(f"{wrote} dist files registered in ::/Home")

# ---- auto-run the installer from the dist CD's Once.HC ----
LAUNCHER = b'''//HolyCraft dist CD: runs the installer at boot.
#include "::/Home/HC-INSTALL.HC";
'''
comp = compress(LAUNCHER)
once_entry = None
for k in range(0, 1536, 64):
    b = d[root_off + k:root_off + k + 64]
    if b[2:40].split(b'\x00')[0] == b'Once.HC.Z':
        once_entry = root_off + k
        once_clus = struct.unpack('<Q', b[40:48])[0]
        once_size = struct.unpack('<Q', b[48:56])[0]
        break
assert once_entry is not None, "root Once.HC.Z not found"
assert len(comp) <= ((once_size + 511) // 512) * 512, "launcher too big"
d[once_clus * 512:once_clus * 512 + len(comp)] = comp
struct.pack_into('<Q', d, once_entry + 48, len(comp))
print("dist Once.HC.Z patched to auto-run the installer")

open(DST_ISO, 'wb').write(d)
print(f"wrote {DST_ISO} ({len(d)} bytes)")

# ---- read-back verification ----
rs2 = RedSea(DST_ISO)
for nm, data, path in payloads:
    back = rs2.read(HOME_NAME + '/' + nm)
    print(f"read-back {nm}: {len(back)} bytes, match: {back == data}")
once_back = rs2.read('Once.HC.Z')
print("dist Once auto-runs installer:", b'HC-INSTALL.HC' in once_back)
