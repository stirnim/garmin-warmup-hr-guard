import Toybox.Application;
import Toybox.WatchUi;

class WarmupHrGuardApp extends Application.AppBase {

    hidden var _mainView;

    function initialize() {
        AppBase.initialize();
    }

    // onStart() is called on application start up
    function onStart(state) {
    }

    // onStop() is called when your application is exiting
    function onStop(state) {
    }

    //! Return the initial view of your application here
    function getInitialView() {
        _mainView = new WarmupHrGuardView();
        return [ _mainView ];
    }

    // Called when new settings are synced from the Connect IQ app / Garmin Express.
    function onSettingsChanged() {
        if (_mainView != null) {
            _mainView.loadSettings();
        }
        WatchUi.requestUpdate();
    }

}
