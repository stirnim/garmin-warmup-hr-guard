import Toybox.Activity;
import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

// Unit tests, only compiled into test builds (monkeyc --unit-test).
// Run with: monkeydo <prg> <device> -t

(:test)
module WarmupHrGuardTest {

    // Default reference points: 6:30 min/km -> 125 bpm, 4:45 min/km -> 140 bpm.
    // 3.0 m/s = 5:33 min/km: HR limit 133.1 bpm.
    const SLOW_SPEED = 3.0;
    // 4.0 m/s = 4:10 min/km, faster than the fast pace: no check.
    const FAST_SPEED = 4.0;
    // 2.0 m/s = 8:20 min/km, slower than the easy pace: HR limit 125 bpm.
    const EASY_SPEED = 2.0;

    function createViewWithPaces(easyPace as String, fastPace as String) as WarmupHrGuardView {
        Application.Properties.setValue("easyPace", easyPace);
        Application.Properties.setValue("easyHeartRate", 125);
        Application.Properties.setValue("fastPace", fastPace);
        Application.Properties.setValue("fastHeartRate", 140);
        // The tests use a check window of 10 minutes.
        Application.Properties.setValue("windowMinutes", 10);
        var view = new WarmupHrGuardView();
        restoreDefaults();
        return view;
    }

    // The simulator keeps the properties after the tests, so put the
    // defaults from properties.xml back.
    function restoreDefaults() as Void {
        Application.Properties.setValue("windowMinutes", 5);
        Application.Properties.setValue("easyPace", "6:30");
        Application.Properties.setValue("easyHeartRate", 125);
        Application.Properties.setValue("fastPace", "4:45");
        Application.Properties.setValue("fastHeartRate", 140);
        Application.Properties.setValue("alertMode", 1);
        Application.Properties.setValue("repeatIntervalSeconds", 30);
    }

    function createView(fastPace as String) as WarmupHrGuardView {
        return createViewWithPaces("6:30", fastPace);
    }

    function info(timerSeconds, heartRate, speed) as Activity.Info {
        var info = new Activity.Info();
        info.timerState = Activity.TIMER_STATE_ON;
        info.timerTime = timerSeconds * 1000;
        info.currentHeartRate = heartRate;
        info.currentSpeed = speed;
        return info;
    }

    // Runs compute() once per second from startSecond on and returns the
    // value shown in the last second.
    function run(view, startSecond, seconds, heartRate, speed) {
        var value = null;
        for (var i = 0; i < seconds; i++) {
            value = view.compute(info(startSecond + i, heartRate, speed));
        }
        return value;
    }

    (:test)
    function showsCountdownBeforeStart(logger as Logger) as Boolean {
        var view = createView("4:45");
        var stopped = info(0, 170, SLOW_SPEED);
        stopped.timerState = Activity.TIMER_STATE_OFF;
        var value = view.compute(stopped);
        logger.debug(value);
        return value.equals("10:00");
    }

    (:test)
    function alertsAfterFiveSecondsSlowAndHighHr(logger as Logger) as Boolean {
        var view = createView("4:45");
        var afterFour = run(view, 60, 4, 170, SLOW_SPEED);
        var afterFive = view.compute(info(64, 170, SLOW_SPEED));
        logger.debug(afterFour + " / " + afterFive);
        return afterFour.equals("8:57") && afterFive.equals("HR!");
    }

    (:test)
    function singleSpikeDoesNotAlert(logger as Logger) as Boolean {
        var view = createView("4:45");
        run(view, 60, 4, 170, SLOW_SPEED);
        view.compute(info(64, 130, SLOW_SPEED));
        var value = run(view, 65, 4, 170, SLOW_SPEED);
        return !value.equals("HR!");
    }

    (:test)
    function noAlertWhenFastEnough(logger as Logger) as Boolean {
        var view = createView("4:45");
        return !run(view, 60, 10, 170, FAST_SPEED).equals("HR!");
    }

    (:test)
    function hrLimitBetweenReferencePoints(logger as Logger) as Boolean {
        // 5:33 min/km: limit 133.1 bpm.
        var below = run(createView("4:45"), 60, 10, 133, SLOW_SPEED);
        var above = run(createView("4:45"), 60, 10, 134, SLOW_SPEED);
        // Exactly at the fast pace (3.509 m/s = 4:45): limit 140 bpm.
        var atFast = run(createView("4:45"), 60, 10, 140, 1000.0 / 285);
        var aboveFast = run(createView("4:45"), 60, 10, 141, 1000.0 / 286);
        return !below.equals("HR!") && above.equals("HR!")
            && !atFast.equals("HR!") && aboveFast.equals("HR!");
    }

    (:test)
    function hrLimitSlowerThanEasyPace(logger as Logger) as Boolean {
        var below = run(createView("4:45"), 60, 10, 125, EASY_SPEED);
        var above = run(createView("4:45"), 60, 10, 126, EASY_SPEED);
        return !below.equals("HR!") && above.equals("HR!");
    }

    (:test)
    function invalidPaceOrderUsesDefaults(logger as Logger) as Boolean {
        // Easy pace faster than fast pace: both paces use the defaults, so
        // 5:33 min/km has a limit of 133.1 bpm.
        var below = run(createViewWithPaces("4:00", "5:00"), 60, 10, 133, SLOW_SPEED);
        var above = run(createViewWithPaces("4:00", "5:00"), 60, 10, 134, SLOW_SPEED);
        return !below.equals("HR!") && above.equals("HR!");
    }

    (:test)
    function noAlertWithoutHrOrSpeed(logger as Logger) as Boolean {
        var view = createView("4:45");
        var noHr = run(view, 60, 10, null, SLOW_SPEED);
        var zeroHr = run(view, 70, 10, 0, SLOW_SPEED);
        var noSpeed = run(view, 80, 10, 170, null);
        return !noHr.equals("HR!") && !zeroHr.equals("HR!") && !noSpeed.equals("HR!");
    }

    (:test)
    function noAlertWhenStandingStill(logger as Logger) as Boolean {
        var view = createView("4:45");
        var standing = run(view, 60, 10, 170, 0.0);
        var drift = run(view, 70, 10, 170, 0.6);
        return !standing.equals("HR!") && !drift.equals("HR!");
    }

    (:test)
    function noAlertWhilePaused(logger as Logger) as Boolean {
        var view = createView("4:45");
        var value = null;
        for (var i = 0; i < 10; i++) {
            var paused = info(60, 170, SLOW_SPEED);
            paused.timerState = Activity.TIMER_STATE_PAUSED;
            value = view.compute(paused);
        }
        return value.equals("9:00");
    }

    (:test)
    function noValueAfterWindow(logger as Logger) as Boolean {
        var view = createView("4:45");
        var lastSecond = run(view, 595, 6, 170, SLOW_SPEED);
        var after = view.compute(info(601, 170, SLOW_SPEED));
        logger.debug(lastSecond + " / " + after);
        return lastSecond.equals("HR!") && after.equals("--");
    }

    (:test)
    function paceThresholdFromSettings(logger as Logger) as Boolean {
        // 3.0 m/s is faster than a fast pace of 6:00 min/km: no check.
        var slowThreshold = run(createView("6:00"), 60, 10, 170, SLOW_SPEED);
        var dotSeparator = run(createView("6.00"), 60, 10, 170, SLOW_SPEED);
        // Invalid values fall back to 4:45, so 3.0 m/s is checked.
        var invalid = run(createView("abc"), 60, 10, 170, SLOW_SPEED);
        var oneSecondDigit = run(createView("6:0"), 60, 10, 170, SLOW_SPEED);
        var tooSlow = run(createView("20:00"), 60, 10, 170, SLOW_SPEED);
        return !slowThreshold.equals("HR!") && !dotSeparator.equals("HR!")
            && invalid.equals("HR!") && oneSecondDigit.equals("HR!") && tooSlow.equals("HR!");
    }

    (:test)
    function countdownShowsHoursForLongWindows(logger as Logger) as Boolean {
        Application.Properties.setValue("windowMinutes", 90);
        var view = new WarmupHrGuardView();
        var value = view.compute(info(0, null, null));
        restoreDefaults();
        logger.debug(value);
        return value.equals("1:30:00");
    }

    function createViewWithMode(alertMode, repeatIntervalSeconds) as WarmupHrGuardView {
        Application.Properties.setValue("alertMode", alertMode);
        Application.Properties.setValue("repeatIntervalSeconds", repeatIntervalSeconds);
        // createView() puts the defaults back.
        return createView("4:45");
    }

    (:test)
    function onceModeAlertsOnlyOnce(logger as Logger) as Boolean {
        var view = createViewWithMode(0, 30);
        run(view, 60, 60, 170, SLOW_SPEED);
        run(view, 120, 5, 100, SLOW_SPEED);
        var value = run(view, 125, 60, 170, SLOW_SPEED);
        logger.debug(view.lastAlertSeconds());
        return value.equals("HR!") && view.lastAlertSeconds() == 64;
    }

    (:test)
    function repeatModeAlertsAfterInterval(logger as Logger) as Boolean {
        var view = createViewWithMode(1, 30);
        run(view, 60, 34, 170, SLOW_SPEED);
        var beforeInterval = view.lastAlertSeconds();
        view.compute(info(94, 170, SLOW_SPEED));
        logger.debug(beforeInterval + " / " + view.lastAlertSeconds());
        return beforeInterval == 64 && view.lastAlertSeconds() == 94;
    }

    (:test)
    function repeatModeWaitsForIntervalAfterBreak(logger as Logger) as Boolean {
        var view = createViewWithMode(1, 30);
        run(view, 60, 5, 170, SLOW_SPEED);
        // Standing still, then running on with a high heart rate.
        run(view, 65, 5, 170, 0.0);
        run(view, 70, 20, 170, SLOW_SPEED);
        var beforeInterval = view.lastAlertSeconds();
        run(view, 90, 5, 170, SLOW_SPEED);
        logger.debug(beforeInterval + " / " + view.lastAlertSeconds());
        return beforeInterval == 64 && view.lastAlertSeconds() == 94;
    }

    (:test)
    function resetStartsOver(logger as Logger) as Boolean {
        var view = createViewWithMode(0, 30);
        run(view, 60, 5, 170, SLOW_SPEED);
        view.onTimerReset();
        var afterReset = view.lastAlertSeconds();
        run(view, 10, 5, 170, SLOW_SPEED);
        return afterReset == null && view.lastAlertSeconds() == 14;
    }

    (:test)
    function slowingDownAfterFastRunningUsesAveragePace(logger as Logger) as Boolean {
        // 60 s at 4:10 min/km, then 5:33 min/km with a heart rate that is
        // still high. The 60 s average stays faster than 4:45 (no check)
        // for 29 s, then the alert condition needs another 5 s.
        var view = createView("4:45");
        run(view, 60, 60, 170, FAST_SPEED);
        var stillFast = run(view, 120, 30, 170, SLOW_SPEED);
        var slow = run(view, 150, 5, 170, SLOW_SPEED);
        logger.debug(stillFast + " / " + slow);
        return !stillFast.equals("HR!") && slow.equals("HR!");
    }

    (:test)
    function defaultCheckWindowIsFiveMinutes(logger as Logger) as Boolean {
        restoreDefaults();
        var stopped = info(0, null, null);
        stopped.timerState = Activity.TIMER_STATE_OFF;
        var value = new WarmupHrGuardView().compute(stopped);
        logger.debug(value);
        return value.equals("5:00");
    }
}
