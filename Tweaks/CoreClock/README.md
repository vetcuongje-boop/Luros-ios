# CoreClock

A floating panel for SpringBoard on arm64e iPhones with iOS 16 and Dopamine
(roothide): clock and load of every CPU core and of the GPU, chip temperature,
battery, RAM and network. Its performance mode holds the CPU at a clock and
apps at 30 fps to save the battery, keeps iOS from slowing it down in a game, or forces every core to a
high clock.

| | |
| --- | --- |
| `Sources/Panel.m`, `CCSampler.m`, `CCDevice.m` | the panel and what it reads |
| `Sources/CCLayout.h`, `CCMath.h` | layout and arithmetic, plain C |
| `Sources/Power.m`, `CCPower.h` | the performance mode, inside `thermalmonitord` |
| `Sources/CCForce.m`, `CCHeat.m` | force mode, inside SpringBoard; the check for heat |
| `Sources/CCGovernor.m` | saver mode: measures the clock and moves the limit until it fits |
| `Sources/CCCheck.m`, `CCTimed.h` | measures the clock with timed loops, to check what iOS says |
| `Sources/FPS.m` | 30 fps, inside installed apps |
| `Sources/Preferences.m` | the page in Settings (PreferenceLoader) |
| `Sources/Module.m` | the Control Center button (CCSupport) |
| `Sources/CCSettingsTable.m` | the settings both of them show |

Test the plain C: `gcc -std=gnu11 -fsanitize=address,undefined tools/test.c -o /tmp/test -lm && /tmp/test`

Build the package on Linux: `python3 tools/build.py WORK`; the top of that file
says what `WORK` has to hold.

## Performance mode

`thermalmonitord` keeps a list of ceilings and a list of floors for the power
of the CPU, in percent. `Power.m` takes a free place in both, so
iOS's own limits go on working. It hooks one method, `-updateCPU` of
`MitigationController`, to find that object. SpringBoard publishes the mode as
the state of a notification; `thermalmonitord` answers the same way.

The percent is of power, not of MHz. After installing, `thermalmonitord` has to
start again (userspace reboot).

iOS has no call that sets a clock. Force mode keeps one empty loop running for
each core, at a priority below that of apps.
