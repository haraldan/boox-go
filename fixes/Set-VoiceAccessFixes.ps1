<#
.SYNOPSIS
  Keeps Voice Access alive on the Boox Go and restores its on-screen button. Safe to run any time (idempotent).
.DESCRIPTION
  Checks every setting, prints its state, and changes only what differs. Use -CheckOnly to just look.
  Never force-stops anything: force-stopping ANY app makes Android re-check accessibility shortcuts and
  clear the Voice Access button.

  Prerequisite after a factory reset: install Voice Access and go through its own setup once
  (microphone permission etc.). This script does not replace that.
#>
param([switch]$CheckOnly)
. "$PSScriptRoot\..\lib\common.ps1"
Assert-Go
$va = $VoiceAccess

function Step($name, [scriptblock]$get, $want, [scriptblock]$set) {
  $cur = "$(& $get)".Trim()
  if ($cur -eq $want) { "  ok       $name = $cur"; return }
  if ($CheckOnly) { "  WRONG    $name = '$cur' (should be '$want')"; return }
  & $set | Out-Null
  $new = "$(& $get)".Trim()
  "  {0,-8} $name : '$cur' -> '$new'" -f $(if ($new -eq $want) { 'FIXED' } else { 'FAILED' })
}

if (-not (Invoke-GoShell "pm path $va")) { throw 'Voice Access is not installed. Install it and complete its setup first.' }

"Voice Access background protection:"
# Battery optimisation exception (Settings > Apps > Voice Access > Battery > Unrestricted)
Step 'battery whitelist' { if (Invoke-GoShell "dumpsys deviceidle whitelist" | Select-String ",$va,") { 'yes' } else { 'no' } } 'yes' { Invoke-GoShell "dumpsys deviceidle whitelist +$va" }
# "Background restriction": the uid mode had silently gone back to 'ignore' once, so set both
Step 'RUN_ANY_IN_BACKGROUND (uid)' { (Invoke-GoShell "cmd appops get --uid $va RUN_ANY_IN_BACKGROUND") -replace '.*: ', '' -replace ';.*', '' } 'allow' { Invoke-GoShell "cmd appops set --uid $va RUN_ANY_IN_BACKGROUND allow" }
Step 'RUN_ANY_IN_BACKGROUND (pkg)' { (Invoke-GoShell "cmd appops get $va RUN_ANY_IN_BACKGROUND" | Select-String -NotMatch 'Uid mode' | Select-Object -First 1) -replace '.*: ', '' -replace ';.*', '' } 'allow' { Invoke-GoShell "cmd appops set $va RUN_ANY_IN_BACKGROUND allow" }
# Boox: «Не приостанавливать приложения, работающие в фоновом режиме» = 1 (on = protective)
Step 'freeze_inactive_detect_include_foreground_service' { Invoke-GoShell 'settings get global freeze_inactive_detect_include_foreground_service' } '1' { Invoke-GoShell 'settings put global freeze_inactive_detect_include_foreground_service 1' }

"Boox per-app optimisation (stops the boot kill and the boot reset to ignore):"
function Get-OecValues { $l = (& $Adb -s $Serial exec-out dumpsys oec_service) | Where-Object { $_ -like "EACAppConfig:$va{*" } | Select-Object -First 1
  if (-not $l) { return 'no config' }; $o = $l.Substring($l.IndexOf('{')) | ConvertFrom-Json -Depth 100; "optimisation=$($o.enable) stayActive=$($o.extraConfig.fullPMAccess)" }
Step 'Boox optimisation off, stay active on' { Get-OecValues } 'optimisation=False stayActive=True' { & "$PSScriptRoot\Set-BooxAppOptimization.ps1" -NoFollowUp | Out-Null; Start-Sleep 3 }
"Accessibility service and button:"
function Add-ToList([string]$key) {
  $cur = "$(Invoke-GoShell "settings get secure $key")".Trim()
  $items = @($cur -split ':' | Where-Object { $_ -and $_ -ne 'null' })
  if ($items -notcontains $VoiceAccessService) { $items += $VoiceAccessService }
  Invoke-GoShell "settings put secure $key $(ConvertTo-ShQuoted ($items -join ':'))"
}
Step 'Voice Access service enabled' { if ("$(Invoke-GoShell 'settings get secure enabled_accessibility_services')" -match [regex]::Escape($VoiceAccessService)) { 'yes' } else { 'no' } } 'yes' { Add-ToList enabled_accessibility_services; Invoke-GoShell 'settings put secure accessibility_enabled 1' }
# «Быстрый запуск функции Voice Access» = floating accessibility button
Step 'button target (Быстрый запуск)' { if ("$(Invoke-GoShell 'settings get secure accessibility_button_targets')" -match [regex]::Escape($VoiceAccessService)) { 'yes' } else { 'no' } } 'yes' { Add-ToList accessibility_button_targets }
Step 'button mode (1 = floating)' { Invoke-GoShell 'settings get secure accessibility_button_mode' } '1' { Invoke-GoShell 'settings put secure accessibility_button_mode 1' }

# Keep-awake helper: MacroDroid holds a partial wakelock while the screen is on, so Boox can't suspend the Go in
# the 2 s gaps when Voice Access restarts its microphone (it would stay deaf until the next touch).
$helper = 'com.arlosoft.macrodroid'
if (Invoke-GoShell "pm path $helper") { ""; "Keep-awake helper (MacroDroid):"; & "$PSScriptRoot\Set-KeepRunning.ps1" -Package $helper -CheckOnly:$CheckOnly | Select-Object -Skip 1 }
else { ""; "Keep-awake helper MacroDroid NOT installed - Voice Access can go deaf after 30 s of silence while reading unplugged (see README)" }

"Voice Access process: " + $(if ($p = "$(Invoke-GoShell "pidof $va")".Trim()) { "running (pid $p)" } else { 'NOT running - open Voice Access once' })
""
"Not readable from Android settings, check by hand on the Go:"
"  - Boox freeze («Заморозка» / app freeze) main switch: OFF (not needed for the boot kill, but keep it off)"
"  - Automatic shutdown in power settings: as you want it"
