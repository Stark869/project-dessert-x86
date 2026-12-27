#!/usr/bin/env python3
"""run.py DRIVER.so [--load-only] [--fast] -- does one of our Vulkan drivers for Android work among Google's libraries?

In a virtual computer with Google's system images the driver takes the place of Google's vulkan.intel.so, as hook.sh does it. Then
vulkan_test.cpp opens it like Android's loader, fills a buffer and computes with a shader.
  --load-only   for a driver whose graphics chip is not there (RADV, hasvk): only open it and count its devices
  --fast        on this computer's processor (KVM) instead of an emulated Skylake
Needs docker, Google's images (android_guest.py), and the headers and the NDK that tools/swiftshader-android/build.sh or
tools/radv-android/build.sh put into the docker volume dessert-swsr.
"""
import argparse
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import android_guest  # noqa: E402
import guest  # noqa: E402

BUILD = r'''
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq; apt-get install -y -qq --no-install-recommends glslang-tools > /dev/null
glslangValidator -V /here/shader.comp -o /out/shader.spv > /dev/null
set -- /w/android-ndk-r*/toolchains/llvm/prebuilt/linux-x86_64/bin
a=/w/android-headers
$1/x86_64-linux-android34-clang++ -std=c++20 -O1 -Wall -Wextra -Wno-missing-field-initializers -static-libstdc++ \
  -isystem $a/libhardware/include -isystem $a/libhardware/include_all -isystem $a/core/libcutils/include -isystem $a/core/libsystem/include \
  -isystem $a/native/vulkan/include /here/vulkan_test.cpp -o /out/vulkan_test
chown OWNER /out/shader.spv /out/vulkan_test
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('driver', type=pathlib.Path)
    parser.add_argument('--load-only', action='store_true')
    parser.add_argument('--fast', action='store_true')
    parser.add_argument('--kernel', type=pathlib.Path, default=guest.KERNEL)
    args = parser.parse_args()
    check = guest.Checks()
    (guest.ROOT / 'build').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='vulkan-', dir=guest.ROOT / 'build') as work:
        work = pathlib.Path(work)
        owner = f'{work.stat().st_uid}:{work.stat().st_gid}'
        subprocess.run(['docker', 'run', '--rm', '--platform', 'linux/amd64', '-v', 'dessert-swsr:/w:ro', '-v', f'{HERE}:/here:ro',
                        '-v', f'{work}:/out', 'debian:trixie-slim', 'sh', '-ec', BUILD.replace('OWNER', owner)], check=True)
        driver = '/vendor/lib64/hw/vulkan.intel.so'
        files = {'driver.so': args.driver.read_bytes(), 'vulkan_test': (work / 'vulkan_test').read_bytes(),
                 'shader.spv': (work / 'shader.spv').read_bytes()}
        text = android_guest.run(work, files, f'instead {driver} driver.so\n'
                                 f'android /mnt/vulkan_test {driver} {"" if args.load_only else "/mnt/shader.spv"}; echo "result: $?"',
                                 kernel=args.kernel, kvm=args.fast, seconds=900)
    print(text[text.find('driver: '):] if 'driver: ' in text else text[-3000:])
    end = 'LOADED' if args.load_only else 'WORKS'
    check(f'\n{end}\nresult: 0\n' in text, 'the driver loads' if args.load_only else 'the driver works')
    check.finish('VULKAN_TEST')


if __name__ == '__main__':
    main()
