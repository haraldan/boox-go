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
   - Install **MacroDroid**, set up the keep-awake macros ([below](#macrodroid-keep-awake-helper)) and switch on
     Boox autostart for it.
   - Turn **Boox app freeze off** (main switch - not settable over ADB).
   - Set the global reading font to **Noto Serif CJK**.
4. `fixes\Set-VoiceAccessFixes.ps1` (`-CheckOnly` first to see the state) - protects Voice Access and
   MacroDroid from Boox and Android, restores the Voice Access service and button.
5. `library\Clear-BookFonts.ps1` (dry run), then `-Execute` - removes the per-book fonts and private themes
   the backup restore brings back. Then delete `/sdcard/fonts` if the custom fonts came back.

**Quick repairs**
- Voice Access button gone: run `Set-VoiceAccessFixes.ps1`, or switch «Быстрый запуск функции Voice Access» back on.
- Voice Access dead after switching the Go on: open the Voice Access app from the app list, wait a few seconds,
  go back (don't tap "Turn on Voice Access"). Shouldn't happen any more with the fixes below.
- After the Optimize panel's Reset, "Cloud config" or a firmware update: run `Set-VoiceAccessFixes.ps1 -CheckOnly`.

## Voice Access killed at boot

- Boox's `OECService` kills every running app with Boox per-app optimisation on, once per boot
  (`am_kill` reason `eac_enable_status_changed`, ~0.5-1 s after Android starts Voice Access).
- Usually Android restarts it a second later. If the kill lands before the accessibility service is created,
  Android leaves it "Binding" forever (about 1 boot in 6) until a reboot or until the app is opened.
- At boot Boox also sets `RUN_ANY_IN_BACKGROUND` to `ignore` for optimised apps without "stay active"
  (`fullPMAccess`). The panel's "Unlimited" only sets the time limit, not `fullPMAccess`.
- **Fix:** `fixes\Set-BooxAppOptimization.ps1` sets optimisation off, `fullPMAccess` on and an unlimited time
  directly through `service call oec_service 12` (the Go's Optimize panel has no master switch). Stored
  persistently; verified on 11 boots: no kill, background setting not reset.

## Voice Access going deaf while reading

Unplugged, reading without speaking: Voice Access stops reacting until the screen is touched.

- After 30 s without speech the recognizer ends the session (`NO_SPEECH_DETECTED`) and Voice Access reopens the
  microphone ~2.15 s later. Not configurable.
- Boox's power manager lets the system really suspend while the e-ink screen stays on, 3 s after the last touch
  (`sys.onyx.idledelay`), whenever no wakelock is held. The microphone's wakelock is gone during the gap; if the
  suspend wins the race, Voice Access's restart timer is frozen until something wakes the Go.
- Not reproducible on USB: the USB controller and charging keep the kernel from suspending.
- **Fix:** the MacroDroid keep-awake helper below.

## MacroDroid keep-awake helper

Keeps the processor awake (not the screen) while the screen is on; released when the screen goes off, so the Go
still reaches deep sleep.

1. Install **MacroDroid** (Play Store), open it once, allow its battery-optimisation exemption if asked.
2. Boox app management: switch on **autostart** («Настройки автозагрузки») for MacroDroid.
3. **Macro 1 - "Keep awake while the screen is on"**
   - Triggers: *Screen On* (Device Events; search "screen"), *Device Boot* (after a boot the screen is already
     on, so *Screen On* doesn't fire), *Regular Interval: every 30 minutes* (renews before Boox's 90-minute
     wakelock limit).
   - Actions, in this order: *Keep Device Awake → Disable* (drops a wakelock Boox may have ended silently), then
     *Keep Device Awake → Enable* with **"Screen off"** (CPU only). Not "Screen on"/"Screen dim" - those keep the
     screen on and the Go never sleeps.
   - Constraint: *Screen On* - otherwise the 30-minute trigger grabs the wakelock while the Go sleeps.
4. **Macro 2 - "Release when the screen goes off"**: trigger *Screen Off*, action *Keep Device Awake → Disable*.
5. With the Go plugged in, run `fixes\Set-VoiceAccessFixes.ps1`. Boox refuses wakelocks of apps without
   "stay active" (`WakeLock tag:macrodroid:keepawakeaction ... is forbidden`); the script sets it, plus the other
   protection, and refreshes Boox's cached allow list (rebuilt otherwise only at boot).

**Check** (plugged in, screen on): `adb shell "dumpsys power | grep keepawake"` shows
`PARTIAL_WAKE_LOCK 'macrodroid:keepawakeaction'`; with the screen off it must be gone.

## Voice Access button disappearing

Android 15 bug (`AccessibilityManagerService.onPackagesForceStoppedLocked`): when **any** app is force-stopped,
the button targets of all services that use the accessibility button are removed. Force-stops come from
"Force stop" in app info, `am force-stop`, and Boox's freeze controller, which force-stops apps 5 min after they
go to the background unless their stay-active time is unlimited. The protected apps are exempt; other apps can
still trigger it.

## Other findings

- `freeze_inactive_detect_include_foreground_service` = «Не приостанавливать приложения, работающие в фоновом
  режиме»; 1 = on = protective.
- Boox autostart changes neither the boot kill nor the background reset.
- "Stay awake while plugged in" for USB does nothing: the Go reports AC power on USB.
- Automatic shutdown (`auto_poweroff_timeout`) reboots the Go after longer breaks.

## Library database notes

Provider `content://com.onyx.content.database.ContentProvider`, tables `Metadata`, `Annotation`, `Bookmark`.

- A moved file needs `nativeAbsolutePath`, `location`, `nocasePath` and `idString` changed together
  (plus the `mv`); a rescan instead creates a new entry and the old one gets `status=1` (missing).
- `content update --bind name:s:VALUE`: escape `\` -> `\\` first, then `:` -> `\:`. Wrong order or missing
  escapes silently corrupt the value. `lib\library.ps1` does this and the scripts verify after writing.
- The page a book opens at comes from `current_page_position_v2/_v3` in `extraAttributes`, not from
  `progress` - restore both. Close the book first (an open book writes its state back on close).
- Theme: `theme_style_id` `text_reflow_origin` = shared «Исходный», `doc_private_<uuid>` = private per-book
  theme. Font override: `font_face_mapping`, `fontPath`.

## Layout

| Path | What |
| --- | --- |
| `fixes\Set-VoiceAccessFixes.ps1` | Everything for Voice Access and MacroDroid; idempotent, `-CheckOnly` |
| `fixes\Set-KeepRunning.ps1` | Boox + Android protection for any app that must keep running |
| `fixes\Set-BooxAppOptimization.ps1` | Boox per-app optimisation / stay active / time limit via `oec_service`, backup + `-Restore` |
| `backups\oec\` | Boox optimisation configs saved before each change |
| `library\Backup-Library.ps1` | Dumps Metadata/Annotation/Bookmark + book file list to `%USERPROFILE%\Boox-Go-backup\<date>` |
| `library\Clear-BookFonts.ps1` | Removes per-book fonts and private themes (dry run unless `-Execute`) |
| `library\Find-Book.ps1` | Look up books by path/title or a SQL where clause |
| `library\Set-BookFields.ps1` | Write fields of one entry (e.g. progress) with escaping, then verify |
| `lib\common.ps1`, `lib\library.ps1` | Shared ADB and database helpers |
| `diagnostics\Save-LogOnConnect.ps1` | Saves the full log the moment the Go is plugged in (for unplugged tests) |
| `diagnostics\Test-BootKill.ps1` | Reboot loop: Boox kill at boot, Voice Access state, background-setting trace |
| `diagnostics\Watch-Listening.ps1` | Voice Access microphone/process/power state every 2 s (keeps the Go awake) |
| `diagnostics\Watch-Accessibility.ps1` | Settings watcher with snapshots on accessibility changes |
| `diagnostics\Record-Logcat.ps1` | Continuous full logcat to the PC |
| `diagnostics\Test-SleepCycles.ps1` | Sleep / deep sleep / wake test |
| `device-helpers\` | One-off scripts from the Go's `/data/local/tmp`, kept as examples |

Logs go to `logs\` (ignored by git).
