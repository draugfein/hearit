import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as Plasma5Support

PlasmoidItem {
    id: root

    preferredRepresentation: compactRepresentation

    property var sources: []
    property var sinks: []
    property string defaultSink: ""
    property string defaultSource: ""
    property int activeCount: 0
    property int totalLoopbackModules: 0
    property bool isBusy: false
    property string errorMessage: ""
    property bool statusPending: false

    readonly property int latencyMs: Math.max(5, Math.min(500, Plasmoid.configuration.latencyMs))
    readonly property bool autoNormalizeGain: Plasmoid.configuration.autoNormalizeGain
    readonly property bool showMonitors: Plasmoid.configuration.showMonitors
    readonly property bool leftClickToggles: Plasmoid.configuration.leftClickToggles
    readonly property string pinnedSource: Plasmoid.configuration.pinnedSource
    readonly property string targetSink: Plasmoid.configuration.targetSink
    readonly property int pollIntervalMs: Math.max(2, Plasmoid.configuration.pollInterval) * 1000
    readonly property bool anyActive: activeCount > 0 || totalLoopbackModules > 0

    readonly property string scriptPath: decodeURIComponent(
        Qt.resolvedUrl("../scripts/loopback.py").toString().replace(/^file:\/\//, "")
    )

    function shellQuote(str) {
        return "'" + String(str).replace(/'/g, "'\\''") + "'"
    }

    function buildCommand(action, sourceName, extraArgs) {
        var parts = ["python3", shellQuote(scriptPath), action]
        if (sourceName) {
            parts.push(shellQuote(sourceName))
        }
        if (targetSink) {
            parts.push("--sink", shellQuote(targetSink))
        }
        parts.push("--latency", String(latencyMs))
        if (autoNormalizeGain && (action === "enable" || action === "toggle")) {
            parts.push("--normalize-gain")
        }
        if (showMonitors) {
            parts.push("--show-monitors")
        }
        if (extraArgs && extraArgs.length > 0) {
            for (var i = 0; i < extraArgs.length; i++) {
                parts.push(extraArgs[i])
            }
        }
        return parts.join(" ")
    }

    function setSourceVolume(sourceName, percent) {
        if (!sourceName) {
            return
        }
        executable.exec(buildCommand("set-volume", sourceName, ["--volume", String(Math.round(percent))]))
    }

    function refreshStatus() {
        if (statusPending) {
            return
        }
        statusPending = true
        executable.exec(buildCommand("status", ""))
    }

    function toggleSource(sourceName) {
        if (!sourceName) {
            return
        }
        Plasmoid.configuration.pinnedSource = sourceName
        isBusy = true
        executable.exec(buildCommand("toggle", sourceName))
    }

    function setSourceActive(sourceName, active) {
        if (!sourceName) {
            return
        }
        Plasmoid.configuration.pinnedSource = sourceName
        isBusy = true
        executable.exec(buildCommand(active ? "enable" : "disable", sourceName))
    }

    function disableAll() {
        isBusy = true
        executable.exec(buildCommand("disable-all", ""))
    }

    function quickToggle() {
        // If a pinned source exists in the current source list, toggle it
        if (pinnedSource) {
            for (var i = 0; i < sources.length; i++) {
                if (sources[i].name === pinnedSource) {
                    toggleSource(pinnedSource)
                    return
                }
            }
        }
        // Otherwise if any loopback is active, turn all off
        if (anyActive) {
            disableAll()
            return
        }
        // Otherwise if there's a default source or first available source, toggle it
        if (defaultSource) {
            for (var j = 0; j < sources.length; j++) {
                if (sources[j].name === defaultSource) {
                    toggleSource(defaultSource)
                    return
                }
            }
        }
        if (sources.length > 0) {
            toggleSource(sources[0].name)
        } else {
            root.expanded = true
        }
    }

    function iconForSource(src) {
        if (!src) return "audio-input-microphone"
        if (src.is_monitor) return "audio-speakers"
        var portLower = (src.port || "").toLowerCase()
        var titleLower = (src.title || "").toLowerCase()
        if (portLower.indexOf("line") !== -1) return "audio-input-line"
        if (titleLower.indexOf("headset") !== -1 || titleLower.indexOf("cloud") !== -1) return "audio-headset"
        if (src.bus === "usb") return "audio-card"
        return "audio-input-microphone"
    }

    function activeSourceTitles() {
        var titles = []
        for (var i = 0; i < sources.length; i++) {
            if (sources[i].active) {
                titles.push(sources[i].title)
            }
        }
        return titles
    }

    function pinnedSourceTitle() {
        if (!pinnedSource) return ""
        for (var i = 0; i < sources.length; i++) {
            if (sources[i].name === pinnedSource) {
                return sources[i].title
            }
        }
        return ""
    }

    onShowMonitorsChanged: refreshStatus()
    onExpandedChanged: {
        if (expanded) {
            refreshStatus()
        }
    }

    toolTipMainText: {
        if (anyActive) {
            var activeTitles = activeSourceTitles()
            if (activeTitles.length > 0) {
                return "Loopback ON: " + activeTitles.join(", ")
            }
            return "Audio Loopback ON"
        }
        return "Audio Loopback OFF"
    }

    toolTipSubText: {
        var pinned = pinnedSourceTitle()
        if (leftClickToggles) {
            return (pinned ? "Left-click: toggle " + pinned : "Left-click: quick-toggle") + " • Middle-click: choose inputs"
        }
        return "Left-click: choose inputs • Middle-click: " + (pinned ? "toggle " + pinned : "quick-toggle")
    }

    Plasma5Support.DataSource {
        id: executable
        engine: "executable"
        connectedSources: []

        function exec(cmd) {
            if (cmd) {
                disconnectSource(cmd)
                connectSource(cmd)
            }
        }

        onNewData: function(sourceName, data) {
            var stdout = data["stdout"] ? data["stdout"].toString().trim() : ""
            var stderr = data["stderr"] ? data["stderr"].toString().trim() : ""
            disconnectSource(sourceName)

            if (sourceName.indexOf(" status") !== -1) {
                root.statusPending = false
            }
            root.isBusy = false

            if (!stdout) {
                root.errorMessage = stderr || "No output from loopback helper script"
                return
            }

            try {
                var res = JSON.parse(stdout)
                root.sources = Array.isArray(res.sources) ? res.sources : []
                root.sinks = Array.isArray(res.sinks) ? res.sinks : []
                root.defaultSink = res.default_sink || ""
                root.defaultSource = res.default_source || ""
                root.activeCount = res.active_count || 0
                root.totalLoopbackModules = res.total_loopback_modules || 0
                root.errorMessage = res.error || ""
            } catch (e) {
                root.errorMessage = "Failed to parse audio status: " + e
            }
        }
    }

    Timer {
        id: pollTimer
        interval: root.pollIntervalMs
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshStatus()
    }

    compactRepresentation: MouseArea {
        id: compactRoot

        readonly property bool isVertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical

        Layout.minimumWidth: isVertical ? -1 : Kirigami.Units.iconSizes.medium + Kirigami.Units.smallSpacing * 2
        Layout.preferredWidth: Layout.minimumWidth
        Layout.minimumHeight: isVertical ? Kirigami.Units.iconSizes.medium + Kirigami.Units.smallSpacing * 2 : -1
        Layout.preferredHeight: Layout.minimumHeight

        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        hoverEnabled: true

        onClicked: function(mouse) {
            if (mouse.button === Qt.MiddleButton) {
                if (root.leftClickToggles) {
                    root.expanded = !root.expanded
                } else {
                    root.quickToggle()
                }
            } else {
                if (root.leftClickToggles) {
                    root.quickToggle()
                } else {
                    root.expanded = !root.expanded
                }
            }
        }

        // Subtle active pill background on the taskbar
        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - 2, Kirigami.Units.iconSizes.medium + 8)
            height: Math.min(parent.height - 2, Kirigami.Units.iconSizes.medium + 8)
            radius: Kirigami.Units.cornerRadius
            color: root.anyActive
                ? Qt.rgba(Kirigami.Theme.positiveTextColor.r, Kirigami.Theme.positiveTextColor.g, Kirigami.Theme.positiveTextColor.b, 0.22)
                : (compactRoot.containsMouse
                    ? Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.08)
                    : "transparent")
            border.width: root.anyActive ? 1 : 0
            border.color: Qt.rgba(Kirigami.Theme.positiveTextColor.r, Kirigami.Theme.positiveTextColor.g, Kirigami.Theme.positiveTextColor.b, 0.55)

            Kirigami.Icon {
                id: panelIcon
                anchors.centerIn: parent
                width: Kirigami.Units.iconSizes.smallMedium
                height: Kirigami.Units.iconSizes.smallMedium
                source: root.anyActive ? "audio-headphones" : "audio-input-microphone"
                active: compactRoot.containsMouse || root.anyActive
                opacity: root.anyActive ? 1.0 : 0.85
            }

            // Live indicator dot when loopback is active
            Rectangle {
                visible: root.anyActive
                width: root.activeCount > 1 ? 13 : 8
                height: root.activeCount > 1 ? 13 : 8
                radius: height / 2
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 1
                color: Kirigami.Theme.positiveTextColor
                border.width: 1
                border.color: Kirigami.Theme.backgroundColor

                PlasmaComponents.Label {
                    visible: root.activeCount > 1
                    anchors.centerIn: parent
                    text: String(root.activeCount)
                    color: Kirigami.Theme.backgroundColor
                    font.pixelSize: 9
                    font.bold: true
                }
            }
        }
    }

    fullRepresentation: Item {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 19
        Layout.preferredWidth: Kirigami.Units.gridUnit * 22
        Layout.minimumHeight: Math.min(Kirigami.Units.gridUnit * 26, Math.max(Kirigami.Units.gridUnit * 12, mainColumn.implicitHeight + Kirigami.Units.largeSpacing * 2))
        Layout.preferredHeight: Layout.minimumHeight

        ColumnLayout {
            id: mainColumn
            anchors.fill: parent
            anchors.margins: Kirigami.Units.largeSpacing
            spacing: Kirigami.Units.mediumSpacing

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                Kirigami.Icon {
                    source: root.anyActive ? "audio-headphones" : "audio-input-microphone"
                    Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                }

                Kirigami.Heading {
                    text: "HearIt Loopback"
                    level: 3
                    Layout.fillWidth: true
                }

                // Active / Off status badge
                Rectangle {
                    radius: height / 2
                    implicitHeight: statusLabel.implicitHeight + 6
                    implicitWidth: statusLabel.implicitWidth + 14
                    color: root.anyActive
                        ? Qt.rgba(Kirigami.Theme.positiveTextColor.r, Kirigami.Theme.positiveTextColor.g, Kirigami.Theme.positiveTextColor.b, 0.2)
                        : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.08)

                    PlasmaComponents.Label {
                        id: statusLabel
                        anchors.centerIn: parent
                        text: root.anyActive ? (root.activeCount > 1 ? root.activeCount + " ACTIVE" : "LIVE") : "OFF"
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        font.bold: true
                        color: root.anyActive ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.disabledTextColor
                    }
                }

                PlasmaComponents.BusyIndicator {
                    visible: root.isBusy
                    running: root.isBusy
                    Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                }

                PlasmaComponents.ToolButton {
                    icon.name: "view-refresh"
                    onClicked: root.refreshStatus()
                    PlasmaComponents.ToolTip.text: "Refresh audio devices"
                    PlasmaComponents.ToolTip.visible: hovered
                }
            }

            Kirigami.Separator {
                Layout.fillWidth: true
            }

            // Error banner
            Kirigami.InlineMessage {
                Layout.fillWidth: true
                visible: root.errorMessage.length > 0
                type: Kirigami.MessageType.Error
                text: root.errorMessage
            }

            // Section header + Stop All button
            RowLayout {
                Layout.fillWidth: true

                PlasmaComponents.Label {
                    text: "Audio Inputs"
                    font.bold: true
                    opacity: 0.8
                    Layout.fillWidth: true
                }

                PlasmaComponents.Button {
                    visible: root.anyActive
                    text: "Stop All"
                    icon.name: "media-playback-stop"
                    flat: true
                    onClicked: root.disableAll()
                }
            }

            // Empty state
            ColumnLayout {
                Layout.fillWidth: true
                Layout.topMargin: Kirigami.Units.largeSpacing
                Layout.bottomMargin: Kirigami.Units.largeSpacing
                visible: root.sources.length === 0
                spacing: Kirigami.Units.smallSpacing

                Kirigami.Icon {
                    source: "audio-input-microphone-muted"
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: Kirigami.Units.iconSizes.large
                    Layout.preferredHeight: Kirigami.Units.iconSizes.large
                    opacity: 0.6
                }

                PlasmaComponents.Label {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: "No audio input devices found"
                    opacity: 0.75
                }
            }

            // Scrollable input list
            QQC2.ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.maximumHeight: Kirigami.Units.gridUnit * 16
                visible: root.sources.length > 0
                clip: true
                contentWidth: availableWidth

                ColumnLayout {
                    width: parent.width
                    spacing: Kirigami.Units.smallSpacing

                    Repeater {
                        model: root.sources

                        Rectangle {
                            id: sourceCard
                            Layout.fillWidth: true
                            implicitHeight: cardCol.implicitHeight + Kirigami.Units.mediumSpacing * 2
                            radius: Kirigami.Units.cornerRadius
                            color: modelData.active
                                ? Qt.rgba(Kirigami.Theme.positiveTextColor.r, Kirigami.Theme.positiveTextColor.g, Kirigami.Theme.positiveTextColor.b, 0.14)
                                : (rowMouse.containsMouse
                                    ? Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.10)
                                    : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.05))
                            border.width: modelData.active ? 1 : 0
                            border.color: Qt.rgba(Kirigami.Theme.positiveTextColor.r, Kirigami.Theme.positiveTextColor.g, Kirigami.Theme.positiveTextColor.b, 0.45)

                            ColumnLayout {
                                id: cardCol
                                anchors.fill: parent
                                anchors.margins: Kirigami.Units.mediumSpacing
                                spacing: Kirigami.Units.smallSpacing

                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: cardRow.implicitHeight

                                    MouseArea {
                                        id: rowMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.toggleSource(modelData.name)
                                    }

                                    RowLayout {
                                        id: cardRow
                                        anchors.fill: parent
                                        spacing: Kirigami.Units.smallSpacing

                                        Kirigami.Icon {
                                            source: root.iconForSource(modelData)
                                            Layout.preferredWidth: Kirigami.Units.iconSizes.medium
                                            Layout.preferredHeight: Kirigami.Units.iconSizes.medium
                                            opacity: modelData.active ? 1.0 : 0.8
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            PlasmaComponents.Label {
                                                text: modelData.title
                                                font.bold: modelData.active
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }

                                            PlasmaComponents.Label {
                                                visible: text.length > 0
                                                text: {
                                                    var parts = []
                                                    if (modelData.subtitle) parts.push(modelData.subtitle)
                                                    if (modelData.is_monitor) parts.push("Monitor")
                                                    if (modelData.mute) parts.push("Muted")
                                                    return parts.join(" • ")
                                                }
                                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                                opacity: 0.7
                                                elide: Text.ElideRight
                                                Layout.fillWidth: true
                                            }
                                        }

                                        // Pin button to pick quick-toggle target
                                        PlasmaComponents.ToolButton {
                                            readonly property bool isPinned: root.pinnedSource === modelData.name
                                            icon.name: isPinned ? "favorite" : "non-starred-symbolic"
                                            opacity: isPinned ? 1.0 : 0.45
                                            onClicked: {
                                                Plasmoid.configuration.pinnedSource = isPinned ? "" : modelData.name
                                            }
                                            PlasmaComponents.ToolTip.text: isPinned
                                                ? "Quick-toggle target (click to unpin)"
                                                : "Set as quick-toggle target"
                                            PlasmaComponents.ToolTip.visible: hovered
                                        }

                                        PlasmaComponents.Switch {
                                            checked: modelData.active
                                            onToggled: root.setSourceActive(modelData.name, checked)
                                        }
                                    }
                                }

                                // Input gain slider + 0 dB unity reset button
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Kirigami.Units.smallSpacing

                                    PlasmaComponents.Label {
                                        text: "Gain"
                                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                                        opacity: 0.7
                                    }

                                    PlasmaComponents.Slider {
                                        id: gainSlider
                                        Layout.fillWidth: true
                                        from: 0
                                        to: 100
                                        stepSize: 1
                                        value: modelData.volume_percent !== undefined ? modelData.volume_percent : 100
                                        onMoved: root.setSourceVolume(modelData.name, value)
                                    }

                                    PlasmaComponents.Label {
                                        text: Math.round(gainSlider.value) + "%"
                                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                                        font.bold: !!modelData.over_base_boost
                                        color: modelData.over_base_boost ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.textColor
                                        Layout.minimumWidth: Kirigami.Units.gridUnit * 2
                                        horizontalAlignment: Text.AlignRight
                                    }

                                    PlasmaComponents.Button {
                                        visible: modelData.base_volume_percent !== undefined && modelData.base_volume_percent < 100
                                        text: "0 dB"
                                        flat: !modelData.over_base_boost
                                        highlighted: !!modelData.over_base_boost
                                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                                        padding: 4
                                        onClicked: root.setSourceVolume(modelData.name, modelData.base_volume_percent)
                                        PlasmaComponents.ToolTip.text: "Reset gain to hardware 0 dB unity (" + modelData.base_volume_percent + "%)"
                                        PlasmaComponents.ToolTip.visible: hovered
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Kirigami.Separator {
                Layout.fillWidth: true
            }

            // Output sink selector
            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                PlasmaComponents.Label {
                    text: "Output:"
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    opacity: 0.8
                }

                PlasmaComponents.ComboBox {
                    id: sinkCombo
                    Layout.fillWidth: true
                    textRole: "label"
                    valueRole: "name"

                    model: {
                        var items = [{ name: "", label: "Default System Output" }]
                        for (var i = 0; i < root.sinks.length; i++) {
                            var s = root.sinks[i]
                            items.push({
                                name: s.name,
                                label: s.title + (s.is_default ? " (Default)" : "")
                            })
                        }
                        return items
                    }

                    currentIndex: {
                        if (!root.targetSink) return 0
                        for (var i = 0; i < root.sinks.length; i++) {
                            if (root.sinks[i].name === root.targetSink) {
                                return i + 1
                            }
                        }
                        return 0
                    }

                    onActivated: function(idx) {
                        var chosen = idx === 0 ? "" : root.sinks[idx - 1].name
                        Plasmoid.configuration.targetSink = chosen
                    }
                }
            }

            // Footer hint
            RowLayout {
                Layout.fillWidth: true

                PlasmaComponents.Label {
                    text: "Latency: " + root.latencyMs + " ms"
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    opacity: 0.6
                    Layout.fillWidth: true
                }

                PlasmaComponents.Label {
                    text: root.leftClickToggles ? "Left-click toggles" : "Middle-click quick-toggles"
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    opacity: 0.6
                }
            }
        }
    }
}
