import Toybox.Activity;
import Toybox.Application;
import Toybox.Attention;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// Warns about implausible heart rates at the start of a run. Optical heart
// rate sensors (and chest straps that are still dry or cold) often report far
// too high values during the first minutes. A heart rate that is too high
// for the current pace is a strong hint for such a bad reading. When you
// notice it early, you can stand still for a moment (without pausing the
// activity) until the sensor has caught up.
//
// The heart rate limit depends on the pace. It is given by two reference
// points, an easy pace with its HR limit and a fast pace with its HR limit:
//   - slower than the easy pace: the easy HR limit,
//   - between the two paces: linear between the two HR limits,
//   - faster than the fast pace: no check (a high heart rate is plausible).
//
// The data field alerts (tone and vibration) when, within the check window at
// the start of the activity, all of the following hold for
// TRIGGER_CONFIRM_SECONDS in a row:
//   - the activity timer is running,
//   - you are moving, but not faster than the fast pace,
//   - the heart rate is above the HR limit for the current pace.
//
// The heart rate lags behind your effort: when you slow down after running
// fast (a hill, a turn), it stays high for a while. So the HR limit uses the
// faster of the current pace and the average pace of the last
// PACE_AVERAGE_SECONDS.
//
// The check window is measured in timer time, so pauses and auto pause do not
// count. Neither does the repeat interval between alerts.
//
// The data field shows the remaining time of the check window, "HR!" while
// the alert condition holds and "--" once the check window is over.
//
// The alert behaviour is configured in the Connect IQ app / Garmin Express,
// see resources/settings/. The defaults live in properties.xml.
class WarmupHrGuardView extends WatchUi.SimpleDataField {

    // Length of each vibration pulse (milliseconds). One pulse per second.
    const VIBRATION_PULSE_MILLISECONDS = 500;

    // The alert condition has to hold this many seconds in a row before the
    // alert fires. Filters single heart rate spikes and GPS pace jitter.
    const TRIGGER_CONFIRM_SECONDS = 5;
    // Below this speed (m/s, = 16:40 min/km) you count as standing still: no
    // alert, so that you can stand and watch the heart rate come down. Also
    // filters GPS drift while standing.
    const MIN_MOVING_SPEED = 1.0;
    // The HR limit uses the faster of the current pace and the average pace
    // over this many seconds of timer time, see heartRateLimit().
    const PACE_AVERAGE_SECONDS = 60;

    // Allowed reference paces (seconds per km), 2:00 to 15:00.
    const MIN_PACE_SECONDS = 120;
    const MAX_PACE_SECONDS = 900;
    // Default reference points: 6:30 min/km -> 125 bpm, 4:45 min/km -> 140 bpm.
    const DEFAULT_EASY_PACE_SECONDS = 390;
    const DEFAULT_EASY_HEART_RATE = 125;
    const DEFAULT_FAST_PACE_SECONDS = 285;
    const DEFAULT_FAST_HEART_RATE = 140;

    const ALERT_MODE_ONCE = 0;
    const ALERT_MODE_REPEAT = 1;

    const NO_VALUE = "--";

    // Settings, see loadSettings().
    // Length of the check window (minutes of timer time).
    hidden var _windowMinutes = 5;
    // Reference points of the HR limit: pace (seconds per km) and HR limit
    // (bpm) at that pace. The easy pace is slower than the fast pace.
    hidden var _easyPaceSeconds = DEFAULT_EASY_PACE_SECONDS;
    hidden var _easyHeartRate = DEFAULT_EASY_HEART_RATE;
    hidden var _fastPaceSeconds = DEFAULT_FAST_PACE_SECONDS;
    hidden var _fastHeartRate = DEFAULT_FAST_HEART_RATE;
    hidden var _alertMode = ALERT_MODE_REPEAT;
    // Minimum time between alerts in repeat mode (seconds of timer time).
    hidden var _repeatIntervalSeconds = 30;
    // How long the alert vibrates (one pulse per second).
    hidden var _vibrationDurationSeconds = 5;
    hidden var _isVibrationEnabled = true;
    // Single tone when the alert starts.
    hidden var _isToneEnabled = true;

    hidden var _alertText = "HR!";

    // How many seconds in a row the alert condition has held, capped at
    // TRIGGER_CONFIRM_SECONDS.
    hidden var _triggerSeconds = 0;
    // Timer time (ms) of the last alert, null if there was none yet.
    hidden var _lastAlertTimerMs = null;
    hidden var _alertSecondsRemaining = 0;
    // Speeds (m/s) of the last PACE_AVERAGE_SECONDS while the check runs, as
    // ring buffer. A missing speed counts as 0.
    hidden var _speeds as Array<Float> = new Array<Float>[PACE_AVERAGE_SECONDS];
    hidden var _speedCount = 0;
    hidden var _speedIndex = 0;
    hidden var _speedSum = 0.0;
    hidden var _canVibrate = false;
    hidden var _canPlayTone = false;
    hidden var _vibrationPulse = null;

    function initialize() {
        SimpleDataField.initialize();

        label = WatchUi.loadResource(Rez.Strings.label);
        _alertText = WatchUi.loadResource(Rez.Strings.alertText);

        _canPlayTone = (Attention has :playTone);
        _canVibrate = (Attention has :vibrate);
        if (_canVibrate) {
            _vibrationPulse = [ new Attention.VibeProfile(100, VIBRATION_PULSE_MILLISECONDS) ];
        }

        loadSettings();
    }

    // Called on start and from WarmupHrGuardApp.onSettingsChanged() when new
    // settings are synced from the phone.
    function loadSettings() as Void {
        _windowMinutes            = clamp(readNumberSetting("windowMinutes", 5), 1, 999);
        _easyHeartRate            = clamp(readNumberSetting("easyHeartRate", DEFAULT_EASY_HEART_RATE), 40, 250);
        _fastHeartRate            = clamp(readNumberSetting("fastHeartRate", DEFAULT_FAST_HEART_RATE), 40, 250);
        _alertMode                = readNumberSetting("alertMode", ALERT_MODE_REPEAT);
        _vibrationDurationSeconds = clamp(readNumberSetting("vibrationDurationSeconds", 5), 1, 30);
        _isVibrationEnabled       = readBooleanSetting("vibrationEnabled", true);
        _isToneEnabled            = readBooleanSetting("toneEnabled", true);

        // The next alert must not start while the previous one still vibrates.
        _repeatIntervalSeconds = clamp(readNumberSetting("repeatIntervalSeconds", 30), 10, 900);
        if (_repeatIntervalSeconds < _vibrationDurationSeconds) {
            _repeatIntervalSeconds = _vibrationDurationSeconds;
        }

        // Invalid paces use the default. If the easy pace is not slower than
        // the fast pace, both paces use the defaults.
        var easyPaceSeconds = parsePaceSeconds(Application.Properties.getValue("easyPace"));
        var fastPaceSeconds = parsePaceSeconds(Application.Properties.getValue("fastPace"));
        _easyPaceSeconds = (easyPaceSeconds != null) ? easyPaceSeconds : DEFAULT_EASY_PACE_SECONDS;
        _fastPaceSeconds = (fastPaceSeconds != null) ? fastPaceSeconds : DEFAULT_FAST_PACE_SECONDS;
        if (_easyPaceSeconds <= _fastPaceSeconds) {
            _easyPaceSeconds = DEFAULT_EASY_PACE_SECONDS;
            _fastPaceSeconds = DEFAULT_FAST_PACE_SECONDS;
        }
    }

    // Called when the activity is reset (saved or discarded), in case the
    // data field is reused for the next activity.
    function onTimerReset() as Void {
        _triggerSeconds = 0;
        _lastAlertTimerMs = null;
        _alertSecondsRemaining = 0;
        _speedCount = 0;
        _speedIndex = 0;
        _speedSum = 0.0;
    }

    // Called by the watch about once per second.
    function compute(info as Activity.Info) {
        var isTimerRunning = (info.timerState == Activity.TIMER_STATE_ON);
        // Timer time excludes pauses and auto pause.
        var timerMs = (info.timerTime != null) ? info.timerTime : 0;
        var windowMs = _windowMinutes * 60000;
        var isInWindow = (timerMs <= windowMs);

        updateAlert(isTimerRunning && isInWindow, timerMs, info.currentHeartRate, info.currentSpeed);

        log(info, timerMs);

        if (!isInWindow) {
            return NO_VALUE;
        }
        if (isTriggered()) {
            return _alertText;
        }
        return formatDuration((windowMs - timerMs + 999) / 1000);
    }

    hidden function updateAlert(isActive, timerMs, heartRate, speed) as Void {
        if (!isActive) {
            // Paused, not started or check window over: stop any running
            // alert and start over with the trigger condition.
            _triggerSeconds = 0;
            _alertSecondsRemaining = 0;
            return;
        }

        addSpeed(speed);
        if (isHeartRateTooHigh(heartRate, speed)) {
            if (_triggerSeconds < TRIGGER_CONFIRM_SECONDS) {
                _triggerSeconds++;
            }
        } else {
            _triggerSeconds = 0;
        }

        if (isTriggered() && canAlert(timerMs)) {
            _lastAlertTimerMs = timerMs;
            _alertSecondsRemaining = _vibrationDurationSeconds;
            playTone();
        }

        if (_alertSecondsRemaining > 0) {
            _alertSecondsRemaining--;
            vibrate();
        }
    }

    // No heart rate (sensor not connected yet) means no alert.
    hidden function isHeartRateTooHigh(heartRate, speed) as Boolean {
        if (heartRate == null || heartRate <= 0) {
            return false;
        }
        var limit = heartRateLimit(speed);
        return limit != null && heartRate > limit;
    }

    // HR limit (bpm) for the given speed (m/s), see the reference points at
    // the top. Uses the faster of the current speed and the average speed of
    // the last PACE_AVERAGE_SECONDS. Null when there is no check: no speed
    // (e.g. no GPS fix yet), standing still or faster than the fast pace.
    hidden function heartRateLimit(speed) {
        if (speed == null || speed < MIN_MOVING_SPEED) {
            return null;
        }
        var averageSpeed = (_speedCount > 0) ? _speedSum / _speedCount : 0.0;
        var paceSeconds = 1000.0 / ((averageSpeed > speed) ? averageSpeed : speed);
        if (paceSeconds < _fastPaceSeconds) {
            return null;
        }
        if (paceSeconds >= _easyPaceSeconds) {
            return _easyHeartRate;
        }
        return _fastHeartRate + (paceSeconds - _fastPaceSeconds)
            * (_easyHeartRate - _fastHeartRate) / (_easyPaceSeconds - _fastPaceSeconds);
    }

    // Adds the current speed to the ring buffer for the average speed.
    hidden function addSpeed(speed) as Void {
        var value = (speed != null && speed > 0) ? speed.toFloat() : 0.0;
        if (_speedCount == PACE_AVERAGE_SECONDS) {
            _speedSum -= _speeds[_speedIndex];
        } else {
            _speedCount++;
        }
        _speeds[_speedIndex] = value;
        _speedSum += value;
        _speedIndex = (_speedIndex + 1) % PACE_AVERAGE_SECONDS;
    }

    hidden function isTriggered() as Boolean {
        return _triggerSeconds >= TRIGGER_CONFIRM_SECONDS;
    }

    hidden function canAlert(timerMs) as Boolean {
        if (_lastAlertTimerMs == null) {
            return true;
        }
        if (_alertMode != ALERT_MODE_REPEAT) {
            return false;
        }
        return timerMs - _lastAlertTimerMs >= _repeatIntervalSeconds * 1000;
    }

    // Played once when the alert starts.
    hidden function playTone() as Void {
        if (_isToneEnabled && _canPlayTone && System.getDeviceSettings().tonesOn) {
            Attention.playTone(Attention.TONE_ALERT_HI);
        }
    }

    hidden function vibrate() as Void {
        if (_isVibrationEnabled && _canVibrate && System.getDeviceSettings().vibrateOn) {
            Attention.vibrate(_vibrationPulse);
        }
    }

    // Formats seconds as m:ss, or h:mm:ss from one hour on.
    hidden function formatDuration(totalSeconds) as String {
        var hours = totalSeconds / 3600;
        var minutes = (totalSeconds / 60) % 60;
        var seconds = totalSeconds % 60;
        if (hours > 0) {
            return Lang.format("$1$:$2$:$3$", [hours, minutes.format("%02d"), seconds.format("%02d")]);
        }
        return Lang.format("$1$:$2$", [minutes, seconds.format("%02d")]);
    }

    // Parses a pace like "4:45" (or "4.45", or "5" for whole minutes) to
    // seconds per km. Returns null for anything else and for paces outside
    // MIN_PACE_SECONDS..MAX_PACE_SECONDS.
    hidden function parsePaceSeconds(text) {
        if (!(text instanceof String)) {
            return null;
        }
        var minutes = 0;
        var seconds = 0;
        var minuteDigits = 0;
        var secondDigits = 0;
        var hasSeparator = false;
        var chars = text.toCharArray();
        for (var i = 0; i < chars.size(); i++) {
            var c = chars[i];
            if (c == ' ') {
                continue;
            }
            if (c == ':' || c == '.') {
                if (hasSeparator || minuteDigits == 0) {
                    return null;
                }
                hasSeparator = true;
                continue;
            }
            if (c < '0' || c > '9') {
                return null;
            }
            var digit = c.toNumber() - '0'.toNumber();
            if (hasSeparator) {
                seconds = seconds * 10 + digit;
                secondDigits++;
            } else {
                minutes = minutes * 10 + digit;
                minuteDigits++;
            }
        }
        if (minuteDigits == 0 || minuteDigits > 2) {
            return null;
        }
        // Seconds need two digits, so "4.5" is not mistaken for 4:30.
        if (hasSeparator && (secondDigits != 2 || seconds > 59)) {
            return null;
        }
        var paceSeconds = minutes * 60 + seconds;
        if (paceSeconds < MIN_PACE_SECONDS || paceSeconds > MAX_PACE_SECONDS) {
            return null;
        }
        return paceSeconds;
    }

    // Debug builds only: writes one CSV line per second. On the watch, the
    // output goes to GARMIN/APPS/LOGS/WarmupHrGuard.TXT if that file exists
    // (create an empty file to enable it). Columns: time, timerState,
    // timerTime (s), heartRate (bpm), speed (m/s), triggerSeconds,
    // lastAlert (timer s), alertSecondsRemaining.
    (:debug)
    hidden function log(info as Activity.Info, timerMs) as Void {
        var time = System.getClockTime();
        System.println(Lang.format("$1$:$2$:$3$,$4$,$5$,$6$,$7$,$8$,$9$,$10$", [
            time.hour.format("%02d"), time.min.format("%02d"), time.sec.format("%02d"),
            info.timerState,
            timerMs / 1000,
            info.currentHeartRate,
            (info.currentSpeed == null) ? "" : info.currentSpeed.format("%.2f"),
            _triggerSeconds,
            (_lastAlertTimerMs == null) ? "" : _lastAlertTimerMs / 1000,
            _alertSecondsRemaining
        ]));
    }

    // For unit tests: timer time (s) of the last alert, null if none.
    (:debug)
    function lastAlertSeconds() {
        return (_lastAlertTimerMs == null) ? null : _lastAlertTimerMs / 1000;
    }

    (:release)
    hidden function log(info as Activity.Info, timerMs) as Void {
    }

    hidden function clamp(value as Number, minValue as Number, maxValue as Number) as Number {
        if (value < minValue) {
            return minValue;
        }
        if (value > maxValue) {
            return maxValue;
        }
        return value;
    }

    // Settings can be missing or of an unexpected type (e.g. after an app
    // update), so fall back to the default in that case.
    hidden function readNumberSetting(key as String, defaultValue as Number) as Number {
        var value = Application.Properties.getValue(key);
        if (value instanceof Number) {
            return value;
        }
        if (value instanceof Float || value instanceof Double || value instanceof Long) {
            return value.toNumber();
        }
        return defaultValue;
    }

    hidden function readBooleanSetting(key as String, defaultValue as Boolean) as Boolean {
        var value = Application.Properties.getValue(key);
        if (value instanceof Boolean) {
            return value;
        }
        return defaultValue;
    }
}
