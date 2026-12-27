# Temperature service

`usb/dessert_thermal_hal` tells Android how warm the laptop is: `android.hardware.thermal.IThermal/default`, version 3. Google's own
service looks for the sensors of Google's laptops and finds none on a PC. This one is on unless `THERMAL_HAL=0` is set in
`usb/dessert.cfg`. It is written from Android's public interface files and the kernel's documentation of `/sys/class/thermal`; nothing in
it comes from Google's program. It only reports. The processor and the firmware protect themselves.

| File | What |
|---|---|
| `sensors.h`, `sensors.cpp` | finds the sensors and fans, reads them, and decides how serious a temperature is; no Android code |
| `sensors_test.cpp`, `test.sh` | their test on any PC, with made-up folders in place of `/sys` |
| `thermal_hal.cpp` | the service: answers Android, and tells it about changes while somebody listens |
| `binder_platform.h` | three functions of Android's binder library that the NDK does not declare |
| `aidl/` | Android's interface files (Apache-2.0, unchanged) |
| `build.sh` | builds it with the NDK and `aidl` of an Android SDK (`sdkmanager` installs both) |
| `qemu_test.py`, `test_client.cpp`, `test_props.c` | a virtual machine with this service and Google's real `servicemanager` (needs `lapis/parts`) |

`usb/hook.sh` starts it and keeps Google's from starting (`dessert_thermal_hal_select`, `dessert_thermal_hal_hide_google`; test:
`tools/test_thermal_hal_hook.sh`).

On a laptop: `logs/boot-N/stage0-dmesg.txt` says `open dessert_thermal_hal selected`, logcat has the sensors it found under the tag
`dessert-thermal-hal`, and `dumpsys thermalservice` shows the temperatures.
