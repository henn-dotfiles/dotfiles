import QtQuick
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins
import qs.Modules.Settings.Widgets
import qs.Services

PluginSettings {
    id: root
    pluginId: "bootOrder"

    property var entries: []
    property string savedOrder: ""
    property bool busy: false
    readonly property string order: entries.map(e => e.num).join(",")

    function parse(text) {
        const labels = {};
        for (const line of text.split("\n")) {
            const m = line.match(/^Boot([0-9A-F]{4})(\*?) ([^\t]*)/);
            if (m)
                labels[m[1]] = m[2] ? m[3].trim() : m[3].trim() + " (inactive)";
        }
        const current = text.match(/^BootCurrent: (\w+)/m)?.[1];
        const nums = (text.match(/^BootOrder: ([0-9A-F,]+)/m)?.[1] ?? "").split(",");
        return nums.filter(n => n in labels).map(n => ({
            num: n,
            label: labels[n],
            current: n === current
        }));
    }

    function read(callback) {
        Proc.runCommand(null, ["efibootmgr"], (output, exitCode) => {
            if (exitCode === 0)
                callback(parse(output));
            else
                ToastService.showError("Could not read the boot order", "efibootmgr exited with code " + exitCode);
        }, 0, undefined, root);
    }

    function show(list) {
        entries = list;
        savedOrder = order;
    }

    function apply() {
        const wanted = order;
        const before = savedOrder;
        busy = true;
        Proc.runCommand(null, ["efibootmgr"], (output, exitCode) => {
            const now = exitCode === 0 ? parse(output) : null;
            // A kernel update makes kernelstub recreate its entry, possibly under another number.
            if (!now || now.map(e => e.num).join(",") !== before) {
                busy = false;
                if (now)
                    show(now);
                ToastService.showError("Boot order not changed", now ? "It changed since this page was opened. Check it and try again." : "efibootmgr failed");
                return;
            }
            Proc.runCommand(null, ["pkexec", "/usr/bin/efibootmgr", "-q", "-o", wanted], (out, code) => {
                busy = false;
                if (code === 0)
                    ToastService.showInfo("Boot order saved");
                else if (code !== 126) // 126: password prompt dismissed
                    ToastService.showError("Could not save the boot order", "efibootmgr exited with code " + code);
                if (code === 0)
                    read(show);
            }, 0, Proc.noTimeout, root);
        }, 0, undefined, root);
    }

    Component.onCompleted: read(show)

    StyledText {
        width: parent.width
        text: "The firmware tries these from top to bottom. A kernel update makes kernelstub recreate its entry and move it back to the top."
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.surfaceVariantText
        wrapMode: Text.WordWrap
    }

    SettingsReorderList {
        id: list
        enabled: !root.busy
        model: root.entries
        onReordered: indices => root.entries = indices.map(i => root.entries[i])

        delegate: SettingsReorderRow {
            required property var modelData
            reorderList: list
            title: modelData.label
            subtitle: "Boot" + modelData.num + (modelData.current ? " · running now" : "")
        }
    }

    Row {
        spacing: Theme.spacingS

        DButton {
            text: "Apply"
            busy: root.busy
            enabled: !root.busy && root.order !== root.savedOrder
            onClicked: root.apply()
        }

        DButton {
            text: "Reload"
            variant: "tonal"
            enabled: !root.busy
            onClicked: root.read(root.show)
        }
    }
}
