import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import qs.Common
import qs.Modules.Plugins
import qs.Services

// Windows 11 style snap layouts for labwc (henn fork):
// - `dms ipc call windowSnap toggle` (Super+Z) shows the layouts for the
//   focused window; click a zone, or type layout number then zone number.
// - Holding a dragged window at the top center of a screen slides the
//   layouts in; releasing it on a zone snaps it there.
// Windows are tiled through labwc "@snap:x,y,w,h" regions. Afterwards Snap
// Assist offers the other windows on that screen for the empty zones.
PluginComponent {
    id: root

    // Zones are [x, y, width, height] in percent of the usable area
    readonly property var layouts: [
        [[0, 0, 50, 100], [50, 0, 50, 100]],
        [[0, 0, 67, 100], [67, 0, 33, 100]],
        [[0, 0, 33, 100], [33, 0, 34, 100], [67, 0, 33, 100]],
        [[0, 0, 50, 100], [50, 0, 50, 50], [50, 50, 50, 50]],
        [[0, 0, 50, 50], [50, 0, 50, 50], [0, 50, 50, 50], [50, 50, 50, 50]],
        [[0, 0, 25, 100], [25, 0, 50, 100], [75, 0, 25, 100]]
    ]

    // How long a dragged window must stay at the top center
    readonly property int dragHoldMs: 350
    // Top center trigger area, in Qt pixels of the screen
    readonly property int triggerHeight: 48
    readonly property real triggerWidthFraction: 0.4

    property bool open: false
    // Drives the enter/exit animations while open
    property bool shown: false
    // "layouts" (picker), "drag" (picker following a window drag) or
    // "assist" (filling the other zones)
    property string mode: "layouts"
    property var target: null
    property var targetScreen: null
    // Typed layout number waiting for its zone number
    property int pendingLayout: -1
    property var assistZones: []
    property var assistWindows: []

    // While dragging: cursor in the picker window's coordinates, and the
    // zone under it as [layout, zone]
    property point dragPoint: Qt.point(-1, -1)
    property var dragHit: null
    // Pending drag trigger: screen and window
    property var holdScreen: null
    property var holdData: null

    function onScreen(toplevel, screen) {
        return (toplevel?.screens ?? []).some(s => s.name === screen?.name);
    }

    // Layout coordinates to the screen's own Qt coordinates; Qt can be
    // scaled on top of the output scale (e.g. by QT_FONT_DPI)
    function toScreen(screen, x, y) {
        const output = WlrOutputService.getOutput(screen.name);
        const outputScale = output?.scale > 0 ? CompositorService.fractionalScale(output.scale) : 1;
        const factor = (screen.devicePixelRatio || 1) / outputScale;
        return Qt.point((x - (output?.x ?? 0)) / factor, (y - (output?.y ?? 0)) / factor);
    }

    function screenAt(x, y) {
        for (const s of Quickshell.screens) {
            const p = toScreen(s, x, y);
            if (p.x >= 0 && p.y >= 0 && p.x < s.width && p.y < s.height)
                return s;
        }
        return null;
    }

    function findToplevel(appId, title) {
        const active = ToplevelManager.activeToplevel;
        if (active && active.appId === appId && active.title === title)
            return active;
        return (ToplevelManager.toplevels?.values ?? []).find(t => t.appId === appId && t.title === title) ?? null;
    }

    function openFor(toplevel, screen, newMode) {
        target = toplevel;
        targetScreen = screen;
        mode = newMode;
        pendingLayout = -1;
        dragHit = null;
        closeTimer.stop();
        // Reopened while closing: the window is still there
        if (open)
            shown = true;
        open = true;
    }

    function show() {
        if (!ToplevelWorkspaceService.snapSupported) {
            ToastService.showError("Window Snap needs the henn labwc fork");
            return false;
        }
        const t = ToplevelManager.activeToplevel;
        if (!t || t.fullscreen)
            return false;
        openFor(t, t.screens?.[0] ?? Quickshell.screens[0], "layouts");
        return true;
    }

    function close() {
        if (!open)
            return;
        shown = false;
        closeTimer.restart();
    }

    function snap(toplevel, zone) {
        ToplevelWorkspaceService.snapToplevel(toplevel, "@snap:" + zone.join(","));
    }

    function pick(layoutIndex, zoneIndex) {
        const zones = layouts[layoutIndex];
        if (!target || !zones || zoneIndex < 0 || zoneIndex >= zones.length)
            return;
        snap(target, zones[zoneIndex]);
        const others = (ToplevelManager.toplevels?.values ?? []).filter(t => t !== target && !t.minimized && !t.fullscreen && onScreen(t, targetScreen));
        const rest = zones.filter((_, i) => i !== zoneIndex);
        if (rest.length === 0 || others.length === 0) {
            close();
            return;
        }
        assistZones = rest;
        assistWindows = others;
        mode = "assist";
    }

    function assist(zone, toplevel) {
        snap(toplevel, zone);
        toplevel.activate();
        assistZones = assistZones.filter(z => z !== zone);
        assistWindows = assistWindows.filter(t => t !== toplevel);
        if (assistZones.length === 0 || assistWindows.length === 0)
            close();
    }

    Timer {
        id: closeTimer
        // Long enough for the exit animations
        interval: 200
        onTriggered: {
            root.open = false;
            root.target = null;
            root.assistZones = [];
            root.assistWindows = [];
            root.dragHit = null;
        }
    }

    // Opens the picker once a dragged window stayed at the top center
    Timer {
        id: holdTimer
        interval: root.dragHoldMs
        onTriggered: {
            const t = root.findToplevel(root.holdData?.appId, root.holdData?.title);
            if (t && !root.open)
                root.openFor(t, root.holdScreen, "drag");
        }
    }

    Connections {
        target: ToplevelWorkspaceService
        enabled: ToplevelWorkspaceService.dragSupported && ToplevelWorkspaceService.snapSupported

        function onToplevelMoved(data) {
            if (root.open && root.mode === "drag") {
                const p = root.toScreen(root.targetScreen, data.x, data.y);
                root.dragPoint = p;
                // Moved well below the picker: let it go, as Windows does
                if (p.y > root.targetScreen.height * 0.45)
                    root.close();
                return;
            }
            if (root.open)
                return;
            const screen = root.screenAt(data.x, data.y);
            const p = screen ? root.toScreen(screen, data.x, data.y) : null;
            const inTrigger = p && p.y < root.triggerHeight && Math.abs(p.x - screen.width / 2) < screen.width * root.triggerWidthFraction / 2;
            if (!inTrigger) {
                holdTimer.stop();
                return;
            }
            root.holdData = data;
            if (!holdTimer.running || root.holdScreen !== screen) {
                root.holdScreen = screen;
                holdTimer.restart();
            }
        }

        function onToplevelMoveEnded(data) {
            holdTimer.stop();
            if (!root.open || root.mode !== "drag")
                return;
            const hit = root.dragHit;
            if (hit)
                root.pick(hit[0], hit[1]);
            else
                root.close();
        }
    }

    IpcHandler {
        target: "windowSnap"

        function toggle(): string {
            if (root.open) {
                root.close();
                return "closed";
            }
            return root.show() ? "opened" : "no window to snap";
        }
    }

    Connections {
        target: root.target
        // The window went away while picking
        function onClosed() {
            root.close();
        }
    }

    Loader {
        active: root.open

        sourceComponent: PanelWindow {
            id: win

            screen: root.targetScreen
            color: "transparent"

            WlrLayershell.namespace: "dms:window-snap"
            WlrLayershell.layer: WlrLayershell.Overlay
            WlrLayershell.exclusiveZone: -1
            // The dragged window keeps the keyboard
            WlrLayershell.keyboardFocus: root.mode === "drag" ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive

            // While dragging only the picker counts as under the cursor
            mask: root.mode === "drag" ? dragMask : null

            Region {
                id: dragMask
                item: card
            }

            anchors {
                top: true
                left: true
                right: true
                bottom: true
            }

            Component.onCompleted: root.shown = true

            Item {
                id: content
                anchors.fill: parent
                focus: true

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Escape) {
                        root.close();
                    } else if (root.mode === "layouts" && event.key >= Qt.Key_1 && event.key <= Qt.Key_9) {
                        const n = event.key - Qt.Key_1;
                        if (root.pendingLayout < 0) {
                            if (n < root.layouts.length)
                                root.pendingLayout = n;
                        } else {
                            root.pick(root.pendingLayout, n);
                        }
                    }
                    event.accepted = true;
                }

                // Click outside the picker closes it
                MouseArea {
                    anchors.fill: parent
                    enabled: root.mode !== "drag"
                    onClicked: root.close()
                }

                Rectangle {
                    anchors.fill: parent
                    color: "black"
                    opacity: root.mode === "assist" && root.shown ? 0.35 : 0

                    Behavior on opacity {
                        NumberAnimation {
                            duration: 200
                            easing.type: Easing.OutCubic
                        }
                    }
                }

                // Snap layouts; slides down from the top edge
                Rectangle {
                    id: card
                    readonly property bool active: root.mode !== "assist" && root.shown
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: active ? (root.mode === "drag" ? Theme.spacingM : parent.height * 0.08) : -height * 0.6
                    opacity: active ? 1 : 0
                    scale: active ? 1 : 0.92
                    visible: opacity > 0
                    width: grid.width + Theme.spacingM * 2
                    height: grid.height + Theme.spacingM * 2
                    radius: Theme.cornerRadius
                    color: Theme.surfaceContainer
                    border.color: Theme.outline
                    border.width: 1

                    Behavior on y {
                        NumberAnimation {
                            duration: 260
                            easing.type: Easing.OutBack
                            easing.overshoot: 1.1
                        }
                    }
                    Behavior on opacity {
                        NumberAnimation {
                            duration: 180
                        }
                    }
                    Behavior on scale {
                        NumberAnimation {
                            duration: 220
                            easing.type: Easing.OutCubic
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                    }

                    Grid {
                        id: grid
                        anchors.centerIn: parent
                        columns: root.mode === "drag" ? 6 : 3
                        spacing: Theme.spacingM

                        Repeater {
                            model: root.layouts

                            Item {
                                id: layoutItem
                                required property var modelData
                                required property int index
                                width: root.mode === "drag" ? 104 : 132
                                height: root.mode === "drag" ? 64 : 80
                                opacity: root.pendingLayout < 0 || root.pendingLayout === index ? 1 : 0.4

                                Repeater {
                                    model: layoutItem.modelData

                                    Rectangle {
                                        id: zoneRect
                                        required property var modelData
                                        required property int index
                                        // Hovered by the mouse, or by a dragged window
                                        readonly property bool dragOver: {
                                            if (root.mode !== "drag")
                                                return false;
                                            const p = zoneRect.mapFromItem(content, root.dragPoint.x, root.dragPoint.y);
                                            return p.x >= 0 && p.y >= 0 && p.x < width && p.y < height;
                                        }
                                        readonly property bool lit: zoneMouse.containsMouse || dragOver
                                        x: layoutItem.width * modelData[0] / 100 + 2
                                        y: layoutItem.height * modelData[1] / 100 + 2
                                        width: layoutItem.width * modelData[2] / 100 - 4
                                        height: layoutItem.height * modelData[3] / 100 - 4
                                        radius: Theme.cornerRadiusXS
                                        color: lit ? Theme.primary : Theme.surfaceContainerHigh
                                        border.color: Theme.outline
                                        border.width: 1

                                        onDragOverChanged: {
                                            if (dragOver)
                                                root.dragHit = [layoutItem.index, zoneRect.index];
                                            else if (root.dragHit && root.dragHit[0] === layoutItem.index && root.dragHit[1] === zoneRect.index)
                                                root.dragHit = null;
                                        }

                                        Behavior on color {
                                            ColorAnimation {
                                                duration: 120
                                            }
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            visible: root.pendingLayout === layoutItem.index
                                            text: zoneRect.index + 1
                                            color: Theme.surfaceText
                                            font.pixelSize: Theme.fontSizeSmall
                                        }

                                        MouseArea {
                                            id: zoneMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.pick(layoutItem.index, zoneRect.index)
                                        }
                                    }
                                }

                                Text {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.margins: -Theme.spacingXS
                                    visible: root.mode === "layouts" && root.pendingLayout < 0
                                    text: layoutItem.index + 1
                                    color: Theme.surfaceText
                                    font.pixelSize: Theme.fontSizeSmall
                                }
                            }
                        }
                    }
                }

                // Preview of the zone under a dragged window
                Rectangle {
                    readonly property var zone: root.dragHit ? root.layouts[root.dragHit[0]][root.dragHit[1]] : null
                    visible: opacity > 0
                    opacity: zone && root.shown ? 1 : 0
                    x: zone ? win.width * zone[0] / 100 + Theme.spacingS : x
                    y: zone ? win.height * zone[1] / 100 + Theme.spacingS : y
                    width: zone ? win.width * zone[2] / 100 - Theme.spacingS * 2 : width
                    height: zone ? win.height * zone[3] / 100 - Theme.spacingS * 2 : height
                    z: -1
                    radius: Theme.cornerRadius
                    color: Theme.withAlpha(Theme.primary, 0.18)
                    border.color: Theme.primary
                    border.width: 2

                    Behavior on x {
                        NumberAnimation {
                            duration: 160
                            easing.type: Easing.OutCubic
                        }
                    }
                    Behavior on y {
                        NumberAnimation {
                            duration: 160
                            easing.type: Easing.OutCubic
                        }
                    }
                    Behavior on width {
                        NumberAnimation {
                            duration: 160
                            easing.type: Easing.OutCubic
                        }
                    }
                    Behavior on height {
                        NumberAnimation {
                            duration: 160
                            easing.type: Easing.OutCubic
                        }
                    }
                    Behavior on opacity {
                        NumberAnimation {
                            duration: 120
                        }
                    }
                }

                // Snap Assist: one window list per empty zone. Zones are
                // drawn on the whole screen; the usable area is close enough.
                Repeater {
                    model: root.mode === "assist" ? root.assistZones : []

                    Rectangle {
                        id: assistZone
                        required property var modelData
                        x: win.width * modelData[0] / 100 + Theme.spacingM
                        y: win.height * modelData[1] / 100 + Theme.spacingM
                        width: win.width * modelData[2] / 100 - Theme.spacingM * 2
                        height: win.height * modelData[3] / 100 - Theme.spacingM * 2
                        radius: Theme.cornerRadius
                        color: Theme.withAlpha(Theme.surfaceContainer, 0.92)
                        border.color: Theme.outline
                        border.width: 1
                        opacity: 0
                        scale: 0.96

                        // Fade and grow in when the zone appears
                        Component.onCompleted: {
                            opacity = Qt.binding(() => root.shown ? 1 : 0);
                            scale = 1;
                        }

                        Behavior on opacity {
                            NumberAnimation {
                                duration: 200
                                easing.type: Easing.OutCubic
                            }
                        }
                        Behavior on scale {
                            NumberAnimation {
                                duration: 240
                                easing.type: Easing.OutCubic
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                        }

                        Flickable {
                            anchors.fill: parent
                            anchors.margins: Theme.spacingM
                            contentHeight: flow.height
                            clip: true

                            Flow {
                                id: flow
                                width: parent.width
                                spacing: Theme.spacingM

                                Repeater {
                                    model: root.assistWindows

                                    Rectangle {
                                        id: card2
                                        required property var modelData
                                        width: 180
                                        height: 120
                                        radius: Theme.cornerRadiusS
                                        color: cardMouse.containsMouse ? Theme.withAlpha(Theme.primary, 0.25) : Theme.surfaceContainerHigh
                                        scale: cardMouse.pressed ? 0.96 : 1

                                        Behavior on color {
                                            ColorAnimation {
                                                duration: 120
                                            }
                                        }
                                        Behavior on scale {
                                            NumberAnimation {
                                                duration: 100
                                            }
                                        }

                                        IconImage {
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            anchors.top: parent.top
                                            anchors.topMargin: Theme.spacingM
                                            implicitSize: 48
                                            source: {
                                                const id = card2.modelData?.appId ?? "";
                                                return id ? Paths.getAppIcon(id, DesktopEntries.heuristicLookup(id)) : "";
                                            }
                                        }

                                        Text {
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            anchors.margins: Theme.spacingS
                                            text: card2.modelData?.title ?? ""
                                            color: Theme.surfaceText
                                            font.pixelSize: Theme.fontSizeSmall
                                            elide: Text.ElideRight
                                            horizontalAlignment: Text.AlignHCenter
                                        }

                                        MouseArea {
                                            id: cardMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.assist(assistZone.modelData, card2.modelData)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
