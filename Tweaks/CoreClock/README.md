# CoreClock

A floating panel for SpringBoard on arm64e iPhones with iOS 16 and Dopamine
(roothide): clock and load of every CPU core and of the GPU, chip temperature,
battery, RAM and network. It hooks nothing.

| | |
| --- | --- |
| `Sources/Panel.m`, `CCSampler.m`, `CCDevice.m` | the panel and what it reads |
| `Sources/CCLayout.h`, `CCMath.h` | layout and arithmetic, plain C |
| `Sources/Preferences.m` | the page in Settings (PreferenceLoader) |
| `Sources/Module.m` | the Control Center button (CCSupport) |
| `Sources/CCSettingsTable.m` | the settings both of them show |

Test the plain C: `gcc -std=gnu11 -fsanitize=address,undefined tools/test.c -o /tmp/test -lm && /tmp/test`

Build the package on Linux: `python3 tools/build.py WORK`; the top of that file
says what `WORK` has to hold.
