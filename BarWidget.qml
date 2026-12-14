import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

BarWidget {
  id: root
  moduleName: "ab.lid-keep-awake"

  readonly property string unitName: "ab-lid-keep-awake.service"

  // Under this (discharging, lid shut, plugin on) the machine suspends
  // instead of running to empty. Plain property so
  // `omarchy agent look plugin --set batteryThreshold=15` can preview it.
  property int batteryThreshold: 15
  property bool keepAwake: false
  property bool popupOpen: false
  // Latch: set once this discharge below the threshold has suspended, so
  // waking still below the threshold does not suspend again in a loop.
  // Re-armed by evaluateBatteryRule() at/above the threshold or on charge.
  property bool lowBatterySuspended: false
  property string statusKey: ""

  readonly property var batteryDevice: UPower.displayDevice
  readonly property bool batteryPresent: !!(batteryDevice && batteryDevice.isPresent)
  readonly property int batteryPercent: Model.batteryPercentage(batteryDevice)
  readonly property bool discharging: Model.isDischarging(batteryDevice, UPowerDeviceState.Discharging)
  readonly property bool belowThreshold: root.batteryPresent && root.discharging
    && root.batteryPercent >= 0 && root.batteryPercent < root.batteryThreshold
  readonly property bool busy: startProc.running || stopProc.running

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function close() { popupOpen = false }

  function toggleKeepAwake() {
    if (busy) return
    statusKey = ""
    if (keepAwake) {
      stopProc.command = ["/usr/bin/systemctl", "--user", "stop", root.unitName]
      stopProc.running = true
    } else {
      // A fresh activation gets a fresh rule episode: turning this on with
      // the lid shut at 10% suspends rather than running to empty.
      lowBatterySuspended = false
      startProc.command = [
        "/usr/bin/systemd-run", "--user", "--quiet", "--collect",
        "--unit=" + root.unitName,
        "--description=Lid Keep-Awake (ab.lid-keep-awake plugin)",
        "--property=PartOf=graphical-session.target",
        "/usr/bin/systemd-inhibit", "--no-ask-password",
        "--what=handle-lid-switch", "--mode=block",
        "--who=ab.lid-keep-awake", "--why=Keep running with lid closed",
        "/usr/bin/sleep", "infinity"
      ]
      startProc.running = true
    }
  }

  function evaluateBatteryRule() {
    if (!keepAwake || busy) return
    if (!belowThreshold) {
      lowBatterySuspended = false
      return
    }
    if (lowBatterySuspended || lidCheckProc.running || suspendProc.running) return
    // UPower has no lid signal in QML; Omarchy's own lid probe answers
    // "closed" with exit 0. One-shot, only once below the threshold.
    lidCheckProc.running = true
  }

  // Recover the true state after a shell reload/restart: the inhibitor is a
  // user service, so it outlives this widget (same pattern as ab.sleep-timer).
  function syncFromSystem() {
    syncProc.command = ["/usr/bin/systemctl", "--user", "is-active", "--quiet", root.unitName]
    syncProc.running = true
  }

  Component.onCompleted: syncFromSystem()
  onKeepAwakeChanged: if (keepAwake) Qt.callLater(root.evaluateBatteryRule)

  visible: true
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  ShellIpc {
    target: "ab.lid-keep-awake"

    function toggle(): string {
      root.toggleKeepAwake()
      return "toggling"
    }

    function status(): string {
      return JSON.stringify({
        keepAwake: root.keepAwake,
        busy: root.busy,
        batteryPresent: root.batteryPresent,
        batteryPercent: root.batteryPercent,
        discharging: root.discharging,
        batteryThreshold: root.batteryThreshold,
        belowThreshold: root.belowThreshold,
        lowBatterySuspended: root.lowBatterySuspended
      })
    }
  }

  Connections {
    target: UPower
    function onOnBatteryChanged() { root.evaluateBatteryRule() }
  }

  Connections {
    target: root.batteryDevice
    function onPercentageChanged() { root.evaluateBatteryRule() }
    function onStateChanged() { root.evaluateBatteryRule() }
  }

  // Covers closing the lid already below the threshold, after the last
  // percentage change. Runs only while on and below the threshold.
  Timer {
    interval: 30000
    running: root.keepAwake && root.belowThreshold
    repeat: true
    onTriggered: root.evaluateBatteryRule()
  }

  Process {
    id: syncProc
    onExited: function(exitCode) {
      if (!startProc.running && !stopProc.running)
        root.keepAwake = exitCode === 0
    }
  }

  Process {
    id: startProc
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.keepAwake = true
      } else {
        root.statusKey = "errorStart"
        root.syncFromSystem()
      }
    }
  }

  Process {
    id: stopProc
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.keepAwake = false
        root.lowBatterySuspended = false
      } else {
        root.statusKey = "errorStop"
        root.syncFromSystem()
      }
    }
  }

  Process {
    id: lidCheckProc
    command: ["omarchy-hw-laptop-closed"]
    onExited: function(exitCode) {
      var shouldSuspend = Model.shouldSuspend({
        enabled: root.keepAwake,
        lidClosed: exitCode === 0,
        percent: root.batteryPercent,
        discharging: root.discharging,
        threshold: root.batteryThreshold,
        alreadySuspended: root.lowBatterySuspended
      })
      if (!shouldSuspend) return
      root.lowBatterySuspended = true
      root.close()
      suspendProc.running = true
    }
  }

  Process {
    id: suspendProc
    // Fixed command, no interpolated text. Lock first (with the lid shut
    // Hyprland has usually locked already; this covers the race), then
    // suspend through logind so the usual sleep-lock inhibitors still run.
    command: ["/usr/bin/bash", "-c",
              "omarchy-system-lock >/dev/null 2>&1; exec /usr/bin/systemctl suspend"]
    onExited: function(exitCode) {
      if (exitCode !== 0) root.statusKey = "errorSuspend"
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // md-laptop (on) / md-laptop_off (off), tinted urgent-color while on.
    text: root.keepAwake ? "\u{F0322}" : "\u{F06E7}"
    active: root.keepAwake
    labelText: root.keepAwake && root.belowThreshold
      ? Commons.I18n.formatNumber(root.batteryPercent) + "%" : ""
    tooltipText: root.busy ? strings.t("busy")
      : root.keepAwake ? strings.t("tooltipOn") : strings.t("tooltipOff")
    onPressed: function(b) {
      if (b === Qt.RightButton) root.popupOpen = !root.popupOpen
      else root.toggleKeepAwake()
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(300))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(6)

      Text {
        textFormat: Text.PlainText
        text: strings.t("title")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }

      Text {
        textFormat: Text.PlainText
        text: root.keepAwake ? strings.t("statusOn") : strings.t("statusOff")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Text {
        textFormat: Text.PlainText
        text: !root.batteryPresent ? strings.t("batteryUnknown")
          : root.discharging
            ? strings.t("batteryDischarging").arg(Commons.I18n.formatNumber(root.batteryPercent))
            : strings.t("battery").arg(Commons.I18n.formatNumber(root.batteryPercent))
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Text {
        textFormat: Text.PlainText
        text: strings.t("rule").arg(Commons.I18n.formatNumber(root.batteryThreshold))
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        wrapMode: Text.Wrap
        width: parent.width
      }

      Text {
        visible: root.statusKey !== ""
        textFormat: Text.PlainText
        text: root.statusKey !== "" ? strings.t(root.statusKey) : ""
        color: Commons.Color.urgent
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      Text {
        textFormat: Text.PlainText
        text: strings.t("hint")
        color: Commons.Color.popups.text
        opacity: 0.7
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }
    }
  }
}
