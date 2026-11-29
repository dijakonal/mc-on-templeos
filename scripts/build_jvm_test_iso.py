#!/usr/bin/env python3
"""Build a bootable ISO that runs the HolyJVM test suite at boot.

Writes ::/JVM-TEST.HC (the interpreter) and ::/HC-CLASSES.BIN (the
compiled class payload); the patched Once.HC includes the test file, the
suite runs and its captured output is written to C:/JVM_OUT.TXT (first
writable drive).
"""
import os, struct, sys

BASE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(BASE)
sys.path.insert(0, os.path.join(ROOT, 'scripts'))
from redsea import RedSea
from tosz_compress import compress

SRC_ISO = os.path.join(ROOT, 'TempleOS.ISO')
DST_ISO = os.path.join(ROOT, 'TempleOS-JVM-TEST.ISO')
TEST_HC = os.path.join(ROOT, 'src', 'JVM.HC')
CLASSES = '/tmp/jvmlib/HC-CLASSES.BIN'

rs = RedSea(SRC_ISO)
d = bytearray(open(SRC_ISO, 'rb').read())
attr, name, log_clus, log_size = rs.find('Demo/WebLogDemo/access_170622.log')
print(f"sacrificing {name}: clus={log_clus} size={log_size}")

data = open(TEST_HC, 'rb').read()
blocks = (len(data) + 511) // 512
cdata = open(CLASSES, 'rb').read()
cblocks = (len(cdata) + 511) // 512
assert blocks + cblocks + 2 < log_size // 512, "dist too big for the log"
off = log_clus * 512
d[off:off + len(data)] = data
pad = (-len(data)) % 512
d[off + len(data):off + len(data) + pad] = b'\x00' * pad
coff = (log_clus + blocks) * 512
d[coff:coff + len(cdata)] = cdata
cpad = (-len(cdata)) % 512
d[coff + len(cdata):coff + len(cdata) + cpad] = b'\x00' * cpad

hattr, hname, hclus, hsize = rs.find('Home')
home_off = hclus * 512

root_off = rs.root_clus * 512
dt = b'\x00' * 8
for k in range(0, 1536, 64):
    b = d[root_off + k:root_off + k + 64]
    if b[2:40].split(b'\x00')[0] == b'StartOS.HC.Z':
        dt = b[56:64]
        break

e = struct.pack('<H', 0x0C00)
e += b'JVM-TEST.HC'.ljust(38, b'\x00')
e += struct.pack('<QQ', log_clus, len(data))
e += dt
classes_entry = struct.pack('<H', 0x0C00)
classes_entry += b'HC-CLASSES.BIN'.ljust(38, b'\x00')
classes_entry += struct.pack('<QQ', log_clus + blocks, len(cdata))
classes_entry += dt
# HC-CLASSES.BIN rides in ::/Home (the root keeps its terminator)
classes_slot = None
for k in range(0, hsize, 64):
    b = d[home_off + k:home_off + k + 64]
    if not b[2:40].split(b'\x00')[0]:
        classes_slot = home_off + k
        break
assert classes_slot is not None, "no free Home slot"
d[classes_slot:classes_slot + 64] = classes_entry
slot = None
for k in range(0, 1536, 64):
    b = d[root_off + k:root_off + k + 64]
    if not b[2:40].split(b'\x00')[0]:
        slot = root_off + k
        break
assert slot is not None, "no free root slot"
d[slot:slot + 64] = e
free = sum(1 for k in range(0, 1536, 64)
           if not d[root_off + k:root_off + k + 64][2:40].split(b'\x00')[0])
assert free >= 1, "root dir full: the kernel walk needs a terminator"
print(f"JVM-TEST.HC in the root, HC-CLASSES.BIN in ::/Home")
free = sum(1 for k in range(0, 1536, 64)
           if not d[root_off + k:root_off + k + 64][2:40].split(b'\x00')[0])
assert free >= 1, "root dir full: the kernel walk needs a terminator"
print(f"JVM-TEST.HC + HC-CLASSES.BIN registered, {free} free root slot(s)")

LAUNCHER = b'''//HolyJVM test CD: runs the interpreter test suite at boot.
#include "::/JVM-TEST.HC";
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
print("Once.HC.Z patched to auto-run the test suite")

open(DST_ISO, 'wb').write(d)
print(f"wrote {DST_ISO} ({len(d)} bytes)")

rs2 = RedSea(DST_ISO)
back = rs2.read('JVM-TEST.HC')
print(f"read-back JVM-TEST.HC: {len(back)} bytes, match: {back == data}")
cback = rs2.read('Home/HC-CLASSES.BIN')
print(f"read-back Home/HC-CLASSES.BIN: {len(cback)} bytes, match: {cback == cdata}")
