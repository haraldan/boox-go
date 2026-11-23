# Boox Go 10.3 setup and fixes

Scripts to re-apply my fixes to the Boox Go 10.3 (Android 15, firmware 4.2) after a factory reset or a
backup restore, plus the tools used to diagnose the problems. Everything runs from Windows PowerShell over
ADB (`%USERPROFILE%\platform-tools\adb.exe`, device serial `83af2d80`; override with `BOOX_ADB` /
`BOOX_SERIAL`). The Go needs USB debugging on and this PC allowed.

## After a factory reset

1. **Before the reset:** make a Boox backup (Settings > Backup, gives a `.booxc`) and run
   `library\Backup-Library.ps1` for text dumps of the library database.
2. Set up the Go, restore the `.booxc` backup, copy the books back to `/sdcard/Books`, rescan the library.
3. By hand on the Go:
   - Install **Voice Access** and complete its own setup (microphone permission etc.).
   - Install **MacroDroid** and set up the two keep-awake macros (see
     [MacroDroid keep-awake helper](#macrodroid-keep-awake-helper)); switch on Boox autostart for it.
   - Turn **Boox app freeze off** (main switch - not readable or settable over ADB).
   - Set the global reading font to **Noto Serif CJK**.
   - Automatic shutdown in the power settings: as wanted.
4. `fixes\Set-VoiceAccessFixes.ps1` - Boox per-app optimisation off + "stay active" on for Voice Access
   (via `Set-BooxAppOptimization.ps1`), battery exception, background "allow", freeze exclusion,
   accessibility service and its floating button; the same Boox/Android protection for MacroDroid
   (via `Set-KeepRunning.ps1`). Run with `-CheckOnly` first to see the state.
5. `library\Clear-BookFonts.ps1` (dry run), then `-Execute` - removes the per-book fonts and private themes
   the backup restore brings back. Then delete `/sdcard/fonts` if the custom fonts came back.

`Set-VoiceAccessFixes.ps1` is also the quick repair when the Voice Access button disappears.

**If Voice Access is dead after switching the Go on** (button does nothing): open the Voice Access app from
the app list, wait a few seconds, go back. Don't tap "Turn on Voice Access" - just opening the app starts the
stuck service. With the optimisation fix in place this should no longer be needed.

## Voice Access dying at boot (solved 2026-11-23)

Found from boot-loop tests (`diagnostics\Test-BootKill.ps1`) and the decompiled firmware
(Boox `framework.jar`, `android.onyx.optimization.*`):

- **The kill:** Boox's `OECService` starts disabled at every boot; when the Boox launcher (`com.onyx`)
  enables it, `eacEnableStatusChangedImpl()` kills every running app whose Boox per-app optimisation is on
  (`supportEAC && enable`; only the current keyboard and System UI are spared) - `am_kill` reason
  `eac_enable_status_changed`, preceded by a harmless "Unable to freeze binder". It hit Voice Access on
  every tested boot in which Voice Access was running (about 30), ~0.5-1 s after Android started it.
- **Why Voice Access sometimes stayed dead:** a race. Killed after its accessibility service was created,
  Android restarts it 1 s later ("Scheduling restart of crashed service"). Killed slightly earlier, Android
  keeps the service "pending" for a process it never starts - accessibility shows it as "Binding" forever
  (5 of those boots; still dead 30 min later). Opening the app starts the process and the pending service.
  Toggling it in Settings in that state crashed it (BadTokenException) once.
- **The background reset:** at boot `EACPMImpl.initAppForceStandBy()` sets the `RUN_ANY_IN_BACKGROUND` uid mode
  of every optimised app to `ignore` unless its per-app "Stay active in the background" (`fullPMAccess`) is on.
  "Unlimited" in the panel only sets the timeout (`fullPMAccessTimeout=-1`), not `fullPMAccess`.
- **The fix:** `fixes\Set-BooxAppOptimization.ps1` sets Voice Access's config to `enable=false`,
  `fullPMAccess=true` through `service call oec_service 12` (the Go's Optimize panel shows no master switch).
  Stored persistently; first boot after it: no kill, uid mode stayed unset. The panel's Reset or "Cloud config"
  may undo it - `Set-VoiceAccessFixes.ps1 -CheckOnly` shows it.
- Boox autostart and "Stay active: Unlimited" change neither the kill nor the reset.

## Voice Access going deaf while reading (solved 2026-11-23)

Symptom: unplugged, while reading without speaking, Voice Access stops reacting; any touch brings it back.

- After 30 s without speech, Google's recognizer ends the session (`NO_SPEECH_DETECTED`) and Voice Access
  reopens the microphone 2.1-2.2 s later. Not configurable (the Voice Access "stop after 30 s" option is something else).
- Boox's power manager (`OnyxPowerManager`, idle delay `sys.onyx.idledelay` = 3000 ms after the last touch) lets the
  system really suspend (s2idle, "Freezing user space processes") while the e-ink screen stays on, as soon as no
  wakelock is held. The microphone's `AudioIn` wakelock is gone during the 2 s gap; if the suspend wins the race
  (seen 2.06 s after the mic closed), Voice Access's restart timer is frozen and it stays deaf until a wake-up.
- On USB the kernel never really suspends (wakeup sources `a600000.ssusb`, `onyx_charging_lock`), so it can't be
  reproduced plugged in.
- **Fix:** MacroDroid holds a `PARTIAL_WAKE_LOCK` while the screen is on - see
  [MacroDroid keep-awake helper](#macrodroid-keep-awake-helper).
- Boox refuses wakelocks unless the app has "stay active" (`fullPMAccess`); its cached list is rebuilt at boot or when
  the app's `RUN_ANY_IN_BACKGROUND` op changes. `fixes\Set-KeepRunning.ps1` sets everything for MacroDroid
  (also called from `Set-VoiceAccessFixes.ps1`).

## MacroDroid keep-awake helper

Keeps the processor awake (not the screen) while the screen is on, so Boox can't suspend the Go in the 2 s gaps
when Voice Access restarts its microphone. Released when the screen goes off, so the Go still reaches deep sleep.

1. Install **MacroDroid** (Play Store) and open it once; allow its battery-optimisation exemption if asked.
2. Boox app management: switch on **autostart** («Настройки автозагрузки») for MacroDroid (not settable over ADB).
3. **Macro 1 - "Keep awake while the screen is on"**
   - Triggers:
     - *Screen On* (Device Events; search "screen")
     - *Device Boot* - after a boot the screen is already on, so *Screen On* never fires
     - *Regular Interval: every 30 minutes* - renews the wakelock before Boox's 90-minute limit
   - Actions, in this order:
     1. *Keep Device Awake → Disable* - releases a wakelock Boox may have silently ended, so the next step
        really acquires a new one
     2. *Keep Device Awake → Enable*, option **"Screen off"** = `PARTIAL_WAKE_LOCK`, CPU only. Not "Screen on" or
        "Screen dim": those keep the screen on and the Go would never go to sleep.
   - Constraint: *Screen On* - otherwise the 30-minute trigger would grab the wakelock while the Go sleeps and keep
     it out of deep sleep until morning.
4. **Macro 2 - "Release when the screen goes off"**
   - Trigger: *Screen Off*
   - Action: *Keep Device Awake → Disable*
5. With the Go plugged in, run `fixes\Set-VoiceAccessFixes.ps1`. It gives MacroDroid the Boox/Android protection
   (`Set-KeepRunning.ps1`): optimisation off, stay active on with unlimited time, battery exception, background
   "allow", and refreshes Boox's wakelock allow list. Without it Boox logs
   `WakeLock tag:macrodroid:keepawakeaction from [com.arlosoft.macrodroid] is forbidden`.

**Check** (Go plugged in, screen on):
`adb shell "dumpsys power | grep keepawake"` shows `PARTIAL_WAKE_LOCK 'macrodroid:keepawakeaction'`; with the screen
off it must be gone (`dumpsys power | sed -n '/Wake Lock Log/,/^$/p'` shows ACQ on screen on, REL on screen off).
Verified 2026-11-23: released 27 ms after screen off, re-acquired 31 ms after screen on, taken right after boot,
deep sleep (`ONYX_PM_STATE ... mem[3]`) reached with the screen off.

## The Voice Access button disappearing

Android 15 bug (`AccessibilityManagerService.onPackagesForceStoppedLocked`): when **any** app is force-stopped,
every button target of a service that requests the accessibility button is removed - not only the stopped app's.
Force-stops come from "Force stop" in app info, `am force-stop`, and Boox's `ApplicationFreezeController`, which
force-stops apps 5 min after they go to the background unless their stay-active time is unlimited. Restore with
`Set-VoiceAccessFixes.ps1` or switch «Быстрый запуск функции Voice Access» back on.

## What was wrong earlier (findings)

- **Voice Access button disappears:** it is Android's floating accessibility shortcut
  (`secure accessibility_button_targets`), not part of Voice Access. **Force-stopping any app** (e.g.
  `am force-stop`, "Force stop" in app info) makes Android re-check shortcuts and clear it - confirmed:
  NeoReader force-stopped 12:15:33, button cleared 12:15:34. Swiping an app away in recents does not.
  A user toggle in Settings also rewrites `enabled_accessibility_services`; a system clear touches only
  the button target - that is how the watcher tells them apart.
- **Voice Access killed:** 4 s after waking from Boox freeze sleep, system_server force-stopped Voice Access
  ("Unable to freeze binder"), Google TTS too. Fixed by turning Boox freeze off, adding Voice Access to the
  battery whitelist and setting `RUN_ANY_IN_BACKGROUND` to allow (its uid mode had silently gone back to
  `ignore`). Verified with 9 sleep/deep-sleep/wake cycles without a single failure.
- `freeze_inactive_detect_include_foreground_service` = «Не приостанавливать приложения, работающие в
  фоновом режиме»; **1 = on = protective**.
- Android's own app freezer is off (`use_freezer=false`); the freezing was Boox's.
- "Stay awake while plugged in" for USB (`stay_on_while_plugged_in=2`) does nothing: the Go reports
  AC power when on USB.

## Library database notes

Provider `content://com.onyx.content.database.ContentProvider`, tables `Metadata`, `Annotation`, `Bookmark`.

- A moved file needs `nativeAbsolutePath`, `location`, `nocasePath` and `idString` changed together
  (plus the `mv`); a rescan instead creates a new entry and the old one gets `status=1` (missing).
- `content update --bind name:s:VALUE`: escape `\` -> `\\` first, then `:` -> `\:`. Wrong order or missing
  escapes silently corrupt the value. `lib\library.ps1` does this and the scripts verify after writing.
- Long commands go through a pushed script (`Invoke-GoScript`), output is read through `exec-out` so
  Cyrillic text survives.
- The page a book opens at comes from `current_page_position_v2/_v3` in `extraAttributes`, not from
  `progress` - restore both. Close the book first (an open book writes its state back on close);
  never force-stop NeoReader (clears the Voice Access button).
- Theme: `theme_style_id` `text_reflow_origin` = shared «Исходный», `doc_private_<uuid>` = private per-book
  theme. Font override: `font_face_mapping`, `fontPath`.

## Layout

| Path | What |
| --- | --- |
| `fixes\Set-VoiceAccessFixes.ps1` | Voice Access background protection + button, idempotent, `-CheckOnly` |
| `fixes\Set-KeepRunning.ps1` | Boox + Android protection for any app that must keep running (used for MacroDroid) |
| `fixes\Set-BooxAppOptimization.ps1` | Boox per-app optimisation / "stay active" for any app via `oec_service`, backup + `-Restore` |
| `backups\oec\` | Saved Boox optimisation configs (JSON) from before each change |
| `library\Backup-Library.ps1` | Dumps Metadata/Annotation/Bookmark + book file list to `%USERPROFILE%\Boox-Go-backup\<date>` |
| `library\Clear-BookFonts.ps1` | Removes per-book fonts and private themes (dry run unless `-Execute`) |
| `library\Find-Book.ps1` | Look up books by path/title or a SQL where clause |
| `library\Set-BookFields.ps1` | Write fields of one entry (e.g. progress) with escaping, then verify |
| `lib\common.ps1`, `lib\library.ps1` | Shared ADB and database helpers |
| `diagnostics\Watch-Accessibility.ps1` | Read-only settings watcher with snapshots on accessibility changes |
| `diagnostics\Record-Logcat.ps1` | Continuous full logcat to the PC |
| `diagnostics\Test-SleepCycles.ps1` | Sleep / deep sleep / wake test with automatic diagnosis |
| `diagnostics\Watch-Listening.ps1` | Samples Voice Access's microphone, process and power state every 2 s (keeps the Go awake!) |
| `diagnostics\Save-LogOnConnect.ps1` | Saves the full log the moment the Go is plugged in (for unplugged tests) |
| `diagnostics\Test-BootKill.ps1` | Reboot loop: Boox kill at boot, Voice Access state, uid mode trace, captures of bad boots |
| `device-helpers\` | The one-off scripts that were left in `/data/local/tmp` on the Go, kept as examples |

Logs go to `logs\` (ignored by git).
