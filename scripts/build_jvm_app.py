#!/usr/bin/env python3
"""Compile the Java library + tests and embed the class payload into JVM.HC.

Also runs the same program on the host JDK and writes the expected output
to /tmp/jvm_expected.txt for the guest-vs-host comparison.

Usage: python3 scripts/build_jvm_app.py
"""
import glob, os, struct, subprocess, sys

BASE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(BASE)
LIB = os.path.join(ROOT, 'src', 'java', 'lib')
TESTS = os.path.join(ROOT, 'src', 'java', 'tests')
OUT = '/tmp/jvmlib'
EXPECTED = '/tmp/jvm_expected.txt'


def main():
    os.makedirs(OUT, exist_ok=True)
    for f in glob.glob(OUT + '/*.class'):
        os.unlink(f)

    srcs = sorted(glob.glob(LIB + '/**/*.java', recursive=True))
    srcs += sorted(glob.glob(TESTS + '/*.java'))
    # --patch-module lets our clean-room java.* sources compile against the
    # platform; the resulting classes carry our bytecode, not the JDK's.
    # --system none + --patch-module: compile against OUR java.base stubs
    # (the interpreter provides the runtime behavior as natives)
    subprocess.run(
        ['javac', '--system', 'none',
         '--patch-module', 'java.base=' + LIB,
         '-d', OUT] + srcs,
        check=True)

    classes = []
    for f in sorted(glob.glob(OUT + '/**/*.class', recursive=True)):
        rel = os.path.relpath(f, OUT)[:-len('.class')].replace(os.sep, '/')
        classes.append((rel, open(f, 'rb').read()))
        print('class:', rel, len(classes[-1][1]), 'bytes')

    # payload container: count, then len+bytes per class (big-endian)
    payload = struct.pack('>I', len(classes))
    for name, data in classes:
        payload += struct.pack('>I', len(data))
        payload += data

    bin_path = os.path.join(OUT, 'HC-CLASSES.BIN')
    open(bin_path, 'wb').write(payload)
    print('wrote %s (%d classes, %d bytes payload)'
          % (bin_path, len(classes), len(payload)))

    # the expected output, produced by the host JDK
    res = subprocess.run(['java', '-cp', OUT, 'JvmTests'],
                         capture_output=True, text=True)
    open(EXPECTED, 'w').write(res.stdout)
    print('host expected output: %d lines' % len(res.stdout.rstrip().split('\n')))


if __name__ == '__main__':
    main()
