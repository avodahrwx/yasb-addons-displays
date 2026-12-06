pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

// A part of a popup that opens and closes under a header row with a chevron. Its children are the content. The
// caller binds open and changes it in toggled(); colors, fonts and chevron glyphs come from the widget's settings.
// Each addon carries its own copy of this file
ColumnLayout {
    id: section

    property string title
    property bool open: false
    property color textColor
    property color hoverColor
    property font font
    property font iconFont
    property string chevronClosed
    property string chevronOpen
    property int duration: 150
    // A count shown in a pill at the header's right end, such as unsaved changes; 0 hides it
    property int badge: 0
    property color badgeColor
    property color badgeTextColor
    default property alias content: body.data

    signal toggled()

    spacing: 0

    Rectangle {
        id: header

        Layout.fillWidth: true
        implicitHeight: 28
        radius: 4
        color: headerArea.containsMouse || header.activeFocus ? section.hoverColor : "transparent"
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: section.badge > 0 ? qsTr("%1, %2 changed").arg(section.title).arg(section.badge)
                                           : section.title
        Accessible.onPressAction: section.toggled()
        Keys.onReturnPressed: section.toggled()
        Keys.onSpacePressed: section.toggled()

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 4
            anchors.rightMargin: 4
            spacing: 6

            Text {
                text: section.open ? section.chevronOpen : section.chevronClosed
                textFormat: Text.PlainText
                color: section.textColor
                font.family: section.iconFont.family
                font.weight: section.iconFont.weight
                font.variableAxes: section.iconFont.variableAxes
                font.pixelSize: 10
            }

            Text {
                Layout.fillWidth: true
                text: section.title
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: section.textColor
                font: section.font
            }

            // Hidden at 0, and then a RowLayout gives it no room. The title fills and elides first
            Rectangle {
                visible: section.badge > 0
                implicitHeight: 16
                implicitWidth: Math.max(implicitHeight, badgeText.implicitWidth + 10)
                radius: implicitHeight / 2
                color: section.badgeColor

                Text {
                    id: badgeText

                    anchors.centerIn: parent
                    text: String(section.badge)
                    textFormat: Text.PlainText
                    color: section.badgeTextColor
                    font.family: section.font.family
                    font.pixelSize: 11
                    font.weight: 600
                }
            }
        }

        MouseArea {
            id: headerArea

            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: section.toggled()
        }
    }

    // Clips the content while it opens and closes; closed, it takes no room and its controls leave the tab order
    Item {
        id: holder

        Layout.fillWidth: true
        implicitHeight: section.open ? body.implicitHeight : 0
        clip: true
        visible: implicitHeight > 0

        Behavior on implicitHeight {
            NumberAnimation {
                duration: section.duration
                easing.type: Easing.OutCubic
            }
        }

        ColumnLayout {
            id: body

            width: parent.width
            spacing: 6
        }
    }
}
