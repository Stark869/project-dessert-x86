#!/usr/bin/env python3
"""run_isa_qemu.py [KERNEL] [CPU] -- boot KERNEL with the instruction emulator's own test program (guest_test.c) as /init.

The virtual processor (Skylake-Client unless given; Haswell also lacks ADX, RDSEED and CLFLUSHOPT) does not have the instructions, so
a kernel without the emulator ends in SIGILL. QEMU computes the processor itself, never KVM: the real one could run them.
"""
import pathlib
import shutil
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def cpio(files):
    out = bytearray()
    ino = [1000]

    def ent(name, mode, data=b""):
        raw = name.encode() + b"\0"
        ino[0] += 1
        f = [ino[0], mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(raw), 0]
        out.extend(b"070701" + b"".join(b"%08x" % n for n in f) + raw)
        out.extend(bytes(-len(out) % 4))
        out.extend(data)
        out.extend(bytes(-len(out) % 4))

    for name, mode, data in files:
        ent(name, mode, data)
    ent("TRAILER!!!", 0)
    return bytes(out)


def main() -> int:
    kernel = str(pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ROOT / "usb/out/BOOTX64.EFI").resolve())
    # QEMU CPU model. Skylake-Client lacks the AVX-512-era instructions the emulator covers, but it has ADX; Haswell does not,
    # so `run_isa_qemu.py KERNEL Haswell` also exercises the ADCX/ADOX emulation.
    cpu = sys.argv[2] if len(sys.argv) > 2 else "Skylake-Client"
    test = HERE / "t"
    if not test.exists():
        print("no test program (kernel/isa_emu_test/t): run kernel/isa_emu_test/build_test.sh")
        return 2
    files = [
        ("dev", 0o40755, b""),
        ("dev/console", 0o20600, b""),
        ("init", 0o100755, test.read_bytes()),
    ]
    with tempfile.TemporaryDirectory() as tmp:
        rd = pathlib.Path(tmp) / "rd.cpio"
        rd.write_bytes(cpio(files))
        qemu = ["qemu-system-x86_64"]
        if not shutil.which(qemu[0]):       # not installed here: the image tools/boringssl-android/qemu_test.py builds
            paths = [arg for d in (tmp, str(pathlib.Path(kernel).resolve().parent)) for arg in ("-v", d + ":" + d + ":ro")]
            qemu = ["docker", "run", "--rm"] + paths + ["dessert-qemu"] + qemu
        cmd = qemu + ["-machine", "q35,accel=tcg", "-cpu", cpu, "-m", "1024",
               "-smp", "2", "-nographic", "-no-reboot", "-nic", "none", "-kernel", kernel,
               "-initrd", str(rd), "-append",
               "console=ttyS0 8250.nr_uarts=1 panic=-1 loglevel=4 rdinit=/init"]
        r = subprocess.run(cmd, capture_output=True, text=True, errors="replace", timeout=300)
    out = r.stdout + r.stderr
    (HERE / ("last_isa.%s.log" % cpu)).write_text(out)
    passes = out.count("PASS ")
    fails = out.count("FAIL ")
    print("%d PASS, %d FAIL (-cpu %s)" % (passes, fails, cpu))
    for line in out.splitlines():
        if line.startswith(("PASS ", "FAIL ")):
            print(" ", line)
    # the program prints its verdict last: a crash or a hang on the way cannot look like success
    if "ISA_EMU_TEST_PASS" in out and passes and fails == 0:
        print("ISA_EMU_TEST_PASS")
        return 0
    print("ISA_EMU_TEST_FAIL")
    return 1


if __name__ == "__main__":
    sys.exit(main())
