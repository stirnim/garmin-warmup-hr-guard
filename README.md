# About

Warmup HR Guard - a Garmin [Connect IQ](https://developer.garmin.com/connect-iq/overview/) data field.

# Goal

Warmup HR Guard warns you about implausible heart rates at the start of a run.

Optical heart rate sensors, and chest straps that are still dry or cold, often report far too high values during the first minutes of a run, e.g. 170 bpm on an easy run when the real value is around 110 bpm. If you only notice it after several minutes, the bad values spoil the whole recording (training load, training effect, "tempo" runs that were recovery runs).

A heart rate that is too high for your current pace is a strong hint for such a bad reading. Warmup HR Guard alerts you in that case, so you can stand still for a moment (without pausing the activity) until the heart rate has come down to a plausible value, usually within 20 seconds.

# Behaviour

Within the check window at the start of the activity (default: first 5 minutes), the watch plays an alert tone once and vibrates for 5 seconds when all of the following hold for 5 seconds in a row:

- the activity timer is running,
- you are moving (faster than 1 m/s = 16:40 min/km), but not faster than the fast pace (default 4:45 min/km),
- the heart rate is above the HR limit for your current pace (see below).

Waiting for 5 seconds prevents false alerts from a brief heart rate spike or a short jump in the GPS pace. As you have to be moving, there is no alert while you stand still and watch the heart rate come down. There is no alert without a heart rate (sensor not connected yet) or without a speed (no GPS fix yet).

## HR limit

The HR limit depends on your pace and is given by two reference points, an easy pace with its HR limit and a fast pace with its HR limit (defaults: 6:30 min/km → 125 bpm, 4:45 min/km → 140 bpm):

- slower than the easy pace: the HR limit at easy pace,
- between the two paces: a straight line between the two HR limits,
- faster than the fast pace: no check, as a high heart rate is plausible when you run fast.

![HR limit by pace](./screenshot/hr-limit.svg)

| Pace (min/km) | 7:00 | 6:30 | 6:00 | 5:30 | 5:00 | 4:45 | faster |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HR limit (bpm) | 125 | 125 | 129 | 134 | 138 | 140 | no check |

When you slow down after running fast (e.g. uphill or in a turn), your heart rate needs some time to come down. The HR limit therefore stays at the level of your faster pace for about half a minute, so you get no alert just because your heart rate has not come down yet.

A single fixed heart rate threshold does not work for both easy and faster runs: low enough to catch a bad reading early on an easy run, it gives false alerts at a faster pace. The defaults fit a runner with a rather low heart rate. Set your own reference points: in the first minutes of runs with a clean start, the heart rate should stay below the line, with some margin, while a bad reading should cross it as early as possible.

The [HR limit calculator](https://stirnim.github.io/garmin-warmup-hr-guard/) ([docs/index.html](./docs/index.html)) helps you to choose the reference points: it shows the line for your settings, suggests a starting point from your threshold pace and threshold HR, and replays the alerts on FIT files of your own runs (read in the browser only, nothing is uploaded).

## Check window and alerts

The check window is measured in timer time: pauses and auto pause do not count. Laps do not restart it.

Alert modes:

- **Once per activity**: only the first alert fires, nothing afterwards.
- **Repeat within the check window** (default): while the condition holds, the alert repeats every 30 seconds (repeat interval, again in timer time). After a break (e.g. you stood still), the next alert also waits until the repeat interval since the last alert has passed.

The data field shows:

| Value | Meaning |
| --- | --- |
| `3:32` | Remaining time of the check window (`h:mm:ss` from one hour on) |
| `HR!` | The alert condition holds: heart rate implausibly high for your pace |
| `--` | The check window is over |

The screenshots below show the data field in the "4 Fields" layout in the simulator for the Garmin Forerunner 965, during the check window and while the alert condition holds:

![Check window](./screenshot/warmup.png) ![Alert](./screenshot/hr.png)

The tone and the vibration are only used if the device supports them and alert tones / vibration are enabled in the watch settings. Everything starts over when the activity is saved or discarded.

# Settings

The alert can be configured in the Connect IQ app or Garmin Express:

| Setting | Default | Description |
| --- | --- | --- |
| Check window (min) | 5 | Length of the check window from the start of the activity, 1 to 999 minutes |
| Easy pace (min/km) | 6:30 | Easy reference pace. Slower paces use the HR limit at easy pace. |
| HR limit at easy pace (bpm) | 125 | Alert when the heart rate is above this value at the easy pace or slower |
| Fast pace (min/km) | 4:45 | Fast reference pace. No check at faster paces. |
| HR limit at fast pace (bpm) | 140 | Alert when the heart rate is above this value at the fast pace. Between the two paces, the limit is interpolated. |
| Alert mode | Repeat within the check window | Once per activity, or repeat within the check window |
| Repeat interval (s) | 30 | Minimum time between alerts in repeat mode, 10 to 900 seconds, at least the vibration duration |
| Vibration | on | Vibrate when the alert starts |
| Vibration duration (s) | 5 | How long the watch vibrates (one pulse per second) |
| Alert tone (once at start) | on | Play a single tone when the alert starts |

Paces use the format `m:ss` (or `m.ss`, or `m` for whole minutes), 2:00 to 15:00, and are always in min/km, also if the watch is set to statute units. An invalid pace uses the default. If the easy pace is not slower than the fast pace, both paces use the defaults.

Note: settings can only be changed for apps installed from the Connect IQ store (including beta apps). Side loaded apps use the defaults.

# Implementation

This app implements a [SimpleDataField](https://developer.garmin.com/connect-iq/api-docs/Toybox/WatchUi/SimpleDataField.html). The layout and font size of the data field is handled automatically by Garmin. It reads `timerState`, `timerTime`, `currentHeartRate` and `currentSpeed` from [Activity.Info](https://developer.garmin.com/connect-iq/api-docs/Toybox/Activity/Info.html) and does not write anything to the FIT file.

The HR limit is calculated from the faster of two paces: the current pace and the average pace of the last 60 seconds. Right after you slow down, the average is still faster than your current pace, so the limit stays higher. It takes roughly half the averaging time (about 30 seconds) until the average has caught up with your slower pace. At a steady pace both are the same.

Debug builds write one CSV line per second (time, timer state, timer time, heart rate, speed, internal state) using `System.println`. On a watch with a side loaded debug build, create an empty file `GARMIN/APPS/LOGS/WarmupHrGuard.TXT` to capture it. Release builds (`monkeyc -r`) leave the logging out.

The HR limit calculator in `docs/index.html` is a single page without dependencies. It uses the same alert logic as the data field, replayed once per second of timer time on the FIT records, and can be served with GitHub Pages (Settings → Pages → branch `main`, folder `/docs`).

Unit tests live in `source/WarmupHrGuardTest.mc`. Build with `monkeyc --unit-test` and run them in the simulator with `monkeydo <prg> <device> -t`.

# Installation

## Side Loading

You can build it for your watch yourself and install it using [App Side Loading](https://developer.garmin.com/connect-iq/programmers-guide/getting-started). Copy the compiled binary to the USB mounted Garmin watch into the directory `GARMIN/Apps`. On macOS you can use [OpenMTP](https://openmtp.ganeshrvel.com/), as macOS lacks good MTP (Media Transfer Protocol) support.

Or use the latest pre-built [binary](./build/WarmupHrGuard.prg) for Garmin Forerunner 965.

# Version History

- 2026-12-13, Initial version (0.0.0)
