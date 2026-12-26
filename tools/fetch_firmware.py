#!/usr/bin/env python3
"""fetch_firmware.py [WORK_FOLDER] [--list] -- fill usb/firmware with the firmware for the chips our kernel has drivers for.

Three sources: linux-firmware (what usb/modules asks for, and tools/firmware.txt), Intel's sound firmware (sof-bin), and Intel's camera
firmware (ipu6-camera-bins). Only the wanted files are downloaded, a few hundred MB; a WORK_FOLDER keeps them for the next time.
Files already in usb/firmware that are not from there stay. usb/firmware/FIRMWARE_SOURCE.txt records the versions.
--list only prints what would be taken from linux-firmware, and which names it does not have.

The stick is FAT, without symbolic links: every link becomes a copy.
"""
import argparse
import hashlib
import pathlib
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / 'usb/firmware'
LINUX_FIRMWARE = 'https://gitlab.com/kernel-firmware/linux-firmware.git'
SOF = '2026.09.2'
SOF_URL = f'https://github.com/thesofproject/sof-bin/releases/download/v{SOF}/sof-bin-{SOF}.tar.gz'
# also in build.sh and tools/check_camera_payload.sh
IPU6_COMMIT = '30e87664829782811a765b0ca9eea3a878a7ff29'
IPU6 = {
    'ipu6_fw.bin': ('lib/firmware/intel/ipu/ipu6_fw.bin', '70cbe88d075dc03938a94a897912409c5fdd56dc987b3db2a9a2a867bb2f5f99'),
    # Alder/Raptor Lake, Alder Lake-N, Meteor Lake
    'ipu6ep_fw.bin': ('lib/firmware/intel/ipu/ipu6ep_fw.bin', '60105304e5b66a5a85aac7541b31dc71740240c6dc1a144036b4b72ef2fb1ba1'),
    'ipu6epadln_fw.bin': ('lib/firmware/intel/ipu/ipu6epadln_fw.bin', '260b2c7e6aca5c316b4a4412b49b5eac8c08c425be67cc5b2b57af66d82c1b0b'),
    'ipu6epmtl_fw.bin': ('lib/firmware/intel/ipu/ipu6epmtl_fw.bin', '5d563b75e53167f2a20f5bffbb6db1912c5a4c8e19bdc233ffd5e0e59cf51095'),
    'LICENSE': ('LICENSE', '6e25b8344c5e2b1d31b813387caee7d117188f75959b7b86d593f437a96755e6'),
}


# ---- what we want from linux-firmware ----

def asked_by_modules(folder):
    """the names in the modules' MODULE_FIRMWARE entries"""
    names = set()
    for module in pathlib.Path(folder).rglob('*.ko'):
        names.update(m.decode() for m in re.findall(rb'(?<=\0)firmware=([^\0]+)', b'\0' + module.read_bytes()))
    return names


def pattern(text, slash='[^/]*'):
    """* -> anything"""
    return re.compile(slash.join(map(re.escape, text.split('*'))))


UCODE = re.compile(r'(?:intel/iwlwifi/)?(iwlwifi-.+-)(c?)(\d+)\.ucode')


def choose(files, links, names, starts):
    """files: all paths of linux-firmware; links: {link: path}; names: asked for by the modules; starts: lines of firmware.txt
    -> (the paths to take, the names nothing was found for)"""
    take, missing = set(), []
    ucode = {}                          # (chip, "c" or "") -> [(version, path)], the oldest first
    for path in files:
        if m := UCODE.fullmatch(path):
            ucode.setdefault((m[1], m[2]), []).append((int(m[3]), path))
    for versions in ucode.values():
        versions.sort()

    for start in starts:
        take.update(filter(pattern(start).fullmatch, files) if '*' in start else (f for f in files if f.startswith(start)))
    for (_, core), versions in ucode.items():
        if not core:
            take.update(path for _, path in versions[-2:])

    def in_files(name):
        return next((p for p in (name, name + '.zst', name + '.xz', 'intel/iwlwifi/' + name) if p in files), None)

    for name in sorted(names):
        if '*' in name:
            found = set(filter(pattern(name, '.*').fullmatch, files))
        elif path := in_files(name) or in_files(links.get(name, '')):
            found = {path}
        elif m := UCODE.fullmatch(name):
            # the driver starts at this version and goes down until there is a file
            found = {path for version, path in ucode.get((m[1], m[2]), []) if version <= int(m[3])}
            found = set(sorted(found, key=lambda p: int(UCODE.fullmatch(p)[3]))[-2:])
        else:
            found = None
        if found:
            take |= found
        else:
            missing.append(name)
    return {path for path in take if ' ' not in path}, missing


def read_links(whence):
    """linux-firmware lists its links in the file WHENCE only: {link: path}, in its order"""
    links = {}
    for link, target in re.findall(r'^Link: (\S+) -> (\S+)$', whence, re.M):
        parts = []
        for part in (*pathlib.PurePosixPath(link).parent.parts, *target.split('/')):
            if part == '..' and parts:
                parts.pop()
            elif part != '.':
                parts.append(part)
        links[link] = '/'.join(parts)
    return links


# ---- downloads ----

def git(folder, *args, **more):
    return subprocess.run(['git', '-C', str(folder), *args], check=True, stdout=subprocess.PIPE, text=True, **more).stdout


def download(url, path, sha256=None):
    if not path.exists():
        part = path.with_name(path.name + '.part')
        with urllib.request.urlopen(url) as answer, open(part, 'wb') as f:
            shutil.copyfileobj(answer, f)
        part.rename(path)
    if sha256 and hashlib.sha256(path.read_bytes()).hexdigest() != sha256:
        path.unlink()
        sys.exit(f'{url}: not the file we know (SHA-256)')


def copy(source, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)


# ---- the parts ----

def linux_firmware(work, only_list):
    repo = work / 'fw'
    if not (repo / '.git').is_dir():
        subprocess.run(['git', 'clone', '-q', '--depth', '1', '--filter=blob:none', '--no-checkout', LINUX_FIRMWARE, str(repo)], check=True)
    files = set(git(repo, 'ls-tree', '-r', '--name-only', '-z', 'HEAD').split('\0')) - {''}
    links = read_links(git(repo, 'show', 'HEAD:WHENCE'))
    modules = ROOT / 'usb/modules'
    names = asked_by_modules(modules)
    if not names:
        sys.exit(f'no modules in {modules}: build the kernel first')
    starts = [line for line in (ROOT / 'tools/firmware.txt').read_text().splitlines() if line and line[0] != '#']
    take, missing = choose(files, links, names, starts)
    if only_list:
        print('\n'.join(sorted(take)))
    print(f'linux-firmware: {len(take)} files; it does not have {len(missing)} of the {len(names)} names in our modules', file=sys.stderr)
    if only_list:
        print('\n'.join('  ' + name for name in missing), file=sys.stderr)
        return None
    # by way of a sparse checkout git downloads them all at once; asked for paths, it would get them one by one
    git(repo, 'sparse-checkout', 'set', '--no-cone', '--stdin', input=''.join('/' + re.sub(r'([\\*?\[])', r'\\\1', p) + '\n' for p in sorted(take)))
    git(repo, 'checkout', '-q', '-f', 'HEAD')

    def place(path):
        # our Wi-Fi driver looks for its files at the top
        return OUT / path.removeprefix('intel/iwlwifi/')

    for path in sorted(take):
        source = (repo / path).resolve()
        if source.is_file():                    # else a link in the repository to something we do not take
            copy(source, place(path))
        if path.startswith('ti/') and re.match('TAS2XXX|TIAS2781RCA|INT8866RCA', source.name) and not (OUT / source.name).exists():
            copy(source, OUT / source.name)
    for link, target in links.items():
        if place(target).is_file() and not place(link).exists():
            copy(place(target), place(link))
    return 'linux-firmware commit: ' + git(repo, 'rev-parse', 'HEAD').strip()


def camera_firmware(work):
    folder = OUT / 'intel/ipu'
    for name, (path, sha256) in IPU6.items():
        cached = work / f'ipu6-{IPU6_COMMIT[:12]}-{name}'
        download(f'https://raw.githubusercontent.com/intel/ipu6-camera-bins/{IPU6_COMMIT}/{path}', cached, sha256)
        if (folder / name).exists() and (folder / name).read_bytes() != cached.read_bytes():
            sys.exit(f'{folder / name} is another version than Intel\'s that we know: move it away first')
        copy(cached, folder / name)
    return f'ipu6-camera-bins: commit {IPU6_COMMIT}, ' + ', '.join(f'{name} sha256 {sha256}' for name, (_, sha256) in IPU6.items() if name != 'LICENSE')


def sound_firmware(work):
    archive = work / f'sof-bin-{SOF}.tar.gz'
    download(SOF_URL, archive)
    unpacked = work / f'sof-bin-{SOF}'
    if not unpacked.is_dir():
        with tarfile.open(archive) as tar, tempfile.TemporaryDirectory(dir=work) as tmp:
            tar.extractall(tmp, filter='data')
            (pathlib.Path(tmp) / unpacked.name).rename(unpacked)
    intel = OUT / 'intel'
    for name in ('sof', 'sof-ipc4', 'sof-ipc4-lib', 'sof-ipc4-tplg', 'sof-tplg', 'sof-ace-tplg'):
        shutil.rmtree(intel / name, ignore_errors=True)
        if name != 'sof-ace-tplg':
            shutil.copytree(unpacked / name, intel / name, ignore=shutil.ignore_patterns('*.ldc'), copy_function=shutil.copyfile)
    # Meteor Lake and newer look for the general ones here
    for path in (intel / 'sof-ipc4-tplg').glob('sof-hda-generic*.tplg'):
        copy(path, intel / 'sof-ace-tplg' / path.name)
    copy(unpacked / 'LICENCE.Intel', intel / 'LICENCE.sof-bin')
    return f'sof-bin: v{SOF}'


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('work', nargs='?', type=pathlib.Path)
    parser.add_argument('--list', action='store_true')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        work = (args.work or pathlib.Path(tmp)).resolve()
        work.mkdir(parents=True, exist_ok=True)
        if args.list:
            linux_firmware(work, True)
            return
        OUT.mkdir(parents=True, exist_ok=True)
        sources = [linux_firmware(work, False), camera_firmware(work), sound_firmware(work)]
        (OUT / 'FIRMWARE_SOURCE.txt').write_text('\n'.join(sources) + '\n')
    size = sum(f.stat().st_size for f in OUT.rglob('*') if f.is_file())
    print(f'{OUT}: {size / 1e6:.0f} MB')


if __name__ == '__main__':
    main()
