<#
.SYNOPSIS
  Reboot loop: measures how often BOOX kills Voice Access right after boot (am_kill reason eac_enable_status_changed).
.DESCRIPTION
  Per boot: adb reboot, wait for boot_completed + SettleSeconds, read the boot log and Voice Access's state.
  boots.log gets one line per boot; boot_N_events.txt the relevant log lines; boot_N_full.txt the whole log
  for boots where Voice Access was killed or broken. Settings are kept constant between boots: if the background
  setting or button dropped out, it is logged and put back (Set-VoiceAccessFixes.ps1).
  Runs until -Count boots are done (0 = until stopped with Ctrl+C). Keep the Go on the charger and unused.
  BOOX's sweep is a race with Voice Access's start, so the kill only happens on some boots.
#>
param([int]$Count = 0, [int]$SettleSeconds = 60, [int]$BetweenSeconds = 0, [int]$FailWaitSeconds = 180, [string]$OutDir = "$PSScriptRoot\..\logs\bootkill_$(Get-Date -Format 'yyyyMMdd_HHmm')")
. "$PSScriptRoot\..\lib\common.ps1"
Assert-Go
New-Item -ItemType Directory -Force $OutDir | Out-Null
$va = $VoiceAccess; $log = "$OutDir\boots.log"
function W($m) { "$(Get-Date -Format 'HH:mm:ss') $m" | Tee-Object -Append -FilePath $log }

function Get-VaState {
  $r = Invoke-GoShell "echo pid=`$(pidof $va); echo crashed=`$(dumpsys accessibility | grep 'Crashed services' | grep -c JustSpeak); echo bound=`$(dumpsys accessibility | sed -n '/Bound services/,/Enabled services/p' | grep -c 'label=Voice Access'); echo button=`$(settings get secure accessibility_button_targets | grep -c voiceaccess); echo enabled=`$(settings get secure enabled_accessibility_services | grep -c voiceaccess); echo uid=`$(cmd appops get --uid $va RUN_ANY_IN_BACKGROUND 2>/dev/null | grep 'Uid mode' | grep -oE '[a-z]+$' || echo default); echo pkg=`$(cmd appops get $va RUN_ANY_IN_BACKGROUND | grep -v 'Uid mode' | grep -oE ': [a-z]+' | head -1 | cut -c3-)"
  $h = [ordered]@{}; foreach ($l in $r) { if ($l -match '^(\w+)=(.*)$') { $h[$matches[1]] = $matches[2].Trim() } }; $h
}

W "=== boot-kill test started (count=$Count, settle=$SettleSeconds s), writing to $OutDir"
$n = 0; $kills = 0; $broken = 0; $sweeps = 0
while ($Count -eq 0 -or $n -lt $Count) {
  $n++
  $before = "$(Invoke-GoShell "cmd appops get --uid $va RUN_ANY_IN_BACKGROUND 2>/dev/null | grep 'Uid mode' | grep -oE '[a-z]+$' || echo default")".Trim()
  & $Adb -s $Serial reboot 2>&1 | Out-Null
  Start-Sleep 15
  $t0 = Get-Date
  & $Adb -s $Serial wait-for-device 2>&1 | Out-Null
  # poll boot state + uid mode every second until boot_completed + settle; log every change with the Go's own clock
  $trace = [Collections.Generic.List[string]]::new(); $prev = ''; $doneAt = $null
  while ($true) {
    $p = "$(Invoke-GoShell "echo `$(date +%H:%M:%S.%N | cut -c1-12) boot_completed=`$(getprop sys.boot_completed) uid=`$(cmd appops get --uid $va RUN_ANY_IN_BACKGROUND 2>/dev/null | grep 'Uid mode' | grep -oE '[a-z]+$' || echo default) va=`$(pidof $va)" 2>$null)".Trim()
    $state = $p -replace '^\S+ ', '' -replace 'va=\d+', 'va=running'
    if ($state -ne $prev) { $trace.Add($p); $prev = $state }
    if (-not $doneAt -and $p -match 'boot_completed=1') { $doneAt = Get-Date }
    if ($doneAt -and ((Get-Date) - $doneAt).TotalSeconds -ge $SettleSeconds) { break }
    if (((Get-Date) - $t0).TotalMinutes -gt 10) { break }
    Start-Sleep -Milliseconds 700
  }
  if (-not $doneAt) { W "boot ${n}: did not finish booting within 10 min - stopping"; break }

  $full = "$OutDir\boot_${n}_full.txt"
  cmd /c "`"$Adb`" -s $Serial exec-out logcat -d -b all -v threadtime > `"$full`""
  $lines = Get-Content $full -Encoding UTF8
  $ev = @($lines | Where-Object { $_ -match 'am_kill|am_proc_start|Killing .*: eac|RxEACUtils|Crashed|BadToken|FATAL EXCEPTION|Perform shortcut failed|JustSpeakService.*(onError|shutdown)' })
  $ev | Set-Content "$OutDir\boot_${n}_events.txt" -Encoding UTF8
  $eacKills = @($ev | Where-Object { $_ -match 'am_kill' -and $_ -match 'eac_enable_status_changed' })
  $vaKilled = [bool]($eacKills | Where-Object { $_ -match [regex]::Escape($va) })
  $vaStart = ($ev | Where-Object { $_ -match 'am_proc_start' -and $_ -match [regex]::Escape($va) } | Select-Object -First 1) -replace '^\S+ (\S+).*', '$1'
  $sweep = ($eacKills | Select-Object -First 1) -replace '^\S+ (\S+).*', '$1'
  $firstEac = ($ev | Where-Object { $_ -match 'RxEACUtils' } | Select-Object -First 1) -replace '^\S+ (\S+).*', '$1'
  $killedApps = ($eacKills | ForEach-Object { ($_ -split ',')[2] }) -join ' '
  $s = Get-VaState
  $bad = ($s.pid -eq '') -or ($s.crashed -ne '0') -or ($s.bound -eq '0')
  if ($eacKills) { $sweeps++ }; if ($vaKilled) { $kills++ }; if ($bad) { $broken++ }
  W ("boot {0}: {1}  VA start {2}, eac sweep {3} [{4}], first RxEAC {5}; now pid={6} bound={7} crashed={8} button={9} uid={10} pkg={11}" -f $n,
    $(if ($bad) { 'VA BROKEN' } elseif ($vaKilled) { 'killed, recovered' } else { 'not killed' }), $vaStart, $(if ($sweep) { $sweep } else { '-' }), $killedApps, $firstEac,
    $s.pid, $s.bound, $s.crashed, $s.button, $s.uid, $s.pkg)
  W "   uid before reboot: $before"; $trace | ForEach-Object { W "   trace $_" }
  # full logs of good boots are kept too (needed to compare good and bad boots)
  if ($bad) {
    # broken: capture the live state now, then again after a wait, to see whether Android ever recovers on its own
    foreach ($round in 'now', 'later') {
      if ($round -eq 'later') { W "   waiting $FailWaitSeconds s before the second capture"; Start-Sleep $FailWaitSeconds }
      foreach ($c in @('dumpsys accessibility', "dumpsys activity services $va", "dumpsys activity processes $va", "dumpsys package $va", 'dumpsys window windows', "dumpsys power", 'uptime')) {
        $f = "$OutDir\boot_${n}_${round}_$(($c -replace '[^a-z]+', '_').Trim('_')).txt"
        cmd /c "`"$Adb`" -s $Serial exec-out $c > `"$f`""
      }
      cmd /c "`"$Adb`" -s $Serial exec-out logcat -d -b all -v threadtime > `"$OutDir\boot_${n}_${round}_logcat.txt`""
      $s2 = Get-VaState
      W "   $round : pid=$($s2.pid) bound=$($s2.bound) crashed=$($s2.crashed)"
    }
  } elseif ($BetweenSeconds) { Start-Sleep $BetweenSeconds }

  if ($s.uid -eq 'ignore' -or $s.pkg -ne 'allow' -or $s.button -ne '1' -or $s.enabled -ne '1') {
    W "   settings drifted - restoring:"; & "$PSScriptRoot\..\fixes\Set-VoiceAccessFixes.ps1" | Where-Object { $_ -match 'FIXED|FAILED' } | ForEach-Object { W "   $_" }
  }
  W ("   totals after {0} boots: VA killed at boot {1}, VA NOT WORKING afterwards {2}, boots with an eac sweep {3}" -f $n, $kills, $broken, $sweeps)
}
