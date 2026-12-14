// Pure battery/lid rule logic, kept free of QML so it can be unit-tested
// with node (see README.md). The widget feeds it live UPower readings.

function batteryPercentage(device) {
  if (!device || !device.isPresent) return -1
  return Math.round(Number(device.percentage || 0) * 100)
}

// Read the battery's own state, not UPower.onBattery: a dock or charger that
// supplies less than the machine draws keeps onBattery false while the
// battery drains (same reasoning as the built-in battery service).
function isDischarging(device, dischargingState) {
  return !!(device && device.isPresent && device.state === dischargingState)
}

// Suspend only when every part of the rule holds:
//   plugin on, lid shut, battery discharging, below threshold, and not
//   already suspended for this discharge below the threshold (the latch
//   stops a wake-at-14% -> suspend-again loop; the widget re-arms it once
//   the battery is back at/above the threshold or charging).
function shouldSuspend(state) {
  if (!state) return false
  var percent = Number(state.percent)
  var threshold = Number(state.threshold)
  return !!(state.enabled && state.lidClosed && state.discharging
    && percent >= 0 && percent < threshold && !state.alreadySuspended)
}

if (typeof module !== "undefined") {
  module.exports = {
    batteryPercentage: batteryPercentage,
    isDischarging: isDischarging,
    shouldSuspend: shouldSuspend
  }
}
