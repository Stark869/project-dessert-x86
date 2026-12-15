#!/bin/sh
# Build the public IPU6 camera pack's root inside dessert-ipu6hal (tools/ipu6hal/build_public_pack.sh runs it).
# Intel's parts only: libcamhal for Tiger Lake (ipu6), Alder/Raptor Lake (ipu6ep) and Meteor Lake (ipu6epmtl) as plugins
# behind Intel's HAL adaptor (libcamhal.so picks the plugin by the IPU's PCI id), Intel's closed libraries for the three
# (unmodified, their LICENSE kept), Intel's own camera configs and tuning (config/linux/<platform>, Apache-2.0), our
# feeder and capture test, and the Debian system libraries they need (with their copyright files and versions).
# No Windows driver file, nothing from a laptop.
# Mounts: /src = build/intel (ipu6-camera-hal), /bins = a full export of ipu6-camera-bins, /out = build/intel/out-public,
# /tool = tools/ipu6hal, /kernel = kernel (for the feeder's headers). Writes /out/root.tgz.
set -eu
B=/bins
# Intel's libraries where their .pc files say (prefix=/usr): this container is thrown away.
cp -a $B/lib/*.so.* $B/lib/*.a /usr/lib/
for l in /usr/lib/lib*-ipu6*.so.0; do ln -sf "$(basename "$l")" "${l%.0}"; done
mkdir -p /usr/lib/pkgconfig && cp $B/lib/pkgconfig/*.pc /usr/lib/pkgconfig/
cp -a $B/include/* /usr/include/
rm -rf /out/build /out/hal-src /out/stage && cp -a /src/ipu6-camera-hal /out/hal-src && mkdir -p /out/build && cd /out/build
# Same patch as build_hal.sh: Android's kernel has no SysV IPC and no /dev/shm, so use Intel's single-process camera lock.
S=/out/hal-src/src/iutils
grep -q '^#ifndef HAVE_ANDROID_OS$' $S/CameraShm.h && grep -q '^#ifdef HAVE_ANDROID_OS$' $S/CameraShm.h
sed -i -e 's/^#ifndef HAVE_ANDROID_OS$/#if !defined(HAVE_ANDROID_OS) \&\& !defined(DESSERT_NO_CAMERA_SHM)/' \
	-e 's/^#ifdef HAVE_ANDROID_OS$/#if defined(HAVE_ANDROID_OS) || defined(DESSERT_NO_CAMERA_SHM)/' $S/CameraShm.h
{ echo '#ifndef DESSERT_NO_CAMERA_SHM'; cat $S/CameraShm.cpp; echo '#endif  // DESSERT_NO_CAMERA_SHM'; } > $S/CameraShm.cpp.new
mv $S/CameraShm.cpp.new $S/CameraShm.cpp
# lib/ipu6 like the 7320 pack (ipu6hal-camera.sh runs the feeder with LD_LIBRARY_PATH=/usr/lib/ipu6); the adaptor loads
# /usr/lib/ipu6/libcamhal/plugins/<platform>.so and each plugin reads /etc/camera/<platform>/ (CAMERA_CFG_PATH overrides).
cmake -DCMAKE_CXX_FLAGS=-DDESSERT_NO_CAMERA_SHM -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR=lib/ipu6 \
	-DBUILD_CAMHAL_ADAPTOR=ON -DBUILD_CAMHAL_PLUGIN=ON -DIPU_VERSIONS="ipu6;ipu6ep;ipu6epmtl" -DUSE_PG_LITE_PIPE=ON \
	/out/hal-src > /out/cmake.log 2>&1 || { tail -30 /out/cmake.log; exit 1; }
make -j"${JOBS:-8}" > /out/make.log 2>&1 || { grep -E "error|Error" /out/make.log | head -30; exit 1; }
make install DESTDIR=/out/stage > /out/install.log 2>&1
# The feeder and the capture test against the adaptor's libcamhal.so (same API as a single-platform build).
I=/out/stage/usr/include/libcamhal
F="-O2 -Wall -I/kernel -I$I/api -I$I/utils -I$I/linux"
g++ $F -o /out/ipu6hal_feeder /tool/ipu6hal_feeder.cpp -L/out/stage/usr/lib/ipu6 -lcamhal -Wl,--allow-shlib-undefined
g++ $F -o /out/ipu6_capture_test /tool/ipu6_capture_test.cpp -L/out/stage/usr/lib/ipu6 -lcamhal -Wl,--allow-shlib-undefined
# The root.
R=/out/root; rm -rf $R
mkdir -p $R/usr/bin $R/usr/lib/ipu6 $R/lib/x86_64-linux-gnu $R/lib64 $R/etc/camera $R/dev $R/proc $R/sys $R/tmp \
	$R/run/camera $R/var/cache/camera $R/out $R/usr/share/doc/dessert-ipu6-pack
cp /out/ipu6hal_feeder /out/ipu6_capture_test $R/usr/bin/
cp -a /out/stage/usr/lib/ipu6/. $R/usr/lib/ipu6/
rm -rf $R/usr/lib/ipu6/pkgconfig $R/usr/lib/ipu6/libcamhal/plugins/*.a
cp $B/lib/*-ipu6.so.0 $B/lib/*-ipu6ep.so.0 $B/lib/*-ipu6epmtl.so.0 $R/usr/lib/ipu6/
cp -a /out/stage/etc/camera/. $R/etc/camera/
export LD_LIBRARY_PATH=$R/usr/lib/ipu6:$R/usr/lib/ipu6/libcamhal/plugins
SYS=$R/usr/share/doc/dessert-ipu6-pack/system-libraries.txt; : > $SYS.list
for f in $R/usr/bin/* $R/usr/lib/ipu6/*.so* $R/usr/lib/ipu6/libcamhal/plugins/*.so; do ldd "$f"; done 2>/dev/null |
	awk '$2 == "=>" && $3 ~ /^\// { print $3 } $1 ~ /^\/lib64\// { print $1 }' | sort -u |
	while read -r l; do
		case "$l" in $R/*) continue;; esac
		case "$l" in /lib64/*) cp -L "$l" $R/lib64/ ;; *) cp -L "$l" $R/lib/x86_64-linux-gnu/ ;; esac
		echo "$l" >> $SYS.list
	done
if for f in $R/usr/bin/* $R/usr/lib/ipu6/*.so* $R/usr/lib/ipu6/libcamhal/plugins/*.so; do ldd "$f"; done 2>&1 | grep "not found"; then
	echo "unresolved libraries" >&2; exit 1
fi
# Licences: Intel's (libraries: redistribution unmodified with the notice; HAL and configs: Apache-2.0) and, for each
# Debian library, its package, version and copyright file (their sources: https://snapshot.debian.org/package/NAME/VERSION/).
D=$R/usr/share/doc/dessert-ipu6-pack
cp $B/LICENSE $D/LICENSE.ipu6-camera-bins
cp /src/ipu6-camera-hal/LICENSE $D/LICENSE.ipu6-camera-hal
{ echo "Debian trixie packages the libraries in this root come from (package version: files):"
  while read -r l; do p=$(dpkg -S "$(readlink -f "$l")" 2>/dev/null | head -n 1 | cut -d: -f1) || p=; [ -n "$p" ] || p=$(dpkg -S "$l" 2>/dev/null | head -n 1 | cut -d: -f1)
    echo "$p $(dpkg-query -W -f '${Version}' "$p" 2>/dev/null): $l"; done < $SYS.list | sort
} > $SYS
rm $SYS.list
for p in $(awk -F'[ :]' 'NR > 1 { print $1 }' $SYS | sort -u); do
	[ -f /usr/share/doc/$p/copyright ] && cp /usr/share/doc/$p/copyright $D/copyright.$p
done
cp /tool/PUBLIC_PACK_README.txt $D/README.txt
echo "/usr/lib/ipu6" > $R/etc/ld.so.conf
printf 'root:x:0:0:root:/:/bin/sh\n' > $R/etc/passwd
cd / && tar -czf /out/root.tgz --owner=0 --group=0 -C $R .
du -sh $R; ls -la /out/root.tgz; ls $R/usr/lib/ipu6/libcamhal/plugins $R/etc/camera
