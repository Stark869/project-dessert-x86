# Notice

`60-keyboard.hwdb` is systemd's keyboard hardware database, unchanged from systemd v262.1 (`hwdb.d/60-keyboard.hwdb`,
https://github.com/systemd/systemd), licensed under the GNU Lesser General Public License 2.1 or later (`LGPL-2.1.txt`).
It is a data file that `installer/bin/dessert-pctool keymap` reads at boot; nothing of systemd is linked into our code.

`60-sensor.hwdb` is the same for motion sensors: how the accelerometer of a tablet or handheld is turned against its screen
(`hwdb.d/60-sensor.hwdb` of the same release, unchanged, same licence). `sensor_vendor_overlay.sh` reads it at boot.

To update one, copy the file of a newer systemd release over it, unchanged, and change the version above.
