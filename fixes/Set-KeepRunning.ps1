<#
.SYNOPSIS
  Protects an app from being stopped or restricted by Boox and Android. Idempotent; -CheckOnly to just look.
.DESCRIPTION
  For apps that must run all the time (Voice Access, the MacroDroid keep-awake helper):
  - Boox per-app optimisation off: otherwise Boox kills the app at every boot (eac_enable_status_changed)
  - Boox "stay active in the background" on (fullPMAccess): otherwise Boox resets RUN_ANY_IN_BACKGROUND to
    ignore at every boot and refuses the app's wakelocks
  - Boox stay-active time unlimited (fullPMAccessTimeout -1): otherwise Boox's ApplicationFreezeController
    force-stops the app after 5 min in the background - and every force-stop of any app also clears the
    Voice Access button (Android 15 bug in AccessibilityManagerService.onPackagesForceStoppedLocked)
  - battery optimisation exception, RUN_ANY_IN_BACKGROUND allow (uid and package)
  Changing the Boox settings makes Boox restart the app once ("killAppForConfigChange", a force-stop): reopen
  the app afterwards if it doesn't come back, and run Set-VoiceAccessFixes.ps1 to restore the button.
  Not settable over ADB: Boox autostart («Настройки автозагрузки») - switch it on by hand for helper apps.
#>
param([Parameter(Mandatory)][string]$Package, [switch]$CheckOnly)
. "$PSScriptRoot\..\lib\common.ps1"
Assert-Go
if (-not (Invoke-GoShell "pm path $Package")) { throw "$Package is not installed" }

function Step($name, [scriptblock]$get, $want, [scriptblock]$set) {
  $cur = "$(& $get)".Trim()
  if ($cur -eq $want) { "  ok       $name = $cur"; return }
  if ($CheckOnly) { "  WRONG    $name = '$cur' (should be '$want')"; return }
  & $set | Out-Null
  $new = "$(& $get)".Trim()
  "  {0,-8} $name : '$cur' -> '$new'" -f $(if ($new -eq $want) { 'FIXED' } else { 'FAILED' })
}
function Get-Oec {
  $l = (& $Adb -s $Serial exec-out dumpsys oec_service) | Where-Object { $_ -like "EACAppConfig:$Package{*" } | Select-Object -First 1
  if (-not $l) { return 'no Boox config' }
  $o = $l.Substring($l.IndexOf('{')) | ConvertFrom-Json -Depth 100
  "optimisation=$($o.enable) stayActive=$($o.extraConfig.fullPMAccess) time=$($o.extraConfig.fullPMAccessTimeout)"
}

"$Package :"
Step 'Boox: optimisation off, stay active on, unlimited' { Get-Oec } 'optimisation=False stayActive=True time=-1' {
  & "$PSScriptRoot\Set-BooxAppOptimization.ps1" -Package $Package -NoFollowUp | Out-Null; Start-Sleep 3 }
Step 'battery whitelist' { if (Invoke-GoShell "dumpsys deviceidle whitelist" | Select-String ",$Package,") { 'yes' } else { 'no' } } 'yes' { Invoke-GoShell "dumpsys deviceidle whitelist +$Package" }
Step 'RUN_ANY_IN_BACKGROUND (uid)' { $u = Invoke-GoShell "cmd appops get --uid $Package RUN_ANY_IN_BACKGROUND" | Select-String 'Uid mode'; if ($u) { "$u" -replace '.*: ', '' -replace ';.*', '' } else { 'allow' } } 'allow' { Invoke-GoShell "cmd appops set --uid $Package RUN_ANY_IN_BACKGROUND allow" }
Step 'RUN_ANY_IN_BACKGROUND (pkg)' { $p = Invoke-GoShell "cmd appops get $Package RUN_ANY_IN_BACKGROUND" | Select-String -NotMatch 'Uid mode|No operations|Default mode' | Select-Object -First 1; if ($p) { "$p" -replace '.*: ', '' -replace ';.*', '' } else { 'allow' } } 'allow' { Invoke-GoShell "cmd appops set $Package RUN_ANY_IN_BACKGROUND allow" }
# Boox's wakelock check uses a cached "full PM access" list (PMBundle). It is rebuilt at boot from the configs
# above, and otherwise only updated when the app's RUN_ANY_IN_BACKGROUND op changes (OnyxAppOpsHelper ->
# UpdateFullPMPkgsAction: allowed = on the list). Flip the op once so the new setting counts without a reboot.
if (-not $CheckOnly) {
  Invoke-GoShell "cmd appops set $Package RUN_ANY_IN_BACKGROUND ignore; sleep 1; cmd appops set $Package RUN_ANY_IN_BACKGROUND allow" | Out-Null
  "  refreshed Boox's wakelock allow list (background setting toggled ignore -> allow)"
}
"  process: " + $(if ($p = "$(Invoke-GoShell "pidof $Package")".Trim()) { "running (pid $p)" } else { 'NOT running - open the app once' })
