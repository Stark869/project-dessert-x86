#!/bin/bash
# kernel/options.py: every needed option of kernel/options.txt is noticed when it is lost.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
python3 -I - "$ROOT/kernel" <<'P'
import contextlib, io, pathlib, sys, tempfile
sys.path.insert(0, sys.argv[1])
import options

def run(*args):
    sys.argv = ['options.py', *map(str, args)]
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        try:
            options.main()
            return 0, out.getvalue()
        except SystemExit as e:
            return e.code or 0, out.getvalue()

listed, needed = options.read_list()
with tempfile.TemporaryDirectory() as tmp:
    base, full, broken = (pathlib.Path(tmp) / n for n in ('base', 'full', 'broken'))
    base.write_text('CONFIG_KEPT=y\nCONFIG_KSU=m\n# CONFIG_X86_MSR is not set\n')
    run('set', base, full)
    config = options.read_config(full)
    assert config == listed | {'KEPT': 'y'}, 'set does not give the list on top of the base'
    assert run('check', full) == (0, ''), 'a complete configuration is refused'
    for name in listed:
        config = options.read_config(full)
        config[name] = 'y' if listed[name] == 'n' else 'n'
        broken.write_text(''.join(f'CONFIG_{k}={v}\n' for k, v in config.items()))
        status, text = run('check', broken)
        assert status == (1 if name in needed else 0) and f'CONFIG_{name} ' in text, f'{name}: status {status}, {text}'
# what the cameras, KernelSU and the CPU limits rest on
for name in ('KSU MEDIA_PCI_SUPPORT IPU_BRIDGE VIDEO_INTEL_IPU6 VIDEO_OV5675 VIDEO_OV8856 VIDEO_DW9714 INTEL_SKL_INT3472 GPIO_TPS68470 '
             'REGULATOR_TPS68470 COMMON_CLK_TPS68470 X86_MSR').split():
    assert listed.get(name) in ('y', 'm'), name
    assert name in needed or name == 'MEDIA_PCI_SUPPORT', name
print(f'{len(listed)} options, {len(needed)} needed')
P
echo KERNEL_OPTIONS_TEST_PASS
