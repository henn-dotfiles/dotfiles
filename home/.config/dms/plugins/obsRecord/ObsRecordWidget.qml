import QtQuick
import Quickshell.Io
import qs.Common
import qs.Modules.Plugins
import qs.DCommon.Widgets

PluginComponent {
    id: root

    // One of: off, recording, paused. Comes from obs-record.py.
    property string recState: "off"

    pillClickAction: () => helper.write(recState === "off" ? "start\n" : "toggle\n")
    pillRightClickAction: () => helper.write("stop\n")

    Process {
        id: helper
        command: ["python3", Qt.resolvedUrl("obs-record.py").toString().replace("file://", "")]
        running: true
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => root.recState = line.trim()
        }
        onExited: {
            root.recState = "off";
            restart.start();
        }
    }

    Timer {
        id: restart
        interval: 5000
        onTriggered: helper.running = true
    }

    horizontalBarPill: Component {
        DIcon {
            name: root.recState === "off" ? "fiber_manual_record" : root.recState === "paused" ? "play_arrow" : "pause"
            size: root.iconSize
            color: root.recState === "recording" ? Theme.error : Theme.widgetIconColor
        }
    }

    verticalBarPill: horizontalBarPill
}
