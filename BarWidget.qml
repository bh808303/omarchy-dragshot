import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "bh808303.dragshot"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  readonly property var service: bar && bar.shell ? bar.shell.serviceFor("bh808303.dragshot") : null
  readonly property bool armed: service ? service.active : false
  readonly property int count: service ? service.count : 0
  readonly property var shots: service ? service.shots : []
  readonly property bool failed: service ? service.failed : false
  // A thumbnail is on its way to another window.
  property bool draggingOut: false

  property bool popupOpen: false
  function close() { popupOpen = false }
  // The list of earlier sessions is showing instead of the screenshots.
  property bool browsing: false
  readonly property var sessions: service ? service.sessions : []
  onArmedChanged: browsing = false
  onPopupOpenChanged: {
    browsing = false
    if (!popupOpen && armed) saveName()
    if (service) service.cardChanged(root, popupOpen)
  }
  // However it is stopped, a typed name is kept and the next session starts
  // without one.
  Connections {
    target: root.service
    function onStopping() {
      root.saveName()
      nameField.text = ""
    }
  }
  Component.onDestruction: if (service && popupOpen) service.cardChanged(root, false)

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function statusText() {
    if (failed) return strings.t("status.failed")
    if (armed) return strings.tn("status.armed", count).arg(Commons.I18n.formatNumber(count))
    if (count > 0) return strings.tn("status.loaded", count).arg(Commons.I18n.formatNumber(count)).arg(service.sessionDir.split("/").pop())
    return strings.t("status.idle")
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    active: root.armed
    text: root.armed ? (root.vertical ? "󰩭\n" : "󰩭 ") + Commons.I18n.formatNumber(root.count) : "󰩭"
    tooltipText: root.armed ? strings.t("tooltip.armed") : strings.t("tooltip.idle")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.close()
        root.startOrStop()
      } else {
        root.popupOpen = !root.popupOpen
      }
    }
  }

  KeyboardPanel {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    focusTarget: nameField
    // The open card covers the screen to catch clicks outside it; during a
    // drag it has to let the drop through to the window underneath.
    yielding: root.draggingOut
    contentWidth: popup.fittedContentWidth(Style.space(340))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      Item {
        width: parent.width
        height: Math.max(heading.implicitHeight, startStop.implicitHeight)

        Column {
          id: heading
          anchors.left: parent.left
          anchors.right: startStop.left
          anchors.rightMargin: Style.space(8)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: strings.t("title")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }
          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: root.statusText()
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
            maximumLineCount: 3
            elide: Text.ElideRight
            color: root.failed ? Commons.Color.urgent : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
          }
        }

        Button {
          id: startStop
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          bordered: true
          iconText: root.armed ? "󰓛" : "󰐊"
          text: root.armed ? strings.t("stop") : strings.t("start")
          onClicked: root.startOrStop()
        }
      }

      TextField {
        id: nameField
        width: parent.width
        maximumLength: 60
        placeholderText: strings.t("name.placeholder")
        // Enter starts a session, or renames the one that is running.
        onAccepted: {
          if (root.armed) root.close()
          else root.startOrStop()
        }
        onTextEdited: edited = true
        property bool edited: false
        Keys.onEscapePressed: root.close()
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: root.armed ? strings.t("hint.armed") : strings.t("hint.idle")
        wrapMode: Text.WordWrap
        color: Util.alpha(Commons.Color.popups.text, 0.7)
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      GridView {
        id: grid
        visible: root.count > 0 && !root.browsing
        width: parent.width
        height: Math.min(Math.ceil(root.count / 3), 3) * cellHeight
        cellWidth: Math.floor(width / 3)
        cellHeight: Math.round(cellWidth * 0.68)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        // Built only while the card shows, newest first.
        model: popup.visible ? root.shots.slice().reverse() : []
        // A new list starts at the top; stay put when one shot is deleted.
        property real keepY: -1
        onModelChanged: {
          if (keepY < 0) return
          forceLayout()
          contentY = Math.max(0, Math.min(keepY, contentHeight - height))
          keepY = -1
        }

        delegate: Item {
          id: cell
          required property string modelData
          readonly property string fileUrl: "file://" + modelData.split("/").map(encodeURIComponent).join("/")
          width: grid.cellWidth
          height: grid.cellHeight

          Rectangle {
            anchors.fill: parent
            anchors.margins: Style.space(2)
            radius: Style.cornerRadius
            color: Style.normalFill
            border.width: 1
            border.color: hover.containsMouse ? Commons.Color.accent : Style.normalBorderColor

            Image {
              id: thumbnail
              anchors.fill: parent
              anchors.margins: 1
              source: cell.fileUrl
              sourceSize: Qt.size(width * 2, height * 2)
              fillMode: Image.PreserveAspectFit
              asynchronous: true
              // Deleting the last shot frees its number for the next one.
              cache: false
            }
            MouseArea {
              id: hover
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              // Dragging takes the file along; the wheel scrolls the list.
              preventStealing: true
              drag.target: parcel
              onPressed: thumbnail.grabToImage(function(result) { parcel.Drag.imageSource = result.url })
              onClicked: root.service.openShot(cell.modelData)
            }

            Item {
              id: parcel
              Drag.active: hover.drag.active
              Drag.dragType: Drag.Automatic
              Drag.supportedActions: Qt.CopyAction
              Drag.mimeData: ({ "text/uri-list": cell.fileUrl + "\r\n" })
              Drag.onDragStarted: root.draggingOut = true
              Drag.onDragFinished: { root.draggingOut = false; x = 0; y = 0 }
            }

            Rectangle {
              anchors.top: parent.top
              anchors.right: parent.right
              anchors.margins: Style.space(3)
              width: Style.space(18)
              height: width
              radius: Math.min(Style.cornerRadius, width / 2)
              color: cross.containsMouse ? Commons.Color.urgent : Util.alpha(Commons.Color.popups.background, 0.85)

              Text {
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: "󰅖"
                color: cross.containsMouse ? Commons.Color.popups.background : Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
              }
              MouseArea {
                id: cross
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  grid.keepY = grid.contentY
                  root.service.remove(cell.modelData)
                }
              }
            }
          }
        }
      }

      ListView {
        id: earlier
        visible: root.browsing && root.sessions.length > 0
        width: parent.width
        height: Math.min(contentHeight, Style.space(38) * 6)
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: root.browsing ? root.sessions : []

        delegate: Rectangle {
          id: row
          required property var modelData
          width: earlier.width
          height: Style.space(38)
          radius: Style.cornerRadius
          color: rowArea.containsMouse ? Style.hoverFill : "transparent"

          Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(1)

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: row.modelData.name
              elide: Text.ElideRight
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }
            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: strings.tn("session.row", row.modelData.count).arg(Commons.I18n.formatNumber(row.modelData.count))
                .arg(new Date(row.modelData.time).toLocaleString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat))
              elide: Text.ElideRight
              color: Util.alpha(Commons.Color.popups.text, 0.7)
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
            }
          }

          MouseArea {
            id: rowArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              root.service.open(row.modelData.path)
              root.browsing = false
            }
          }
        }
      }

      Text {
        visible: root.browsing ? root.sessions.length === 0 : root.count > 0
        width: parent.width
        textFormat: Text.PlainText
        text: root.browsing ? strings.t("sessions.none") : strings.t("hint.drag")
        wrapMode: Text.WordWrap
        color: Util.alpha(Commons.Color.popups.text, 0.7)
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      Flow {
        width: parent.width
        spacing: Style.space(6)

        // A running session keeps the panel to itself.
        Button {
          visible: !root.armed
          bordered: true
          selected: root.browsing
          iconText: "󰋚"
          text: strings.t("sessions")
          onClicked: {
            if (!root.browsing) root.service.listSessions()
            root.browsing = !root.browsing
          }
        }
        Button {
          visible: root.count > 0 && !root.browsing
          bordered: true
          iconText: root.service && root.service.copied ? "󰄬" : "󰆏"
          text: strings.t("copy")
          onClicked: root.service.copyAll()
        }
        Button { visible: root.count > 0; bordered: true; iconText: "󰝰"; text: strings.t("folder"); onClicked: { root.service.openFolder(); root.close() } }
      }
    }
  }

  function saveName() {
    if (nameField.edited && service) service.rename(nameField.text)
    nameField.edited = false
  }

  function startOrStop() {
    if (!service) return
    if (service.active) {
      service.stop()
    } else {
      service.start(nameField.text)
      nameField.edited = false
      close()
    }
  }
}
