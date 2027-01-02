#!/usr/bin/env python3
"""build_windows.py: build the flashable Project Dessert x86 image with Python alone: no docker, sh or admin rights. build.cmd starts
it on Windows, build-linux.sh on Linux and build-mac.command on macOS. It does what ./build.sh + tools/make_dessert86_image.sh do, with the docker
steps replaced: busybox comes straight from Debian's archive, and the GPT, FAT32 and ext4 file systems are written by
tools/imgfs.py instead of sfdisk/mkfs.fat/mcopy/mke2fs.

  build.cmd                        menu (standard or persistent image)
  build.cmd --standard             dist/Dessert86-YYYYMMDD.img        (live USB installer, MODE=ask/install)
  build.cmd --looper [--data-size 8]
                                   dist/Dessert86-looper-YYYYMMDD.img (persistent /data on the stick, MODE=boot)
  build.cmd --dry-run              show what would be downloaded, change nothing
  build.cmd -y                     don't ask before downloading
  build.cmd --set KEY=value        set a dessert.cfg key in this image only (repeatable; same as DESSERT_CFG_SET)
  build.cmd --debug-logs           full logcat and verbose diagnostics (DESSERT_DEBUG_LOGS=1)
  build.cmd --no-camera-bridge     leave the Latitude 7320 cameras off (DESSERT_IPU6_CAMERA_BRIDGE=0)

Not available here (they need docker or Linux disk tools; use ./build.sh on Linux/macOS for them): --auto host tailoring,
--dualboot, the experimental sensor sub-HAL, and rebuilding the fingerprint HAL (the committed usb/dessert_fp is used).
Needs: Python 3.8+ (python.org), about 35 GB free disk. Flash the result with balenaEtcher or, on Windows, Rufus (DD mode).
"""
import argparse, datetime, hashlib, lzma, os, re, shutil, subprocess, sys, tarfile, tempfile, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
WINDOWS = os.name == 'nt'
MAC = sys.platform == 'darwin'
START = 'build.cmd' if WINDOWS else 'sh build-mac.command' if MAC else './build-linux.sh'
sys.path.insert(0, HERE)
import imgfs  # noqa: E402

MiB = 1 << 20
PARTS = ['system_a', 'vendor_a', 'product_a', 'system_ext_a', 'system_dlkm_a', 'vendor_dlkm_a']
DEBIAN = 'https://deb.debian.org/debian'
DEBIAN_SUITE = 'trixie'          # tools/fetch_busybox.sh uses debian:trixie-slim
IPU6_FW_SHA256 = '70cbe88d075dc03938a94a897912409c5fdd56dc987b3db2a9a2a867bb2f5f99'  # tools/check_camera_payload.sh
NO_CRLF_FIX = ('.bat', '.cmd', '.ps1', '.reg', '.inf')
LF_TYPES = ('.sh', '.cfg', '.rc', '.xml', '.json', '.prop', '.layout')


def say(msg):
    print('\n== %s' % msg, flush=True)


def die(msg):
    print('ERROR: %s' % msg, file=sys.stderr, flush=True)
    sys.exit(1)


def sha256(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for b in iter(lambda: f.read(8 * MiB), b''):
            h.update(b)
    return h.hexdigest()


# ---------------------------------------------------------------- settings shared with build.sh

def build_sh_pins():
    """The release URLs and sha256 pins, read from build.sh so there is one place to change them."""
    src = open(os.path.join(ROOT, 'build.sh'), encoding='utf-8').read()
    v = {}
    for m in re.finditer(r'(?m)(?:^|;)\s*([A-Z_]+)=([^\s;#]+)', src):
        v.setdefault(m.group(1), m.group(2))
    need = ['REL', 'MODS', 'MODS_SHA', 'REL_FW', 'FW', 'FW_SHA', 'REL_KSU', 'KSU_APK', 'KSU_APK_SHA', 'KSUD', 'KSUD_SHA',
            'REL_SWR', 'SWR', 'SWR_SHA', 'REL_RADV', 'RADV', 'RADV_SHA', 'REL_HASVK', 'HASVK', 'HASVK_SHA', 'CAM_FW_URL', 'CAM_FW_SHA',
            'REL_TOOLBOX', 'TOOLBOX_APK', 'TOOLBOX_SHA', 'REL_CAMPACK', 'CAMPACK', 'CAMPACK_SHA']
    missing = [k for k in need if k not in v]
    if missing:
        die('could not read %s from build.sh' % ', '.join(missing))
    return {k: v[k].strip('"\'') for k in need}


def lapis_build():
    v = {}
    for line in open(os.path.join(ROOT, 'lapis', 'BUILD'), encoding='utf-8'):
        m = re.match(r'\s*([A-Z_]+)=(\S*)', line)
        if m:
            v[m.group(1)] = m.group(2)
    return v


def kernel_release(efi):
    try:
        data = open(efi, 'rb').read()
    except OSError:
        return ''
    m = re.search(rb'([0-9]+\.[0-9]+\.[0-9]+-dessert-whl\+?) \(', data)
    return m.group(1).decode() if m else ''


# ---------------------------------------------------------------- downloads

def fetch(url, dest, want_sha, tries=5):
    """Download url to dest (resumable), then check its sha256; a mismatching file is deleted."""
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    part = dest + '.part'
    if os.path.exists(dest) and not os.path.exists(part):
        os.rename(dest, part)  # a finished download that failed its check before: resume/verify it
    for attempt in range(1, tries + 1):
        have = os.path.getsize(part) if os.path.exists(part) else 0
        req = urllib.request.Request(url, headers={'User-Agent': 'dessert86-build', **({'Range': 'bytes=%d-' % have} if have else {})})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                if have and r.status != 206:
                    have = 0  # server ignored the range: start over
                total = have + int(r.headers.get('Content-Length') or 0)
                with open(part, 'ab' if have else 'wb') as f:
                    done, t0, last = have, time.time(), 0
                    for b in iter(lambda: r.read(1 * MiB), b''):
                        f.write(b)
                        done += len(b)
                        if time.time() - last > 2:
                            last = time.time()
                            rate = (done - have) / max(1e-3, last - t0) / MiB
                            pct = ' %3d%%' % (100 * done // total) if total else ''
                            print('\r   %s:%s %.0f MB, %.1f MB/s   ' % (os.path.basename(dest), pct, done / 1e6, rate), end='', flush=True)
            print()
            break
        except urllib.error.HTTPError as e:
            if e.code == 416:  # already complete
                break
            if attempt == tries:
                die('download failed: %s (%s)' % (url, e))
        except (OSError, urllib.error.URLError) as e:
            if attempt == tries:
                die('download failed: %s (%s)' % (url, e))
            print('\n   retrying (%s)' % e, flush=True)
            time.sleep(3 * attempt)
    # want_sha None: recovery.zip of a build ported from Google's delta OTA (no file checksum); its partitions are checked after
    # extraction against lapis/parts.sha256 instead (read_parts_pin / check_parts).
    if want_sha is not None and sha256(part) != want_sha:
        os.remove(part)
        die('checksum mismatch for %s (file deleted, run again)' % url)
    os.replace(part, dest)


def read_parts_pin():
    """lapis/parts.sha256 (tools/pin_parts.sh): {'system_a.img': (sha256, bytes), ...} and the Google build id in its header."""
    pin, bid = {}, None
    try:
        lines = open(os.path.join(ROOT, 'lapis', 'parts.sha256'), encoding='utf-8').read().splitlines()
    except OSError:
        return pin, bid
    for ln in lines:
        m = re.match(r'# Google build (\S+):', ln)
        if m:
            bid = m.group(1)
        f = ln.split()
        if len(f) == 3 and re.fullmatch(r'[0-9a-f]{64}', f[0]) and f[1].isdigit():
            pin[f[2]] = (f[0], int(f[1]))
    return pin, bid


def check_parts(parts_dir, pin):
    """Like tools/pin_parts.sh --check: every partition's size and sha256 against the pin. Prints each; True when all match."""
    ok = True
    for p in PARTS:
        n = p + '.img'
        path = os.path.join(parts_dir, n)
        if n not in pin:
            print('   %s: not in lapis/parts.sha256' % n); ok = False; continue
        if not os.path.isfile(path):
            print('   %s: missing' % n); ok = False; continue
        if os.path.getsize(path) != pin[n][1]:
            print('   %s: %d bytes, expected %d' % (n, os.path.getsize(path), pin[n][1])); ok = False; continue
        if sha256(path) != pin[n][0]:
            print('   %s: sha256 differs from lapis/parts.sha256' % n); ok = False; continue
        print('   %s: ok' % n)
    return ok


def safe_extract(tar_path, dest):
    """Extract a .tar.xz. Symlinks become symlinks where the OS allows them, else copies of their targets (Windows without
    developer mode); links pointing outside dest are skipped."""
    dest = os.path.abspath(dest)
    links = []
    with tarfile.open(tar_path) as tf:
        members = []
        for m in tf.getmembers():
            target = os.path.abspath(os.path.join(dest, m.name))
            if not (target == dest or target.startswith(dest + os.sep)):
                die('%s: unsafe path %s' % (tar_path, m.name))
            if m.issym() or m.islnk():
                links.append(m)
            elif m.isfile() or m.isdir():
                members.append(m)
        for m in members:
            tf.extract(m, dest, set_attrs=False, **({'filter': 'fully_trusted'} if hasattr(tarfile, 'data_filter') else {}))
    pending = links
    for _ in range(8):  # links to links: resolve in a few passes
        left = []
        for m in pending:
            path = os.path.join(dest, m.name)
            if m.islnk():
                src = os.path.join(dest, m.linkname)
            else:
                if os.path.isabs(m.linkname):
                    continue
                src = os.path.normpath(os.path.join(os.path.dirname(path), m.linkname))
            if not os.path.abspath(src).startswith(dest + os.sep):
                continue
            if not os.path.exists(src):
                left.append(m)
                continue
            if os.path.lexists(path):
                continue
            os.makedirs(os.path.dirname(path), exist_ok=True)
            try:
                if m.islnk():
                    raise OSError
                os.symlink(m.linkname, path, target_is_directory=os.path.isdir(src))
            except (OSError, NotImplementedError):
                if os.path.isdir(src):
                    shutil.copytree(src, path)
                else:
                    shutil.copyfile(src, path)
        if not left or len(left) == len(pending):
            break
        pending = left


def busybox_from_deb(data):
    """bin/busybox out of a .deb (an ar archive holding data.tar.xz)."""
    import io
    if not data.startswith(b'!<arch>\n'):
        die('busybox-static: not a .deb')
    pos, payload = 8, None
    while pos + 60 <= len(data):
        name, size = data[pos:pos + 16].strip().decode(), int(data[pos + 48:pos + 58])
        if name.startswith('data.tar'):
            payload = (name, data[pos + 60:pos + 60 + size])
        pos += 60 + size + (size & 1)
    if not payload or not payload[0].rstrip('/').endswith(('.xz', '.gz', '.tar')):
        die('busybox-static: unsupported .deb payload %s' % (payload and payload[0]))
    with tarfile.open(fileobj=io.BytesIO(payload[1])) as tf:
        m = next((m for m in tf.getmembers() if m.isfile() and re.search(r'(^|/)bin/busybox$', m.name)), None)
        if not m:
            die('busybox-static: no bin/busybox in the package')
        blob = tf.extractfile(m).read()
    if blob[:4] != b'\x7fELF':
        die('busybox-static: bin/busybox is not an ELF binary')
    return blob


def fetch_busybox(dest):
    """Debian's busybox-static (the same package tools/fetch_busybox.sh installs in docker), from the archive's package
    index, its sha256 checked against the index."""
    say('busybox-static from Debian %s' % DEBIAN_SUITE)
    os.makedirs(os.path.join(ROOT, 'build'), exist_ok=True)
    tmp = tempfile.mkdtemp(prefix='busybox.', dir=os.path.join(ROOT, 'build'))
    try:
        idx = '%s/dists/%s/main/binary-amd64/Packages.xz' % (DEBIAN, DEBIAN_SUITE)
        with urllib.request.urlopen(urllib.request.Request(idx, headers={'User-Agent': 'dessert86-build'}), timeout=120) as r:
            packages = lzma.decompress(r.read()).decode('utf-8', 'replace')
        stanza = next((s for s in packages.split('\n\n') if re.search(r'(?m)^Package: busybox-static$', s)), None)
        if not stanza:
            die('busybox-static not found in %s' % idx)
        field = lambda k: re.search(r'(?m)^%s: (.+)$' % k, stanza).group(1).strip()
        print('   busybox-static %s' % field('Version'))
        deb = os.path.join(tmp, 'busybox.deb')
        fetch('%s/%s' % (DEBIAN, field('Filename')), deb, field('SHA256'))
        blob = busybox_from_deb(open(deb, 'rb').read())
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, 'wb') as f:
            f.write(blob)
        try:
            os.chmod(dest, 0o755)
        except OSError:
            pass
        print('   busybox -> %s' % dest)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


# ---------------------------------------------------------------- checks

def module_dir(usb, krel):
    for k in (krel, krel + '+', krel.rstrip('+')):
        d = os.path.join(usb, 'modules', 'lib', 'modules', k)
        if k and os.path.isfile(os.path.join(d, 'kernel', 'drivers', 'iio', 'accel', 'hid-sensor-accel-3d.ko')):
            return d
    return None


def check_camera_payload(usb, krel):
    """tools/check_camera_payload.sh in Python (that script needs sh)."""
    efi = os.path.join(usb, 'out', 'BOOTX64.EFI')
    r = subprocess.run([sys.executable, os.path.join(HERE, 'extract_ikconfig.py'), efi], stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE)
    if r.returncode or not r.stdout:
        die('could not extract the current kernel config from usb/out/BOOTX64.EFI; rebuild it with kernel/build_kernel.sh')
    config = set(r.stdout.decode('utf-8', 'replace').splitlines())
    errs = []
    for s in ['CONFIG_MEDIA_PCI_SUPPORT=y', 'CONFIG_IPU_BRIDGE=m', 'CONFIG_VIDEO_INTEL_IPU6=m', 'CONFIG_VIDEO_OV5675=m',
              'CONFIG_VIDEO_OV8856=m', 'CONFIG_VIDEO_DW9714=m', 'CONFIG_INTEL_SKL_INT3472=m', 'CONFIG_GPIO_TPS68470=m',
              'CONFIG_REGULATOR_TPS68470=m', 'CONFIG_COMMON_CLK_TPS68470=m']:
        if s not in config:
            errs.append('kernel config is missing %s' % s)
    md = os.path.join(usb, 'modules', 'lib', 'modules', krel)
    if not krel or not os.path.isdir(md):
        die("camera payload: no module tree for kernel release '%s'" % (krel or 'unknown'))
    dep_p = os.path.join(md, 'modules.dep')
    if not os.path.isfile(dep_p):
        die('camera payload: missing %s' % dep_p)
    dep = open(dep_p, encoding='utf-8', errors='replace').read()
    alias = open(os.path.join(md, 'modules.alias'), encoding='utf-8', errors='replace').read() \
        if os.path.isfile(os.path.join(md, 'modules.alias')) else ''
    if not re.search(r'(?i)pci:v00008086d00009A19', alias):
        errs.append('module aliases do not include IPU6 PCI ID 8086:9a19')
    if not re.search(r'(?i)acpi.*OVTI5678', alias):
        errs.append('module aliases do not include front sensor ACPI ID OVTI5678')
    if not any(l.split()[:3] == ['alias', 'i2c:dw9714', 'dw9714'] for l in alias.splitlines()):
        errs.append('module aliases do not include the DW9714 VCM driver')
    for mod in ['drivers/media/pci/intel/ipu-bridge.ko', 'drivers/media/pci/intel/ipu6/intel-ipu6.ko',
                'drivers/media/pci/intel/ipu6/intel-ipu6-isys.ko', 'drivers/media/i2c/ov5675.ko', 'drivers/media/i2c/ov8856.ko',
                'drivers/media/i2c/dw9714.ko', 'drivers/gpio/gpio-tps68470.ko', 'drivers/regulator/tps68470-regulator.ko',
                'drivers/clk/clk-tps68470.ko', 'drivers/platform/x86/intel/int3472/intel_skl_int3472_common.ko',
                'drivers/platform/x86/intel/int3472/intel_skl_int3472_discrete.ko',
                'drivers/platform/x86/intel/int3472/intel_skl_int3472_tps68470.ko']:
        m = 'kernel/' + mod
        if not any(os.path.isfile(os.path.join(md, *(m + ext).split('/'))) for ext in ('', '.xz', '.zst')):
            errs.append('missing module %s' % m)
        if not any((m + ext + ':') in dep for ext in ('', '.xz', '.zst')):
            errs.append('modules.dep does not include %s' % m)
    fw = os.path.join(usb, 'firmware', 'intel', 'ipu', 'ipu6_fw.bin')
    if not os.path.isfile(fw):
        errs.append('missing %s' % fw)
    elif sha256(fw) != IPU6_FW_SHA256:
        errs.append('%s does not match the pinned Intel firmware SHA-256' % fw)
    if errs:
        for e in errs:
            print('camera payload: %s' % e, file=sys.stderr)
        die('camera payload: rebuild the kernel with kernel/build_kernel.sh before creating an image')
    print('CAMERA_PAYLOAD_OK (%s)' % krel)


# ---------------------------------------------------------------- line endings

def crlf_files(usb):
    """Files git turned CRLF on checkout (core.autocrlf on Windows) though the repository has them with LF. stage0 runs them
    with busybox sh, which a CR at each line end breaks. Uses git's own record when git is installed (needs_lf has the
    fallback); never Windows scripts (.bat keep CRLF)."""
    try:
        r = subprocess.run(['git', '-C', ROOT, 'ls-files', '--eol', '-z', '--', os.path.relpath(usb, ROOT)],
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        if r.returncode == 0 and r.stdout:
            out = set()
            for rec in r.stdout.split(b'\0'):
                if b'\t' not in rec:
                    continue
                meta, path = rec.split(b'\t', 1)
                f = meta.split()
                if len(f) >= 2 and f[0] == b'i/lf' and f[1] in (b'w/crlf', b'w/mixed'):
                    out.add(os.path.normcase(os.path.abspath(os.path.join(ROOT, path.decode('utf-8', 'replace')))))
            return out, True
    except OSError:
        pass
    return None, False


def needs_lf(path, git_set, git_ok):
    if path.lower().endswith(NO_CRLF_FIX):
        return False
    if git_ok:
        return os.path.normcase(os.path.abspath(path)) in git_set
    # No git (e.g. GitHub Desktop without git on PATH): only scripts and configs the stick reads, since some data files are
    # committed with CRLF on purpose (espeak-ng voices in usb/a11y).
    if os.path.getsize(path) > 16 * MiB:
        return False
    with open(path, 'rb') as f:
        data = f.read()
    if b'\0' in data[:8000] or b'\r\n' not in data:
        return False
    return data.startswith(b'#!') or path.lower().endswith(LF_TYPES)


def text_lf(path):
    return open(path, 'rb').read().replace(b'\r\n', b'\n')


# ---------------------------------------------------------------- dessert.cfg

def cfg_set(cfg, key, value, note=None):
    if re.search(r'(?m)^%s=' % re.escape(key), cfg):
        cfg = re.sub(r'(?m)^%s=.*$' % re.escape(key), lambda _m: '%s=%s' % (key, value), cfg)
    else:
        cfg += ('\n# %s\n' % note if note else '\n') + '%s=%s\n' % (key, value)
    if not re.search(r'(?m)^%s=%s$' % (re.escape(key), re.escape(value)), cfg):
        die('failed to set %s=%s in dessert.cfg' % (key, value))
    return cfg


# ---------------------------------------------------------------- image

def startup_menu(usb, dir_tree):
    """rEFInd with our theme and its icons for Windows and Dessert, as make_dessert86_image.sh and Install-rEFInd-Theme.bat do it."""
    refind = dir_tree(os.path.join(usb, 'refind'))
    name = os.environ.get('REFIND_THEME', 'dessert-m3')
    theme = os.path.join(usb, 'refind-theme', name)
    if not os.path.isfile(os.path.join(theme, 'theme.conf')) or 'refind.conf' not in refind:
        print('   startup menu: without a theme (no usb/refind-theme/%s)' % name)
        return refind
    refind['themes'] = {name: dir_tree(theme)}
    icons = 'icons128' if 'icons128' in refind['themes'][name] else 'icons'
    conf = refind['refind.conf']
    text = (conf.data if conf.data is not None else open(conf.path, 'rb').read()).decode('utf-8').replace('\r\n', '\n')
    for old, new in ((r'os_win[^\\\s]*', ('os_win11', 'os_win', 'os_win8', 'os_windows')),
                     (r'os_(?:chrome|android|dessert86)', ('os_dessert86', 'os_android', 'os_chrome'))):
        icon = next((i for i in new if i + '.png' in refind['themes'][name].get(icons, {})), None)
        if icon:
            path = '\\EFI\\refind\\themes\\%s\\%s\\%s.png' % (name, icons, icon)
            text = re.sub(r'(?m)^( *icon +).*\\%s\.png *$' % old, lambda m: m.group(1) + path, text)
    refind['refind.conf'] = imgfs.FileSource(data=('include themes/%s/theme.conf\n\n%s' % (name, text)).encode('utf-8'))
    print('   startup menu: theme %s' % name)
    return refind


def stage_tree(usb, args, super_img, super_layout):
    """The file trees of the image's two FAT partitions, as tools/make_dessert86_image.sh stages them."""
    git_set, git_ok = crlf_files(usb)
    fixed = []

    def src(path):
        if needs_lf(path, git_set, git_ok):
            fixed.append(os.path.relpath(path, ROOT))
            return imgfs.FileSource(data=text_lf(path))
        return imgfs.FileSource(path)

    def dir_tree(path):
        out = {}
        for e in sorted(os.listdir(path)):
            p = os.path.join(path, e)
            if e == '.DS_Store':  # the Finder's notes about a folder it has shown
                continue
            if os.path.isdir(p):
                out[e] = dir_tree(p)
            elif os.path.isfile(p):
                out[e] = src(p)
        return out

    efi = os.path.join(usb, 'out', 'BOOTX64.EFI')
    G = {'super.img': imgfs.FileSource(super_img), 'super.layout': imgfs.FileSource(data=text_lf(super_layout))}  # an older Windows build left CRLF in it
    for f in ['hook.sh', 'stick_fat.sh', 'optimize.sh', 'aidiag.sh', 'native_zygote.sh', 'early_patch.sh',
              'sensor_vendor_overlay.sh', 'sensor_trial_diag.sh', 'lockscreen_diag.sh', 'device_name.sh', 'deep_doze.sh', 'user_defaults.sh', 'smartspace_rebind.sh', 'tablet_mode.sh', 'display_refresh.sh', 'wifi_resume.sh', 'rotation_tile.sh', 'oem_apps.sh', 'data_checkpoint.sh', 'data_encryption.sh', 'appslab_gfx.sh', 'libdessert_noccs.so', 'system_flags.sh', 'camera_debug.sh', 'gfxdiag.sh', 'dock_login.sh', 'gamebar_prep.sh', 'icons.sh', 'icon-tool.jar', 'selinux_enforce.sh', 'selinux_enforce.cil',
              'hwdetect.sh', 'sensordiag.sh', 'sleepdiag.sh', 'mask_vendor_modules.sh', 'install.sh', 'apex_patch.sh', 'dessert.cfg',
              'crossystem', 'bootdisk.img', 'libkm_compat.so', 'libnb.so', 'berberis_vdso.so', 'system_ext_manifest.xml', 'soft_gk', 'dessert_fp', 'dessert_fp_syna', 'dessert_fp_533c', 'dessert_fp_cros', 'dessert_fp_cv3',
              'sysupdate.sh', 'sysupdate.pub', 'report.pub', 'dessert86-updater.apk', 'apps_install.sh', 'phonehub_fix.sh',
              'pccast_install.sh', 'pc-cast.apk', 'pc-cast-uinput-helper',
              'phonehub-tool.jar', 'ror_clear.sh', 'Setup-Boot-Menu.bat', 'Restart-to-Dessert86.bat', 'Install-rEFInd-Theme.bat',
              'dessert_thermal_hal', 'google-ota.pub', 'port_anchors.txt']:
        p = os.path.join(usb, f)
        if os.path.isfile(p):
            G[f] = src(p)
    # Without the Dessert Toolbox the install never gets an update (main() downloads it; make_dessert86_image.sh refuses the same way)
    if 'dessert86-updater.apk' not in G or not os.path.getsize(os.path.join(usb, 'dessert86-updater.apk')):
        die('missing %s: the Dessert Toolbox app (run %s again to download it)' % (os.path.join(usb, 'dessert86-updater.apk'), START))
    cfg_default = G['dessert.cfg']
    G['dessert.cfg.default'] = cfg_default  # the tagged dessert.cfg as shipped, for the Updater app's boot options
    for d in ['firmware', 'patched', 'audio', 'installer', 'kmod', 'modules', 'surface', 'ksu', 'thermal', 'display', 'modem',
              'device']:
        p = os.path.join(usb, d)
        if not os.path.isdir(p):
            die('missing %s (tools/make_dessert86_image.sh needs it too)' % p)
        G[d] = dir_tree(p)
    if os.path.isdir(os.path.join(usb, 'a11y', 'bin')):
        G['a11y'] = dir_tree(os.path.join(usb, 'a11y'))
    if os.path.isdir(os.path.join(usb, 'apps')):
        G['apps'] = dir_tree(os.path.join(usb, 'apps'))
        print('   bundled apps included (%d apk)' % sum(1 for n in G['apps'] if n.endswith('.apk')))
    if os.path.isdir(os.path.join(usb, 'camera')):
        G['camera'] = dir_tree(os.path.join(usb, 'camera'))
        print('   camera calibration: included (%d files)' % len(G['camera']))
    else:
        print('   camera calibration: not included (no usb/camera/; generic camera colour)')
    if os.path.isfile(os.path.join(usb, 'ipu6pub', 'root.tgz')):
        G['ipu6pub'] = dir_tree(os.path.join(usb, 'ipu6pub'))
        print('   Intel public camera pack: included (ipu6pub/)')
    if os.path.isdir(os.path.join(usb, 'ipu6hal')):
        G['ipu6hal'] = dir_tree(os.path.join(usb, 'ipu6hal'))
        print('   Intel camera HAL: included (ipu6hal/: %s)' % ' '.join(sorted(G['ipu6hal'])))
    # both the '+' and the plain kernel release name (hwdetect binds dessert/modules/lib/modules/$(uname -r)); FAT has no symlinks
    mods = G['modules'].get('lib', {}).get('modules', {})
    for name in list(mods):
        if name.endswith('-dessert-whl+') and name[:-1] not in mods:
            mods[name[:-1]] = mods[name]
        elif name.endswith('-dessert-whl') and name + '+' not in mods:
            mods[name + '+'] = mods[name]
    G['logs'] = {}

    # dessert.cfg for this image
    cfg = (cfg_default.data if cfg_default.data is not None else open(cfg_default.path, 'rb').read()).decode('utf-8')
    if args.type == 'looper':
        cfg = cfg_set(cfg, 'MODE', 'boot')
    elif not re.search(r'(?m)^MODE=(ask|install)$', cfg):
        cfg = cfg_set(cfg, 'MODE', 'install')
    if args.debug_logs:
        cfg = cfg_set(cfg, 'DEBUG_LOGS', '1')
    if args.camera_bridge:
        for p in ['installer/bin/ipu6-camera-bridge.sh', 'installer/bin/ipu6-loopback', 'kmod/v4l2loopback.ko',
                  'surface/fake_uvc_desc.bin', 'surface/latitude_fake_uvc_desc.bin', 'surface/latitude_rear_fake_uvc_desc.bin']:
            q = os.path.join(usb, *p.split('/'))
            if not (os.path.isfile(q) and os.path.getsize(q)):
                die('missing IPU6 bridge test payload: %s' % q)
        cfg = cfg_set(cfg, 'CAMERA_BRIDGE', '1')
        cfg = cfg_set(cfg, 'FINGERPRINT', '1')
    for kv in args.set:
        k, sep, v = kv.partition('=')
        if not sep or not re.fullmatch(r'[A-Z0-9_]+', k) or not re.fullmatch(r'[A-Za-z0-9._,:+-]*', v):
            die("--set: bad 'KEY=value': %s" % kv)
        cfg = cfg_set(cfg, k, v, 'Set for this image (DESSERT_CFG_SET)')
        print('   dessert.cfg: %s=%s (DESSERT_CFG_SET)' % (k, v))
    G['dessert.cfg'] = imgfs.FileSource(data=cfg.encode('utf-8'))

    if args.type == 'looper':
        readme = ('Project Dessert x86: Persistent image (looper mode).\nPre-configured with persistent ext4 /metadata and /data (%d GB sparse '
                  'userdata partition).\nBoots directly into Android (MODE=boot).\nSettings: dessert/dessert.cfg. Logs: dessert/logs/boot-N/.\n'
                  % args.data_size)
    else:
        readme = ('Project Dessert x86: Googlebook OS on ordinary laptops\n\nStart the computer from this stick (often with F12 or F9 when the '
                  "maker's logo is there) and choose what to do.\n\ndessert/dessert.cfg      the settings\n"
                  'dessert/logs/boot-N/     what happened at each start. hwdetect.txt says which hardware was found\n')
    top = {'EFI': {'BOOT': {'BOOTX64.EFI': imgfs.FileSource(efi)}}, 'dessert': G,
           'busybox': imgfs.FileSource(os.path.join(ROOT, 'kernel', 'out', 'busybox')),
           'README.txt': imgfs.FileSource(data=readme.encode())}
    for w in ['Setup-Boot-Menu.bat', 'Restart-to-Dessert86.bat', 'Install-rEFInd-Theme.bat']:
        if os.path.isfile(os.path.join(usb, w)):
            top[w] = imgfs.FileSource(os.path.join(usb, w))
    if os.path.isdir(os.path.join(usb, 'refind')):
        # G: install.sh copies it from there to the internal disk's EFI partition on a dual boot
        top['refind'] = G['refind'] = startup_menu(usb, dir_tree)
    if fixed:
        print('   line endings: %d text files converted back to LF (git checked them out with CRLF), e.g. %s'
              % (len(fixed), fixed[0]))
    # Secure Boot (docs/secure-boot.md): Fedora's Microsoft-signed shim starts the kernel (grubx64.efi), as make_dessert86_image.sh does.
    sbd = os.path.join(usb, 'secureboot')
    if not os.path.isfile(os.path.join(sbd, 'shimx64.efi')):
        sbd = os.path.join(ROOT, 'usb', 'secureboot')
    sbf = [os.path.join(sbd, f) for f in ('shimx64.efi', 'mmx64.efi', 'DESSERT_MOK.cer')]
    if os.environ.get('SECURE_BOOT_STICK', '1') == '1' and all(os.path.isfile(f) for f in sbf):
        G['secureboot'] = {os.path.basename(f): imgfs.FileSource(f) for f in sbf}
        boot = {'BOOTX64.EFI': imgfs.FileSource(sbf[0]), 'grubx64.efi': imgfs.FileSource(efi),
                'mmx64.efi': imgfs.FileSource(sbf[1]), 'DESSERT_MOK.cer': imgfs.FileSource(sbf[2])}
        print('   Secure Boot: shim 16.1 -> grubx64.efi (kernel) on the EFI partition')
        return {'EFI': {'BOOT': boot}, 'DESSERT_MOK.cer': imgfs.FileSource(sbf[2])}, top
    return {'EFI': {'BOOT': {'BOOTX64.EFI': imgfs.FileSource(efi)}}}, top


def make_image(usb, args, super_img, super_layout):
    name = ('Dessert86-looper-' if args.type == 'looper' else 'Dessert86-') + datetime.date.today().strftime('%Y%m%d')
    out = os.path.join(ROOT, 'dist')
    os.makedirs(out, exist_ok=True)
    img = os.path.join(out, name + '.img')
    say('assembling files (%s mode)' % args.type)
    efi_tree, sys_tree = stage_tree(usb, args, super_img, super_layout)
    if args.type == 'looper':
        parts = [('DESSERT_EFI', imgfs.ESP_TYPE, 512, 'fat', efi_tree), ('DESSERTSYS', imgfs.BASIC_DATA_TYPE, 12288, 'fat', sys_tree),
                 ('DESSERT_META', imgfs.LINUX_FS_TYPE, 64, 'ext4', None),
                 ('DESSERT_DATA', imgfs.LINUX_FS_TYPE, args.data_size * 1024, 'ext4', None)]
        labels = {'DESSERT_EFI': 'DESSERT_EFI', 'DESSERTSYS': 'DESSERTSYS'}
    else:
        parts = [('Project Dessert x86 EFI', imgfs.ESP_TYPE, 256, 'fat', efi_tree), ('Project Dessert x86', imgfs.BASIC_DATA_TYPE, 6144, 'fat', sys_tree)]
        labels = {'Project Dessert x86 EFI': 'EFI', 'Project Dessert x86': 'DESSERT'}
    need = imgfs.tree_size(sys_tree)
    avail = parts[1][2] * MiB * 99 // 100
    if need > avail:
        die('the files (%d MiB) do not fit the %d MiB system partition' % (need // MiB, parts[1][2]))
    print('   %d MiB of files for the %d MiB system partition' % (need // MiB, parts[1][2]))
    total_mb = 1 + sum(p[2] for p in parts) + 1
    say('writing %s (%d MiB)' % (img, total_mb))
    if os.path.exists(img):
        os.remove(img)
    disk = imgfs.Disk(img + '.part', total_mb * MiB)
    try:
        gpt, lba = [], 2048
        for pname, ptype, mb, _fs, _t in parts:
            gpt.append((pname, ptype, lba, mb * 2048))
            lba += mb * 2048
        imgfs.write_gpt(disk, gpt)
        for (pname, _pt, mb, fs, tree), (_n, _t, first, _s) in zip(parts, gpt):
            off = first * 512
            if fs == 'fat':
                t0, size = time.time(), imgfs.tree_size(tree)

                def prog(done, _l=pname, _s=size, _t0=t0):
                    print('\r   %s: %d%% (%.0f MB/s)  ' % (_l, 100 * done // max(1, _s), done / MiB / max(0.1, time.time() - _t0)),
                          end='', flush=True)
                info = imgfs.write_fat32(disk, off, mb * MiB, labels[pname], tree, hidden_sectors=first, progress=prog)
                print('\r   %-10s FAT32 %5d MiB, %d KiB clusters, %d MiB free' % (labels[pname], mb, info['cluster_bytes'] // 1024,
                                                                                info['free_bytes'] // MiB))
            else:
                data = pname == 'DESSERT_DATA'
                info = imgfs.write_ext4(disk, off, mb * MiB, pname, reserved_pct=0 if data else 5, verity=data)
                print('   %-10s ext4  %5d MiB, %d inodes, %d MiB journal' % (pname, mb, info['inodes'],
                                                                         info['journal_blocks'] * 4096 // MiB))
    finally:
        disk.close()
    os.replace(img + '.part', img)
    digest = sha256(img)
    with open(img + '.sha256', 'w', newline='\n') as f:
        f.write('%s  %s\n' % (digest, os.path.basename(img)))
    print('%s  %s' % (digest, os.path.basename(img)))
    return img


# ---------------------------------------------------------------- main

def main():
    ap = argparse.ArgumentParser(description='Build the Project Dessert x86 USB image without docker.',
                                 formatter_class=argparse.RawDescriptionHelpFormatter, epilog=__doc__.split('\n\n', 1)[1].replace('build.cmd', START))
    g = ap.add_mutually_exclusive_group()
    g.add_argument('--standard', dest='type', action='store_const', const='standard')
    g.add_argument('--looper', '--loopback', dest='type', action='store_const', const='looper')
    ap.add_argument('--data-size', type=int, default=8,
                    help='GB for /data in the looper image (default 8; it grows to fill the stick at first boot)')
    ap.add_argument('-y', '--yes', action='store_true')
    ap.add_argument('--dry-run', action='store_true')
    ap.add_argument('--set', action='append', default=os.environ.get('DESSERT_CFG_SET', '').split(), metavar='KEY=value')
    ap.add_argument('--debug-logs', action='store_true', default=os.environ.get('DESSERT_DEBUG_LOGS') == '1')
    ap.add_argument('--no-camera-bridge', dest='camera_bridge', action='store_false',
                    default=os.environ.get('DESSERT_IPU6_CAMERA_BRIDGE', '1') == '1')
    for opt in ('--auto', '--host', '--dualboot', '--dual-boot'):
        ap.add_argument(opt, action='store_true', help=argparse.SUPPRESS)
    ap.add_argument('--target', help=argparse.SUPPRESS)
    ap.add_argument('--text', action='store_true', help=argparse.SUPPRESS)   # build.cmd: no window
    args = ap.parse_args()
    if args.auto or args.host or args.dualboot or args.dual_boot or args.target:
        die('--auto and --dualboot need Linux tools; run ./build.sh on Linux for them (this builds --standard or --looper)')
    if sys.version_info < (3, 8):
        die('needs Python 3.8 or newer')
    if args.data_size < 1:
        die('--data-size must be at least 1 (GB)')
    if not args.type:
        if args.yes:
            args.type = 'standard'
        else:
            print('  1) Standard live USB installer (MODE=install/ask) [default]')
            print('  2) Persistent image: Android with /data on the stick (MODE=boot)')
            a = input('Choose [1-2, default: 1]: ').strip()
            args.type = 'looper' if a in ('2', 'looper') else 'standard'
            if args.type == 'looper':
                s = input('userdata (/data) size in GB (grows to fill the stick at first boot) [default: 8]: ').strip()
                if s.isdigit() and int(s) > 0:
                    args.data_size = int(s)

    os.chdir(ROOT)
    usb = os.path.join(ROOT, 'usb')
    pins = build_sh_pins()
    lb = lapis_build()
    google = lb.get('URL', '')
    efi = os.path.join(usb, 'out', 'BOOTX64.EFI')
    if not os.path.isfile(efi):
        die('missing usb/out/BOOTX64.EFI (it is in the repository: is this a complete checkout?)')
    krel = kernel_release(efi)
    busybox = os.path.join(ROOT, 'kernel', 'out', 'busybox')
    prebuilt = next(((os.path.join(ROOT, d, 'super.img'), os.path.join(ROOT, d, 'super.layout')) for d in ('build', 'dist')
                     if os.path.isfile(os.path.join(ROOT, d, 'super.img')) and os.path.isfile(os.path.join(ROOT, d, 'super.layout'))),
                    None)
    parts_dir = os.path.join(ROOT, 'lapis', 'parts')
    pin, pin_bid = read_parts_pin()
    # sizes against lapis/parts.sha256 (cheap): partitions of another Google build (an older checkout) are extracted again
    have_parts = prebuilt or all(os.path.isfile(os.path.join(parts_dir, p + '.img')) and
                                 os.path.getsize(os.path.join(parts_dir, p + '.img')) and
                                 os.path.getsize(os.path.join(parts_dir, p + '.img')) == pin.get(p + '.img', (None, -1))[1]
                                 for p in PARTS)
    have_swr = all(os.path.isfile(os.path.join(usb, 'patched', 'vulkan.swiftshader' + end)) for end in ('.so', '.NOTICE.txt'))
    radv_so = os.path.join(usb, 'patched', 'vulkan.radv.so')
    have_radv = (os.path.isfile(radv_so) and b'DESSERT_RADV_UNPACK=1' in open(radv_so, 'rb').read() and
                 os.path.isfile(os.path.join(os.path.dirname(radv_so), 'radeonsi_drv_video.so')))
    hasvk_so = os.path.join(usb, 'patched', 'vulkan.hasvk.so')
    have_hasvk = os.path.isfile(hasvk_so) and b'DESSERT_HASVK=2' in open(hasvk_so, 'rb').read()
    have_ksu = os.path.isfile(os.path.join(usb, 'ksu', 'manager.apk')) and os.path.isfile(os.path.join(usb, 'ksu', 'ksud'))
    have_fw = os.path.isfile(os.path.join(usb, 'firmware', 'ath11k', 'QCA6698AQ', 'hw2.1', 'amss.bin'))
    toolbox = os.path.join(usb, 'dessert86-updater.apk')
    have_toolbox = os.path.isfile(toolbox) and os.path.getsize(toolbox) > 0

    need = []
    if not have_parts:
        need.append("Google's recovery image: %s (7.7 GB, from dl.google.com)" % google)
    if not os.path.isfile(busybox):
        need.append('busybox-static from Debian (package index ~10 MB + ~1 MB, from deb.debian.org)')
    if not module_dir(usb, krel):
        need.append("%s (14 MB, from this project's GitHub release)" % pins['MODS'])
    if not have_fw:
        need.append("%s (88 MB, from this project's GitHub release)" % pins['FW'])
    if not os.path.isfile(os.path.join(usb, 'firmware', 'intel', 'ipu', 'ipu6_fw.bin')):
        need.append("Intel IPU6 camera firmware (ipu6_fw.bin, 1 MB, from Intel's ipu6-camera-bins on GitHub)")
    if not have_swr:
        need.append("%s (software GPU driver for AMD graphics, 6 MB, from this project's GitHub release)" % pins['SWR'])
    if not have_radv:
        need.append("%s (AMD Vulkan and video driver, 4 MB, from this project's GitHub release)" % pins['RADV'])
    if not have_hasvk:
        need.append("%s (Vulkan driver for 4th/5th gen Intel graphics, hasvk, 4 MB, from this project's GitHub release)" % pins['HASVK'])
    if not have_ksu:
        need.append('%s + %s (19 MB, from the KernelSU release on GitHub)' % (pins['KSU_APK'], pins['KSUD']))
    if not have_toolbox:
        need.append("%s (the Dessert Toolbox app, 0.4 MB, from this project's GitHub release)" % pins['TOOLBOX_APK'])
    if need:
        print('This will download:\n' + '\n'.join('  - ' + n for n in need))
    else:
        say('everything is already downloaded')
    print('Image: %s%s' % (args.type, ', /data %d GB' % args.data_size if args.type == 'looper' else ''))
    print('Latitude 7320 cameras: %s' % ('on (--no-camera-bridge to leave them off)' if args.camera_bridge else 'off'))
    print('Fingerprint HAL: the committed usb/dessert_fp (rebuilding it needs docker: ./build.sh)'
          if os.path.isfile(os.path.join(usb, 'dessert_fp')) else 'Fingerprint HAL: not included (no usb/dessert_fp)')
    free = shutil.disk_usage(ROOT).free
    if free < 36e9:
        print('\nWARNING: only %d GB free here; about 35 GB are needed.' % (free // 10**9))
    if args.dry_run:
        print('(dry run: nothing changed)')
        return
    for d in ('.', 'dist', 'build', 'lapis', 'usb'):
        if os.path.isdir(d) and not os.access(d, os.W_OK):
            die('no permission to write in %s%s' % (os.path.abspath(d), '' if WINDOWS else
                ' (after ./build.sh with docker it belongs to root). This gives it to you:\n  sudo chown -R "$(id -u)" "%s"' % os.path.abspath(d)))
    if need and not args.yes:
        if input('\nContinue? [y/N] ').strip().lower() not in ('y', 'yes'):
            sys.exit(1)

    if not have_parts:
        say("1/4 Google's OS image")
        # What is checked is each extracted partition, against lapis/parts.sha256 (a build ported from Google's delta OTA has no
        # recovery.zip checksum). lapis/recovery.zip.sha256, when it holds one, is checked as well. Same as build.sh.
        if pin_bid != lb.get('BUILD_ID') or not pin:
            die('lapis/parts.sha256 is not for Google build %s (tools/pin_parts.sh, porting.md)' % lb.get('BUILD_ID', '?'))
        try:
            zsha = open(os.path.join(ROOT, 'lapis', 'recovery.zip.sha256'), encoding='utf-8').read().split()[0]
        except (OSError, IndexError):
            zsha = ''
        zpath = os.path.join(ROOT, 'lapis', 'recovery.zip')
        fetch(google, zpath, zsha if re.fullmatch(r'[0-9a-f]{64}', zsha) else None)
        shutil.rmtree(parts_dir, ignore_errors=True)
        r = subprocess.run([sys.executable, os.path.join(HERE, 'fetch_google_parts.py'), zpath, parts_dir] + PARTS)
        if r.returncode:
            die('extracting the partitions from lapis/recovery.zip failed')
        if not check_parts(parts_dir, pin):
            shutil.rmtree(parts_dir, ignore_errors=True)
            os.remove(zpath)
            die("Google's recovery image does not hold the partitions this version of Project Dessert x86 was made for "
                '(lapis/parts.sha256): deleted it; run again, and report it if it happens again')
        if os.environ.get('KEEP_ZIP') != '1':
            os.remove(zpath)
    else:
        say("1/4 Google's OS image: already extracted")

    if not os.path.isfile(busybox):
        say('2/4 busybox')
        fetch_busybox(busybox)
    else:
        say('2/4 busybox: present')

    if not module_dir(usb, krel):
        say('3/4 kernel modules and firmware')
        tar = os.path.join(ROOT, 'build', 'dl', pins['MODS'])
        fetch('%s/%s' % (pins['REL'], pins['MODS']), tar, pins['MODS_SHA'])
        shutil.rmtree(os.path.join(usb, 'modules'), ignore_errors=True)
        safe_extract(tar, usb)
        if krel:
            base = os.path.join(usb, 'modules', 'lib', 'modules')
            for alt in (krel + '+', krel.rstrip('+')):
                if alt != krel and os.path.isdir(os.path.join(base, alt)) and not os.path.isdir(os.path.join(base, krel)):
                    shutil.copytree(os.path.join(base, alt), os.path.join(base, krel), symlinks=True)
        if not module_dir(usb, krel):
            die('the module tree in %s is not for this kernel (%s): usb/modules/lib/modules/ holds %s'
                % (pins['MODS'], krel or 'unknown', ' '.join(os.listdir(os.path.join(usb, 'modules', 'lib', 'modules')))))
    else:
        say('3/4 kernel modules: present')
    if not have_fw:
        tar = os.path.join(ROOT, 'build', 'dl', pins['FW'])
        fetch('%s/%s' % (pins['REL_FW'], pins['FW']), tar, pins['FW_SHA'])
        safe_extract(tar, usb)
    else:
        print('    firmware: present')
    if not have_swr:
        try:
            tar = os.path.join(ROOT, 'build', 'dl', pins['SWR'])
            fetch('%s/%s' % (pins['REL_SWR'], pins['SWR']), tar, pins['SWR_SHA'])
            safe_extract(tar, usb)
        except SystemExit:
            print('\nWARNING: no software GPU driver in this image; it will not render on AMD graphics (Intel laptops are unaffected).')
    else:
        print('    software GPU driver (SwiftShader): present')
    if not have_radv:
        try:
            tar = os.path.join(ROOT, 'build', 'dl', pins['RADV'])
            fetch('%s/%s' % (pins['REL_RADV'], pins['RADV']), tar, pins['RADV_SHA'])
            safe_extract(tar, usb)
        except SystemExit:
            print('\nWARNING: no AMD Vulkan driver (RADV) in this image; AMD laptops will draw on the CPU (SwiftShader).')
    else:
        print('    AMD Vulkan driver (RADV): present')
    if not have_hasvk:
        try:
            tar = os.path.join(ROOT, 'build', 'dl', pins['HASVK'])
            fetch('%s/%s' % (pins['REL_HASVK'], pins['HASVK']), tar, pins['HASVK_SHA'])
            safe_extract(tar, usb)
        except SystemExit:
            print('\nWARNING: no Vulkan driver for 4th/5th gen Intel graphics (hasvk) in this image; those laptops will draw on the CPU (SwiftShader).')
    else:
        print('    Vulkan driver for 4th/5th gen Intel (hasvk): present')
    if not have_ksu:
        fetch('%s/%s' % (pins['REL_KSU'], pins['KSU_APK']), os.path.join(usb, 'ksu', 'manager.apk'), pins['KSU_APK_SHA'])
        fetch('%s/%s' % (pins['REL_KSU'], pins['KSUD']), os.path.join(usb, 'ksu', 'ksud'), pins['KSUD_SHA'])
    else:
        print('    KernelSU manager + ksud: present')
    if not have_toolbox:
        fetch('%s/%s' % (pins['REL_TOOLBOX'], pins['TOOLBOX_APK']), toolbox, pins['TOOLBOX_SHA'])
    else:
        print('    Dessert Toolbox app: present' + ('' if sha256(toolbox) == pins['TOOLBOX_SHA'] else ' (a local build, not the pinned %s)' % pins['TOOLBOX_APK']))

    # Intel's public IPU6 camera pack (build.sh: REL_CAMPACK): optional, MIPI cameras on IPU6 laptops other than the 7320
    campub = os.path.join(usb, 'ipu6pub')
    if not os.path.isfile(os.path.join(campub, 'root.tgz')):
        try:
            dl = os.path.join(ROOT, 'build', 'dl', pins['CAMPACK'])
            os.makedirs(os.path.dirname(dl), exist_ok=True)
            fetch('%s/%s' % (pins['REL_CAMPACK'], pins['CAMPACK']), dl, pins['CAMPACK_SHA'])
            os.makedirs(campub, exist_ok=True)
            with tarfile.open(dl) as tar:
                for name in ('root.tgz', 'README.txt', 'LICENSE.ipu6-camera-bins', 'LICENSE.ipu6-camera-hal'):
                    with tar.extractfile(name) as f, open(os.path.join(campub, name), 'wb') as o:
                        shutil.copyfileobj(f, o)
            print('    Intel public camera pack: unpacked to usb/ipu6pub')
        except (SystemExit, Exception) as e:
            shutil.rmtree(campub, ignore_errors=True)
            print('\nWARNING: no Intel public camera pack in this image (%s); MIPI cameras on IPU6 laptops other than the 7320 stay off.' % e)
    else:
        print('    Intel public camera pack: present')

    cam_fw = os.path.join(usb, 'firmware', 'intel', 'ipu', 'ipu6_fw.bin')
    if not os.path.isfile(cam_fw):
        fetch(pins['CAM_FW_URL'], cam_fw, pins['CAM_FW_SHA'])
    else:
        print('    IPU6 camera firmware: present')

    check_camera_payload(usb, krel if os.path.isdir(os.path.join(usb, 'modules', 'lib', 'modules', krel))
                         else os.path.basename(module_dir(usb, krel) or krel))

    say('4/4 building the image (%s)' % args.type)
    tmp_super = None
    if prebuilt:
        print('== super.img (reusing pre-built image from %s)' % os.path.relpath(os.path.dirname(prebuilt[0]), ROOT))
        super_img, super_layout = prebuilt
    else:
        say('super.img')
        tmp_super = os.path.join(ROOT, 'dist', 'super.tmp')
        os.makedirs(tmp_super, exist_ok=True)
        super_img, super_layout = os.path.join(tmp_super, 'super.img'), os.path.join(tmp_super, 'super.layout')
        r = subprocess.run([sys.executable, os.path.join(usb, 'make_super.py'), super_img, super_layout] +
                           ['%s=%s' % (p, os.path.join(parts_dir, p + '.img')) for p in PARTS])
        if r.returncode:
            die('make_super.py failed')
    try:
        img = make_image(usb, args, super_img, super_layout)
    finally:
        if tmp_super:
            shutil.rmtree(tmp_super, ignore_errors=True)
    print('\nDone: %s (%.1f GB)' % (img, os.path.getsize(img) / 1e9))
    if WINDOWS:
        print('Write it to a USB stick with Rufus (choose "DD Image mode" if it asks) or balenaEtcher; this erases the stick.')
    elif MAC:
        print('Write it to a USB stick with balenaEtcher; this erases the stick. Or in the Terminal, where "diskutil list external"')
        print('shows the number N of the stick:')
        print('  diskutil unmountDisk /dev/diskN && sudo dd if=%s of=/dev/rdiskN bs=4m && diskutil eject /dev/diskN' % os.path.relpath(img, ROOT))
    else:
        print('Write it to a USB stick with balenaEtcher, or with dd (lsblk shows the name of the stick); this erases the stick:')
        print('  sudo dd if=%s of=/dev/NAME bs=4M conv=fsync status=progress' % os.path.relpath(img, ROOT))
    print('Then boot the laptop from the stick (F12 at the logo). With Secure Boot on, see docs/secure-boot.md for the first start.')


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
    except EOFError:
        die('there is nobody to answer the question: use --standard or --looper with -y')
