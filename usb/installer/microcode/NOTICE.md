# CPU microcode inside the kernel

`BOOTX64.EFI` carries CPU microcode, unchanged, which the kernel loads at the start of each boot when it is newer than the BIOS's:

- Intel: 6th generation and later client processors, from [Intel's microcode repository](https://github.com/intel/Intel-Linux-Processor-Microcode-Data-Files), release microcode-20261110. Licence: `LICENSE.intel`.
- AMD: families 17h, 19h and 1Ah (Ryzen), from [linux-firmware](https://gitlab.com/kernel-firmware/linux-firmware), commit d418cdea2c593f58f08dc0bde55bd87a9418fab6. Licence: `LICENSE.amd-ucode`.

The files and their checksums are listed in `kernel/microcode.sha256` of the project's sources.
