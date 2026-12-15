Project Dessert x86: public Intel IPU6 camera pack
==================================================

What it is: Intel's IPU6 camera stack for Android-on-PC laptops with MIPI cameras on Intel Tiger Lake, Alder Lake,
Raptor Lake and Meteor Lake, built from Intel's public repositories only. No laptop maker's driver files are in it.

  root.tgz                    a small Linux root that Dessert runs Intel's camera HAL in (chroot)
    usr/lib/ipu6/libcamhal.so             Intel's HAL adaptor: picks the platform plugin by the IPU's PCI id
    usr/lib/ipu6/libcamhal/plugins/       libcamhal built for ipu6 (Tiger Lake), ipu6ep (Alder/Raptor Lake), ipu6epmtl
                                          (Meteor Lake), from https://github.com/intel/ipu6-camera-hal (Apache-2.0), with
                                          one change: the cross-process camera lock uses Intel's single-process variant
                                          (Android has no SysV IPC) -- see tools/ipu6hal/build_hal_public.sh
    usr/lib/ipu6/*-ipu6*.so.0             Intel's image-processing libraries from https://github.com/intel/ipu6-camera-bins,
                                          unmodified (LICENSE.ipu6-camera-bins)
    etc/camera/<platform>/                Intel's camera configurations and sensor tuning (.aiqb) from ipu6-camera-hal
                                          (Apache-2.0)
    usr/bin/ipu6hal_feeder, ipu6_capture_test   Project Dessert x86 (tools/ipu6hal/)
    lib/, lib64/                          Debian trixie system libraries (system-libraries.txt: package and version of each;
                                          copyright.* their licences; sources at https://snapshot.debian.org/)
  firmware/intel/ipu/*.bin    Intel's IPU6 firmware from ipu6-camera-bins, unmodified (the kernel loads it)
  LICENSE.ipu6-camera-bins, LICENSE.ipu6-camera-hal

Which sensors have tuning: Dessert's boot report (logs/boot-N/camera.txt, "camera sensors") names the laptop's sensors and
whether this pack has Intel's tuning for them on its platform.

Intel's licence for the libraries and firmware allows redistribution in binary form without modification, with the notice
reproduced; it forbids reverse engineering. The full text is in LICENSE.ipu6-camera-bins.
