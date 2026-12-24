import QtQuick
import Quickshell.Wayland
import qs.Common
import qs.Modules.Plugins
import qs.Services
import qs.DCommon.Widgets

PluginComponent {
    id: root

    // Apps block idle over D-Bus (DMS knows their names) or with a Wayland
    // inhibitor, which labwc does not list. The Wayland kind is found by
    // comparing two idle monitors, one of which ignores inhibitors.
    // shortcut: Wayland blockers have no name and show up only after a few
    // seconds without input; upgrade if labwc gets a protocol that lists them.
    property bool waylandBlocked: false

    readonly property bool dmsBlocked: SessionService.idleInhibited || IdleService.externalInhibitActive
    // The DMS bar held a Wayland inhibitor meanwhile: check again without it.
    onDmsBlockedChanged: {
        waylandBlocked = false;
        settle.restart();
    }

    readonly property var blockers: {
        const list = DMSService.screensaverInhibitors.map(i => ({
                    name: i.appName || "Unknown app",
                    reason: i.reason
                }));
        if (SessionService.idleInhibited)
            list.push({
                name: "Keep awake",
                reason: "Turned on in DMS"
            });
        if (!dmsBlocked && waylandBlocked)
            list.push({
                name: "An open app",
                reason: "Often a video player; labwc does not tell which app"
            });
        return list;
    }
    readonly property bool blocked: blockers.length > 0

    onBlockedChanged: setVisibilityOverride(blocked)
    Component.onCompleted: setVisibilityOverride(blocked)

    IdleMonitor {
        id: anyInput
        timeout: 1
        respectInhibitors: false
        onIsIdleChanged: if (isIdle)
            settle.restart()
    }

    IdleMonitor {
        id: inhibitable
        timeout: 1
        respectInhibitors: true
        onIsIdleChanged: {
            if (isIdle)
                root.waylandBlocked = false;
            else
                settle.restart();
        }
    }

    // Longer than the monitors' timeout, so both had time to turn idle.
    Timer {
        id: settle
        interval: 1500
        onTriggered: if (anyInput.isIdle)
            root.waylandBlocked = !inhibitable.isIdle
    }

    pillIcon: "bedtime_off"
    pillIconColor: Theme.primary

    popoutWidth: 320
    popoutContent: Component {
        PopoutComponent {
            headerText: "Dim and suspend blocked"

            Column {
                x: Theme.spacingS
                width: parent.width - 2 * Theme.spacingS
                spacing: Theme.spacingM

                Repeater {
                    model: root.blockers

                    Column {
                        required property var modelData
                        width: parent.width

                        StyledText {
                            width: parent.width
                            text: modelData.name
                            color: Theme.surfaceText
                            font.pixelSize: Theme.fontSizeMedium
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                        }
                        StyledText {
                            width: parent.width
                            visible: text !== ""
                            text: modelData.reason
                            color: Theme.surfaceVariantText
                            font.pixelSize: Theme.fontSizeSmall
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }
        }
    }
}
