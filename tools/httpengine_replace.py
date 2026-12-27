#!/usr/bin/env python3
"""httpengine_replace.py ORIGINAL OUT [--ours=LIBRARY]

For tools/port_build.py: writes OUT, the library to use in place of ORIGINAL, the BoringSSL in Android's own network library (Cronet, which
does every download over TLS). Google compiled it for its new processor. On the older ones Dessert runs on, the kernel has to emulate those
instructions one by one: 59 million in the first two minutes of a first start, with a frozen screen and a loud fan. Ours, usb/patched/
libcrypto_httpengine.so (made by tools/boringssl-android/build.sh with BORINGSSL_FLAVOR=httpengine), asks the processor what it can do.

It is used only where it fits (tools/boringssl-android/compare_exports.py). If not, or if it is not there: no OUT and status 3, as nothing
else would do. The first word printed is "replaced".
"""
import pathlib
import shutil
import sys

TOOLS = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(TOOLS / 'boringssl-android'))
import compare_exports  # noqa: E402


def replace(original, out, ours):
    if not pathlib.Path(ours).is_file():
        return 3, f'{ours} is missing: tools/boringssl-android/build.sh with BORINGSSL_FLAVOR=httpengine makes it'
    why_not, summary = compare_exports.differences(original, ours)
    if why_not:
        return 3, f'our libcrypto_httpengine.so does not fit here: {"; ".join(why_not[:5])}'
    shutil.copyfile(ours, out)
    return 0, f'replaced: our own BoringSSL for Cronet. {summary}'


if __name__ == '__main__':
    files = [a for a in sys.argv[1:] if not a.startswith('--ours=')]
    library = [a.removeprefix('--ours=') for a in sys.argv[1:] if a.startswith('--ours=')]
    if len(files) != 2:
        sys.exit(__doc__)
    status, message = replace(*files, library[-1] if library else TOOLS.parent / 'usb/patched/libcrypto_httpengine.so')
    print(message)
    sys.exit(status)
