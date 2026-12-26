#!/usr/bin/env python3
"""fetch_google_parts.py RECOVERY.zip OUTDIR [NAME ...]

Copy Android's logical partitions out of Google's recovery.zip to OUTDIR/NAME.img, without unpacking the 19 GB disk image inside: the
zip entry is read as a stream and only the wanted ranges are written, in the order they lie on the disk. It stops after the last one.
Without names: the six partitions Project Dessert x86 is built from.
"""
import os
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import android_image  # noqa: E402

WANTED = [p + '_a' for p in ('system', 'vendor', 'product', 'system_ext', 'system_dlkm', 'vendor_dlkm')]


class Progress:
    def __init__(self, total):
        self.total, self.done, self.shown = total, 0, -1

    def __call__(self, n):
        self.done += n
        percent = 100 * self.done // self.total
        if percent != self.shown:
            self.shown = percent
            print('\r%3d%%' % percent, end='', flush=True)


def main(zip_path, outdir, names):
    with zipfile.ZipFile(zip_path) as archive:
        entry = max(archive.infolist(), key=lambda e: e.file_size)
        print('%s: %.1f GB when unpacked' % (entry.filename, entry.file_size / 1e9), flush=True)
        with archive.open(entry) as disk:                           # seeking forward skips; nothing here seeks back
            have = android_image.open_super(disk).partitions
            unknown = [n for n in names if n not in have]
            if unknown:
                raise android_image.ImageError('not in this image: %s (it has %s)' % (', '.join(unknown), ', '.join(sorted(have))))
            os.makedirs(outdir, exist_ok=True)
            files, pieces = {}, []
            for name in names:
                files[name] = open(os.path.join(outdir, name + '.img'), 'wb')
                at = 0
                for extent in have[name]:
                    if extent.offset is not None:
                        pieces.append((extent.offset, extent.size, at, files[name]))
                    at += extent.size
                files[name].truncate(at)                            # parts without data on the disk stay zero
            pieces.sort(key=lambda p: p[0])
            end = 0
            for offset, size, _, _ in pieces:
                if offset < end:
                    raise android_image.ImageError('two partitions share the same place on the disk')
                end = offset + size
            progress = Progress(sum(p[1] for p in pieces) or 1)
            for offset, size, at, out in pieces:
                out.seek(at)
                android_image.copy_range(disk, offset, size, out, progress)
    print()
    for name, out in files.items():
        out.close()
        print('%s: %.1f MB' % (out.name, os.path.getsize(out.name) / 1e6))


if __name__ == '__main__':
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    try:
        main(sys.argv[1], sys.argv[2], sys.argv[3:] or WANTED)
    except android_image.ImageError as e:
        sys.exit('fetch_google_parts.py: %s' % e)
