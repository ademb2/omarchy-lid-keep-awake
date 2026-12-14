# Lid Keep-Awake

A small Omarchy bar widget that toggles "keep running when the lid closes",
with a low-battery guard.

## Use

- **Left-click** the laptop icon in the bar to toggle it on/off. On = the
  screen-lock/clamshell lid handling still runs, but logind no longer
  suspends on lid-close. Off = stock behaviour (lid-close suspends on
  battery).
- **Right-click** opens a card with the current state, battery level, and
  the rule below.
- While on and **below 15% battery while discharging, if the lid is shut**,
  the machine locks and suspends instead of running until empty. The rule
  does not fire with the lid open, while charging/AC, while toggled off, or
  a second time for the same discharge (it re-arms once the battery is back
  at/above 15% or charging, so waking at 14% does not loop).
- IPC: `omarchy-shell ipc call ab.lid-keep-awake toggle` /
  `... status` (JSON) — handy for testing and scripts.

## How it works

No sudo, no system files. Toggling on starts a transient user service
holding a logind lid-switch inhibitor — the same mechanism Omarchy's own
`omarchy-system-lid-inhibit` uses for clamshell displays:

- `ab-lid-keep-awake.service` runs
  `systemd-inhibit --what=handle-lid-switch --mode=block ... sleep infinity`
- It is bound to `graphical-session.target`, so it ends at logout/reboot,
  and it survives a shell restart (the widget re-reads `is-active` on load,
  like `ab.sleep-timer` recovers its timers).
- Battery %/state come from UPower signals (no polling), plus a 30s timer
  that only runs while on and below the threshold — that covers closing the
  lid already below 15%, after the last percentage change.
- Lid state is asked of Omarchy's own `omarchy-hw-laptop-closed` one-shot
  at that moment; UPower/QML has no lid signal.
- The suspend itself is `omarchy-system-lock` then `systemctl suspend`, so
  the normal sleep-lock inhibitors still run.

Files: `manifest.json`, `BarWidget.qml`, `Model.js` (pure rule logic),
`i18n/en.json`.

## Validate / test

```bash
omarchy plugin validate ~/.config/omarchy/plugins/ab.lid-keep-awake
omarchy agent look plugin ~/.config/omarchy/plugins/ab.lid-keep-awake
omarchy agent look plugin ~/.config/omarchy/plugins/ab.lid-keep-awake --set keepAwake=true

# Rule logic without draining a real battery:
node -e '
const m = require(process.env.HOME + "/.config/omarchy/plugins/ab.lid-keep-awake/Model.js");
const cases = [
  [{enabled:true, lidClosed:true,  percent:14, discharging:true,  threshold:15, alreadySuspended:false}, true],
  [{enabled:true, lidClosed:false, percent:14, discharging:true,  threshold:15, alreadySuspended:false}, false],
  [{enabled:false,lidClosed:true,  percent:14, discharging:true,  threshold:15, alreadySuspended:false}, false],
  [{enabled:true, lidClosed:true,  percent:15, discharging:true,  threshold:15, alreadySuspended:false}, false],
  [{enabled:true, lidClosed:true,  percent:10, discharging:false, threshold:15, alreadySuspended:false}, false],
  [{enabled:true, lidClosed:true,  percent:14, discharging:true,  threshold:15, alreadySuspended:true},  false],
];
for (const [input, want] of cases) {
  const got = m.shouldSuspend(input);
  console.log(got === want ? "ok" : "FAIL", JSON.stringify(input), "=>", got);
}'
```

## Install / remove

Copy (or clone) this folder to `~/.config/omarchy/plugins/ab.lid-keep-awake/`,
then put it on the bar, e.g. next to the power widget:

```bash
omarchy bar put ab.lid-keep-awake --after omarchy.power
```

The live copy on the author's machine is that `~/.config/...` folder;
development happens in a separate checkout (`~/Projects/omarchy-plugins/`),
and files are copied over to the live folder to test.

To remove: toggle it **off** first (or run
`systemctl --user stop ab-lid-keep-awake.service`), take it off the bar,
then delete the folder.
