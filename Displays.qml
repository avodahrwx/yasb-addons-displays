pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Yasb
import Yasb.Bar
import Yasb.Common
import Yasb.Themes
import "displays-logic.js" as Logic

// Displays: the display layout, from the bar. A left click opens a popup with the layouts (Extended, Mirrored, each
// monitor alone) and each monitor's brightness and contrast; a right click swaps between two layouts chosen in
// Prefs. DisplaysState reads and switches the layout through displays.ps1. README.md has the details
Item {
    id: root

    component Icons: QtObject {
        property string extend
        property string clone
        property string single
        property string unknown
        property string swap
        property string brightness
        property string contrast
        property string chevronClosed
        property string chevronOpen
    }

    // Every option a user may change, with its default. Colors and fonts come from the theme
    component Settings: QtObject {
        required property Theme theme

        property string title: qsTr("Displays")
        property bool tooltip: true
        // Keys that open the popup, such as "alt+shift+d"; "" for none
        property string hotkey: ""
        property color textColor: theme.colors.text
        // The bar icon's color while an error shows
        property color warningColor: theme.colors.warning
        property font iconFont
        iconFont.family: theme.bar.iconFont.family
        iconFont.weight: theme.bar.iconFont.weight
        iconFont.variableAxes: theme.bar.iconFont.variableAxes
        property int iconSize: theme.bar.iconFont.pixelSize
        // The bar's layout icons are drawn (LayoutIcon.qml) while these four are ""; set a glyph to use it instead
        readonly property Icons icons: Icons {
            extend: ""
            clone: ""
            single: ""
            unknown: ""
            swap: "\ue8ab"
            brightness: "\ue706"
            contrast: "\ue793"
            chevronClosed: "\ue76c"
            chevronOpen: "\ue70d"
        }
        property int popupWidth: 360
        property color popupColor: theme.popup.background
        property color popupBorderColor: theme.popup.border
        property color popupTextColor: theme.colors.text
        property color popupSecondaryTextColor: theme.colors.textSecondary
        property color popupDividerColor: theme.colors.divider
        property color popupHoverColor: theme.colors.hover
        property color tileColor: theme.colors.card
        property color tileCurrentColor: theme.colors.accent
        property color tileCurrentTextColor: theme.colors.textOnAccent
        property color cardColor: theme.colors.card
        property color cardBorderColor: theme.colors.cardBorder
        property color errorColor: theme.colors.critical
        property real itemRadius: 6
        property real popupRadius: theme.popup.radius
        property real popupGap: theme.popup.gap
        property int popupOpenDuration: theme.popup.openDuration
        property int popupCloseDuration: theme.popup.closeDuration
        property font popupFont
        popupFont.family: theme.popup.font.family
        popupFont.pixelSize: 13
        property font popupNameFont
        popupNameFont.family: theme.popup.font.family
        popupNameFont.pixelSize: 13
        popupNameFont.weight: 600
        property font popupTitleFont
        popupTitleFont.family: theme.popup.font.family
        popupTitleFont.pixelSize: 16
        popupTitleFont.weight: 600
        property font popupSmallFont
        popupSmallFont.family: theme.popup.font.family
        popupSmallFont.pixelSize: 12
        property font popupIconFont
        popupIconFont.family: theme.popup.iconFont.family
        popupIconFont.weight: theme.popup.iconFont.weight
        popupIconFont.variableAxes: theme.popup.iconFont.variableAxes
        property int popupIconSize: 16
    }

    required property BarBase bar
    readonly property Theme theme: bar.theme
    readonly property Settings settings: Settings {
        theme: root.theme
    }
    readonly property string edge: bar.edge

    // This widget's section of the setup's settings file, which Prefs fills in when the bar starts and after each Apply
    readonly property string settingsId: "avodahrwx.displays"
    property var userSettings: ({})
    // The right click's pair, as the Prefs panel shows it
    readonly property string prefsTitle: qsTr("Displays")
    readonly property var prefsItems: Logic.prefsItems(DisplaysState.state)
    // A click opens a popup, so the Taboret layout highlights it while the pointer is over it
    readonly property bool hoverHighlight: true

    readonly property var displayState: DisplaysState.state
    readonly property var monitors: Logic.monitorsOf(displayState)
    readonly property int activeCount: Logic.activeMonitors(displayState).length
    readonly property var tiles: Logic.tiles(displayState)
    readonly property string currentLayout: Logic.current(displayState)
    readonly property var swapPair: Logic.swapPair(displayState, userSettings.swapFirst, userSettings.swapSecond)
    readonly property var swap: Logic.swapTarget(displayState, userSettings.swapFirst, userSettings.swapSecond)
    readonly property string glyph: Logic.iconFor(displayState, settings.icons, DisplaysState.error)
    readonly property color iconColor: DisplaysState.error !== "" ? settings.warningColor : settings.textColor

    // Next to the widget on the bar's side away from the screen edge, kept on the screen
    function placePopup() {
        const start = mapToGlobal(0, 0)
        const gap = settings.popupGap
        let px = edge === "left" ? start.x + width + gap
            : edge === "right" ? start.x - popup.width - gap : start.x + (width - popup.width) / 2
        let py = edge === "top" ? start.y + height + gap
            : edge === "bottom" ? start.y - popup.height - gap : start.y + (height - popup.height) / 2
        const screen = root.Screen
        px = Math.max(screen.virtualX + 8, Math.min(px, screen.virtualX + screen.width - popup.width - 8))
        py = Math.max(screen.virtualY + 8, Math.min(py, screen.virtualY + screen.desktopAvailableHeight - popup.height - 8))
        popup.x = Math.round(px)
        popup.y = Math.round(py)
    }

    function togglePopup() {
        if (popup.visible) {
            popup.close()
            return
        }
        DisplaysState.refresh()
        placePopup()
        popup.open()
    }

    function choose(layout: string) {
        if (!DisplaysState.switchRunning && layout !== currentLayout)
            DisplaysState.apply(layout)
    }

    function swapLayouts() {
        if (!DisplaysState.switchRunning)
            DisplaysState.apply(swap.layout)
    }

    implicitWidth: glyph !== "" ? icon.implicitWidth : drawn.implicitWidth
    // The icon font's line height either way, so the bar keeps its height whichever icon shows
    implicitHeight: icon.implicitHeight
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: Logic.layoutName(displayState)
    Accessible.onPressAction: togglePopup()
    Keys.onReturnPressed: togglePopup()
    Keys.onSpacePressed: togglePopup()

    // The popup is a separate window, so hide it when the widget is destroyed
    Component.onDestruction: popup.hide()

    DisplayBrightness {
        id: screenLevels

        window: root.Window.window
    }

    Hotkey {
        keys: root.settings.hotkey
        onActivated: root.togglePopup()
    }

    // Hides the popup with the bar, and keeps it next to the widget when the bar moves or the popup grows
    Connections {
        target: root.Window.window
        function onVisibleChanged() {
            if (!root.Window.window?.visible)
                popup.hide()
        }
        function onXChanged() { if (popup.visible) root.placePopup() }
        function onYChanged() { if (popup.visible) root.placePopup() }
    }

    Connections {
        target: popup
        function onHeightChanged() { if (popup.visible) root.placePopup() }
    }

    Text {
        id: icon

        anchors.centerIn: parent
        visible: root.glyph !== ""
        text: root.glyph
        textFormat: Text.PlainText
        color: root.iconColor
        font.family: root.settings.iconFont.family
        font.weight: root.settings.iconFont.weight
        font.variableAxes: root.settings.iconFont.variableAxes
        font.pixelSize: root.settings.iconSize
    }

    LayoutIcon {
        id: drawn

        anchors.centerIn: parent
        visible: root.glyph === ""
        shape: Logic.iconShape(root.displayState, DisplaysState.error)
        color: root.iconColor
        size: root.settings.iconSize
    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
            if (mouse.button === Qt.RightButton)
                root.swapLayouts()
            else
                root.togglePopup()
        }
    }

    // A brightness or contrast slider with its glyph and value, as in YASB's Brightness widget
    component LevelRow: RowLayout {
        id: level

        property string glyph
        property string name
        property int value: -1

        signal moved(int value)

        Layout.fillWidth: true
        spacing: 8

        Text {
            Layout.preferredWidth: 20
            horizontalAlignment: Text.AlignHCenter
            text: level.glyph
            textFormat: Text.PlainText
            color: root.settings.popupTextColor
            opacity: 0.75
            font.family: root.settings.popupIconFont.family
            font.weight: root.settings.popupIconFont.weight
            font.variableAxes: root.settings.popupIconFont.variableAxes
            font.pixelSize: root.settings.popupIconSize
        }

        Slider {
            Layout.fillWidth: true
            from: 0
            to: 100
            value: Math.max(0, level.value)
            enabled: level.value >= 0
            onMoved: level.moved(Math.round(value))
            Accessible.name: level.name
        }

        Text {
            Layout.preferredWidth: 28
            horizontalAlignment: Text.AlignRight
            text: level.value >= 0 ? level.value : ""
            textFormat: Text.PlainText
            color: root.settings.popupTextColor
            font: root.settings.popupFont
        }
    }

    // A small heading over a part of the popup
    component SectionLabel: Text {
        Layout.fillWidth: true
        Layout.leftMargin: 16
        Layout.rightMargin: 16
        Layout.topMargin: 12
        textFormat: Text.PlainText
        color: root.settings.popupSecondaryTextColor
        font: root.settings.popupSmallFont
    }

    BackdropPopup {
        id: popup

        property real reveal: 0

        title: root.settings.title
        width: root.settings.popupWidth
        height: popupContent.implicitHeight
        anchor: root
        font: root.settings.popupFont
        theme: root.theme
        backdropItem: surface
        enter: NumberAnimation { target: popup; property: "reveal"; to: 1; duration: root.settings.popupOpenDuration; easing.type: Easing.OutCubic }
        exit: NumberAnimation { target: popup; property: "reveal"; to: 0; duration: root.settings.popupCloseDuration; easing.type: Easing.InCubic }
        onVisibleChanged: {
            if (!visible)
                reveal = 0
        }

        Rectangle {
            id: surface

            anchors.fill: parent
            radius: root.settings.popupRadius
            color: root.settings.popupColor
            border.width: 1
            border.color: root.settings.popupBorderColor
            opacity: popup.reveal
            scale: 0.85 + popup.reveal * 0.15
            transformOrigin: root.edge === "bottom" ? Item.Bottom : Item.Top

            ColumnLayout {
                id: popupContent

                width: parent.width
                spacing: 0

                Text {
                    Layout.fillWidth: true
                    Layout.leftMargin: 16
                    Layout.rightMargin: 16
                    Layout.topMargin: 12
                    Layout.bottomMargin: 10
                    text: root.settings.title
                    textFormat: Text.PlainText
                    color: root.settings.popupTextColor
                    font: root.settings.popupTitleFont
                }

                // The header's bottom line, which the loading bar runs along while the helper runs
                LoadingLine {
                    Layout.fillWidth: true
                    running: DisplaysState.busy
                    trackColor: root.settings.popupDividerColor
                }

                Text {
                    Layout.fillWidth: true
                    Layout.leftMargin: 16
                    Layout.rightMargin: 16
                    Layout.topMargin: 10
                    visible: DisplaysState.error !== ""
                    text: DisplaysState.error
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: root.settings.errorColor
                    font: root.settings.popupSmallFont
                }

                Text {
                    Layout.fillWidth: true
                    Layout.leftMargin: 16
                    Layout.rightMargin: 16
                    Layout.topMargin: 10
                    visible: root.displayState === null && DisplaysState.error === ""
                    text: qsTr("Reading the displays...")
                    textFormat: Text.PlainText
                    color: root.settings.popupSecondaryTextColor
                    font: root.settings.popupSmallFont
                }

                SectionLabel {
                    visible: root.tiles.length > 0
                    text: qsTr("Layout")
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.leftMargin: 12
                    Layout.rightMargin: 12
                    Layout.topMargin: 6
                    visible: root.tiles.length > 0
                    // Two monitors' four tiles in one row; more in rows of three
                    columns: root.tiles.length <= 4 ? Math.max(1, root.tiles.length) : 3
                    columnSpacing: 6
                    rowSpacing: 6

                    Repeater {
                        model: root.tiles

                        delegate: Rectangle {
                            id: tile

                            required property var modelData
                            readonly property bool current: modelData.value === root.currentLayout
                            readonly property bool inPair: modelData.value === root.swapPair.first
                                || modelData.value === root.swapPair.second
                            readonly property color inkColor: current ? root.settings.tileCurrentTextColor
                                : root.settings.popupTextColor

                            Layout.fillWidth: true
                            // Equal columns, whatever the labels' widths
                            Layout.preferredWidth: 1
                            implicitHeight: 64
                            radius: root.settings.itemRadius
                            color: current ? root.settings.tileCurrentColor
                                : tileArea.containsMouse ? Qt.tint(root.settings.tileColor, root.settings.popupHoverColor)
                                : root.settings.tileColor
                            opacity: DisplaysState.switchRunning && !current ? 0.6 : 1
                            Accessible.role: Accessible.Button
                            Accessible.name: modelData.label
                            Accessible.onPressAction: root.choose(modelData.value)

                            // A small drawing of the monitors, the ones this layout turns on lit
                            Row {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: parent.top
                                anchors.topMargin: 12
                                spacing: 3

                                Repeater {
                                    model: tile.modelData.screens

                                    delegate: Rectangle {
                                        required property bool modelData

                                        width: 14
                                        height: 10
                                        radius: 2
                                        color: "transparent"
                                        border.width: 1.5
                                        border.color: tile.inkColor
                                        opacity: modelData ? 1 : 0.3
                                    }
                                }
                            }

                            Text {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: 6
                                anchors.bottomMargin: 8
                                horizontalAlignment: Text.AlignHCenter
                                text: tile.modelData.label
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                color: tile.inkColor
                                font: root.settings.popupSmallFont
                            }

                            // Marks the two layouts the right click swaps between
                            Text {
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.margins: 5
                                visible: tile.inPair
                                text: root.settings.icons.swap
                                textFormat: Text.PlainText
                                color: tile.inkColor
                                opacity: 0.8
                                font.family: root.settings.popupIconFont.family
                                font.weight: root.settings.popupIconFont.weight
                                font.variableAxes: root.settings.popupIconFont.variableAxes
                                font.pixelSize: 10
                            }

                            MouseArea {
                                id: tileArea

                                anchors.fill: parent
                                hoverEnabled: true
                                enabled: !DisplaysState.switchRunning
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.choose(tile.modelData.value)
                            }
                        }
                    }
                }

                SectionLabel {
                    visible: root.monitors.length > 0
                    text: qsTr("Monitors")
                }

                Repeater {
                    model: root.monitors

                    delegate: Rectangle {
                        id: card

                        required property var modelData

                        Layout.fillWidth: true
                        Layout.leftMargin: 12
                        Layout.rightMargin: 12
                        Layout.topMargin: 6
                        implicitHeight: cardContent.implicitHeight + 20
                        radius: root.settings.itemRadius
                        color: root.settings.cardColor
                        border.width: 1
                        border.color: root.settings.cardBorderColor
                        opacity: modelData.active ? 1 : 0.6

                        ColumnLayout {
                            id: cardContent

                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.margins: 10
                            spacing: 2

                            RowLayout {
                                Layout.fillWidth: true

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 0

                                    Text {
                                        Layout.fillWidth: true
                                        text: Logic.displayName(root.displayState, card.modelData)
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        color: root.settings.popupTextColor
                                        font: root.settings.popupNameFont
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: Logic.subtitle(root.displayState, card.modelData)
                                        textFormat: Text.PlainText
                                        elide: Text.ElideRight
                                        color: root.settings.popupSecondaryTextColor
                                        font: root.settings.popupSmallFont
                                    }
                                }

                                // Any combination of monitors, from three monitors up; the last one on stays on
                                Switch {
                                    id: monitorSwitch

                                    visible: root.monitors.length >= 3
                                    checked: card.modelData.active
                                    enabled: !DisplaysState.switchRunning && !(card.modelData.active && root.activeCount <= 1)
                                    Accessible.name: qsTr("Use %1").arg(card.modelData.name)
                                    onToggled: {
                                        DisplaysState.apply(Logic.customLayout(root.displayState, card.modelData.id,
                                            monitorSwitch.checked))
                                        // The state the helper reads back decides, not the click
                                        monitorSwitch.checked = Qt.binding(() => card.modelData.active)
                                    }
                                }
                            }

                            // The sliders come from YASB's DisplayBrightness, matched by the monitor's Windows
                            // handle, not its name. A monitor that's off, or that DDC/CI can't reach, has none
                            Repeater {
                                model: screenLevels.displays

                                delegate: ColumnLayout {
                                    id: levels

                                    required property int monitor
                                    required property string name
                                    required property int brightness
                                    required property int contrast

                                    Layout.fillWidth: true
                                    Layout.topMargin: 4
                                    visible: card.modelData.active && card.modelData.hmonitor !== 0 && monitor === card.modelData.hmonitor
                                    spacing: 0

                                    LevelRow {
                                        glyph: root.settings.icons.brightness
                                        name: qsTr("Brightness of %1").arg(levels.name)
                                        value: levels.brightness
                                        onMoved: value => screenLevels.setDisplayBrightness(levels.monitor, value)
                                    }

                                    LevelRow {
                                        visible: levels.contrast >= 0
                                        glyph: root.settings.icons.contrast
                                        name: qsTr("Contrast of %1").arg(levels.name)
                                        value: levels.contrast
                                        onMoved: value => screenLevels.setDisplayContrast(levels.monitor, value)
                                    }
                                }
                            }
                        }
                    }
                }

                Item {
                    implicitHeight: 12
                }
            }
        }
    }

    DisplaysTooltip {
        bar: root.bar
        text: root.settings.tooltip ? Logic.tooltip(root.displayState, root.swap) : ""
    }
}
