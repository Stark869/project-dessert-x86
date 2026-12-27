#!/usr/bin/env python3
"""run.py [--google] [--amd] -- do ARM libraries work in Google's ARM translator (Berberis) with our usb/berberis_vdso.so?

In a virtual computer with Google's system image, java.cpp plays Android's Java machine: it lets the translator load the ARM library
app.c and has it call every JNI function. Not tested: a whole app, graphics, sound.
  --google   with Google's own library instead of ours: on build 17068098 this must end in the crash that ours is for
  --amd      on an emulated AMD processor (slower) instead of this computer's own
Needs docker, /dev/kvm (not for --amd), Google's images (android_guest.py) and the Android NDK (~/Android/Sdk/ndk or $ANDROID_NDK_HOME).
"""
import argparse
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1]))
import android_guest  # noqa: E402
import guest  # noqa: E402

VDSO = '/system/lib64/berberis/arm64/libnative_bridge_vdso.so'
# what Google's berberis_arm_or_arm64.rc does at a real start
MOUNT = 'mount -o bind $A/system/lib64/berberis/arm64 $A/system/lib64/arm64\n'
CRASH = 'jni_trampolines.cc:319: CHECK failed'


def compile_programs(work):
    ndk = os.environ.get('ANDROID_NDK_HOME') or max(pathlib.Path.home().glob('Android/Sdk/ndk/*'), default='')
    clang = pathlib.Path(ndk) / 'toolchains/llvm/prebuilt/linux-x86_64/bin/clang++'
    if not clang.exists():
        sys.exit('no Android NDK (set ANDROID_NDK_HOME)')
    subprocess.run([clang.with_name('clang'), '--target=aarch64-linux-android35', '-O1', '-Wall', '-shared', '-fPIC', HERE / 'app.c',
                    '-o', work / 'app.so'], check=True)
    subprocess.run([clang, '--target=x86_64-linux-android35', '-std=c++20', '-O1', '-Wall', '-static-libstdc++',
                    '-I', HERE.parents[1] / 'libnb/upstream/include', HERE / 'java.cpp', '-o', work / 'java'], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--google', action='store_true')
    parser.add_argument('--amd', action='store_true')
    args = parser.parse_args()
    check = guest.Checks()
    (guest.ROOT / 'build').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='berberis-', dir=guest.ROOT / 'build') as work:
        work = pathlib.Path(work)
        compile_programs(work)
        subprocess.run(['sh', HERE.parent / 'build.sh'], env=os.environ | {'OUT': str(work / 'built.so')}, check=True, stdout=subprocess.DEVNULL)
        check((work / 'built.so').read_bytes() == (guest.ROOT / 'usb/berberis_vdso.so').read_bytes(), 'usb/berberis_vdso.so is what vdso.S builds')
        files = {name: (work / name).read_bytes() for name in ('app.so', 'java')}
        files['vdso.so'] = (guest.ROOT / 'usb/berberis_vdso.so').read_bytes()
        text = android_guest.run(work, files, ('' if args.google else f'instead {VDSO} vdso.so\n')
                                 + MOUNT + 'android /mnt/java /mnt/app.so 2>&1; echo "result: $?"', kvm=not args.amd, cpu='EPYC', seconds=600)
    start = max(text.find('PASS the translator starts'), 0)
    print(text[start:] if start else text[-3000:])
    if args.google:
        check(CRASH in text, "Google's own library: the known crash")
    else:
        check('\njava: done\nresult: 0\n' in text, 'ARM libraries work')
    check.finish('BERBERIS_VDSO_TEST')


if __name__ == '__main__':
    main()
