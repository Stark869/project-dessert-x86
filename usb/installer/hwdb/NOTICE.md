# Notice

`60-keyboard.hwdb` is systemd's keyboard hardware database, unchanged from systemd v262.1 (`hwdb.d/60-keyboard.hwdb`,
https://github.com/systemd/systemd), licensed under the GNU Lesser General Public License 2.1 or later (`LGPL-2.1.txt`).
It is a data file that `installer/bin/dessert-pctool keymap` reads at boot; nothing of systemd is linked into our code.

To update it, copy the file of a newer systemd release over it, unchanged, and change the version above.
