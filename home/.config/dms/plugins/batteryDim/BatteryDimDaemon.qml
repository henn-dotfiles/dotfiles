import QtQuick
import Quickshell.Wayland
import qs.Modules.Plugins
import qs.Services

// DMS can turn the screen off when idle, but not dim it. Suspend comes later,
// from the DMS setting batterySuspendTimeout.
PluginComponent {
    id: root

    readonly property int dimAfterSeconds: 600
    readonly property int dimPercent: 10

    readonly property bool shouldDim: idle.isIdle
    property string dimmedDevice: ""
    property real savedPercent: 0

    onShouldDimChanged: shouldDim ? dim() : restore()
    Component.onDestruction: restore()

    function dim() {
        const device = BrightnessService.internalPanelDevice();
        if (!device)
            return;
        const percent = BrightnessService.getDeviceBrightness(device.id);
        if (percent <= dimPercent)
            return;
        savedPercent = percent;
        dimmedDevice = device.id;
        BrightnessService.setBrightness(dimPercent, device.id, true);
    }

    function restore() {
        if (dimmedDevice === "")
            return;
        BrightnessService.setBrightness(savedPercent, dimmedDevice, true);
        dimmedDevice = "";
    }

    IdleMonitor {
        id: idle
        timeout: root.dimAfterSeconds
        respectInhibitors: true
        // Same conditions as the DMS idle timers (IdleService).
        enabled: IdleService.enabled && IdleService.isOnBattery && !SessionService.idleInhibited && !IdleService.externalInhibitActive
    }
}
