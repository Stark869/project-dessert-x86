#!/usr/bin/env python3
"""test.py [BUILD_FOLDER] -- a libcrypto.so from build.sh among Google's own programs, on a virtual Haswell processor.

Google's boringssl_self_test64 has to be content (Android restarts the computer otherwise), BoringSSL's own tests have to pass, and the
library must not need the kernel's emulation of missing instructions, which Google's copy does.

  --httpengine       BUILD_FOLDER is a BORINGSSL_FLAVOR=httpengine build: its tests only, it has no self test
  --tests PATTERN    only these of BoringSSL's tests, e.g. 'SHATest.*' (all of them take a quarter of an hour)
  --google           Google's own copy, to compare
  --fast             on this computer's processor (KVM): minutes less, but says nothing about emulation
"""
import argparse
import pathlib
import re
import sys
import tarfile
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import android_guest  # noqa: E402
import guest  # noqa: E402

SCRIPT = r'''
if [ GOOGLE = False ]; then for place in system vendor; do instead /$place/lib64/libcrypto.so libcrypto.so; done; fi
mkdir -p $A/data/local/tmp $A/dev/boringssl/selftest
echo "processor: $(sed -n 's/^model name.*: //p' /proc/cpuinfo | head -1)"
for try in 1 2 3 4 5; do android /system/bin/boringssl_self_test64; echo "self test: $?"; done
BORINGSSL_TEST_DATA_ROOT=/mnt/data android /mnt/crypto_test --gtest_filter='TESTS' > /tests.txt 2>&1; echo "tests: $?"
grep -E '^\[ +(FAILED|PASSED) ' /tests.txt || tail -30 /tests.txt
# what the kernel had to emulate, counted by library
dmesg | grep isa_emu
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('build', nargs='?', type=pathlib.Path, default=guest.ROOT / 'build/boringssl')
    parser.add_argument('--tests', default='*')
    parser.add_argument('--kernel', type=pathlib.Path, default=guest.KERNEL)
    for flag in '--httpengine', '--google', '--fast':
        parser.add_argument(flag, action='store_true')
    args = parser.parse_args()
    check = guest.Checks()
    # Chromium's kind of the library lacks names that the tests need, so its build makes one with all of them
    library = args.build / ('libcrypto-test.so' if args.httpengine else 'libcrypto.so')
    with tempfile.TemporaryDirectory(prefix='boringssl-', dir=args.build) as work:
        data = pathlib.Path(work) / 'folder'
        with tarfile.open(args.build / 'testdata.tar') as tar:
            tar.extractall(data / 'files/data', filter='data')
        text = android_guest.run(work, {'libcrypto.so': library.read_bytes(), 'crypto_test': (args.build / 'crypto_test').read_bytes()},
                                 SCRIPT.replace('GOOGLE', str(args.google)).replace('TESTS', args.tests), folder=data,
                                 kernel=args.kernel, cpu='Haswell-noTSX', kvm=args.fast, seconds=1800)
    print(text[text.find('processor: '):][-3000:])
    check('GUEST end' in text, 'the guest came to its end')
    if not args.httpengine:
        check(re.findall(r'^self test: (\d+)', text, re.M) == ['0'] * 5, "Google's self test is content, five times")
    passed = re.search(r'^\[ +PASSED +\] (\d+) test', text, re.M)
    check('tests: 0' in text and passed and int(passed[1]) > 0, f'BoringSSL\'s own tests: {passed[1] if passed else 0} passed')
    if not args.fast:
        check(args.google or not re.search(r'isa_emu_prof.*libcrypto', text), 'the library needs no emulation')
    check.finish('BORINGSSL_TEST')


if __name__ == '__main__':
    main()
