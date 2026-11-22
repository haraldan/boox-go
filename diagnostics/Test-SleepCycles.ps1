<#
.SYNOPSIS
  Sleep/wake endurance test for Voice Access. Read-only except for the wake key press.
.DESCRIPTION
  Per cycle: wait until the Go falls asleep on its own, leave it 4 min so it reaches deep sleep (kernel
  ONYX_PM_STATE "to mem"), check, wake it with KEYCODE_WAKEUP, check at +8 s and +28 s (the original
  Voice Access kill came 4 s after a wake), diff all settings against the previous cycle.
  On a new problem it saves diag_cycleN.txt + diag_cycleN_logcat.txt and keeps going; it follows a
  restarted Voice Access so later restarts are caught too. Repairs nothing. Stop with Ctrl+C.
  Set the Go's sleep timeout short (e.g. 5 min) and keep it plugged in.
#>
param([string]$OutDir = "$PSScriptRoot\..\logs\cycles_$(Get-Date -Format 'yyyyMMdd_HHmm')")
. "$PSScriptRoot\..\lib\common.ps1"
Assert-Go
New-Item -ItemType Directory -Force $OutDir | Out-Null
$va = $VoiceAccess; $log = "$OutDir\cycles.log"
function W($m) { "$(Get-Date -Format 'HH:mm:ss') $m" | Tee-Object -Append -FilePath $log }

function Get-Status {
  $r = Invoke-GoShell "echo pid=`$(pidof $va); echo enabled=`$(settings get secure enabled_accessibility_services | grep -c voiceaccess); echo button=`$(settings get secure accessibility_button_targets | grep -c voiceaccess); echo uidmode=`$(cmd appops get --uid $va RUN_ANY_IN_BACKGROUND 2>/dev/null | grep -oE 'RUN_ANY_IN_BACKGROUND: [a-z]+' | head -1 | cut -d' ' -f2); echo pkgmode=`$(cmd appops get $va RUN_ANY_IN_BACKGROUND | grep -v 'Uid mode' | grep -oE ': [a-z]+' | head -1 | cut -c3-); echo whitelist=`$(dumpsys deviceidle whitelist | grep -c voiceaccess); echo mic=`$(cmd appops get $va RECORD_AUDIO | grep -c running); echo wake=`$(dumpsys power | grep -oE 'mWakefulness=[A-Za-z]+' | cut -d= -f2)"
  $h = [ordered]@{}; foreach ($l in $r) { if ($l -match '^(\w+)=(.*)$') { $h[$matches[1]] = $matches[2].Trim() } }; $h
}
function Get-AllSettings {   # appops timestamps stripped so only real mode changes show up
  $r = Invoke-GoShell "for n in global secure system; do settings list `$n | sed `"s/^/`$n./`"; done; cmd appops get $va | sed -E 's/;.*$//; s/ \(running\)//' | sed 's/^/appops./'"
  $h = @{}; foreach ($l in $r) { $i = $l.IndexOf('='); if ($i -gt 0) { $h[$l.Substring(0, $i)] = $l.Substring($i + 1) } elseif ($l -like 'appops.*') { $h[$l] = '' } }; $h
}
function Save-Diag($tag) {
  $f = "$OutDir\diag_$tag.txt"
  foreach ($c in @("dumpsys accessibility", "dumpsys deviceidle", "cmd appops get $va", "cmd appops get --uid $va", "dumpsys activity processes | grep -B2 -A15 $va", "dumpsys power | grep -iE 'wake|sleep|mStayOn|Display Power'", "settings list secure | grep -i access", "uptime")) {
    "===== $c" | Add-Content $f -Encoding UTF8; (Invoke-GoShell $c) | Add-Content $f -Encoding UTF8 }
  cmd /c "`"$Adb`" -s $Serial exec-out logcat -d -b all -t 15000 > `"$OutDir\diag_${tag}_logcat.txt`""
}
function Test-Bad($s, $pidRef) {
  $p = @()
  if (-not $s.pid) { $p += 'Voice Access NOT RUNNING' } elseif ($pidRef -and $s.pid -ne $pidRef) { $p += "Voice Access RESTARTED (pid $pidRef -> $($s.pid))" }
  if ($s.enabled -ne '1') { $p += 'Voice Access service DISABLED' }
  if ($s.button -ne '1') { $p += 'button target CLEARED' }
  if ($s.uidmode -and $s.uidmode -ne 'allow') { $p += "uid RUN_ANY_IN_BACKGROUND = $($s.uidmode)" }
  if ($s.pkgmode -ne 'allow') { $p += "pkg RUN_ANY_IN_BACKGROUND = $($s.pkgmode)" }
  if ($s.whitelist -ne '1') { $p += 'removed from battery whitelist' }
  $p
}

W "=== cycle test started, writing to $OutDir"
$s0 = Get-Status; $pidRef = $s0.pid; W ("start: " + (($s0.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ' '))
$bad = Test-Bad $s0 $null; if ($bad) { W "PROBLEM before starting: $($bad -join '; ')"; Save-Diag 'start' }
$prevAll = Get-AllSettings; $cycle = 0; $lastSig = ''
while ($true) {
  $cycle++
  do { Start-Sleep 60; $w = "$(Invoke-GoShell "dumpsys power | grep -oE 'mWakefulness=[A-Za-z]+'")" -replace 'mWakefulness=', '' } while ($w -eq 'Awake')
  $asleepAt = Get-Date -Format 'HH:mm:ss'
  Start-Sleep 240
  $deep = [bool](Invoke-GoShell "logcat -d -b kernel | grep ONYX_PM_STATE | tail -6" | Where-Object { $_ -match 'to mem\[3\]' })
  $sAsleep = Get-Status
  Invoke-GoShell "input keyevent KEYCODE_WAKEUP" | Out-Null
  Start-Sleep 8; $s1 = Get-Status
  Start-Sleep 20; $s2 = Get-Status
  $all = Get-AllSettings
  $diff = foreach ($k in (@($all.Keys) + @($prevAll.Keys) | Select-Object -Unique)) { if ($all[$k] -ne $prevAll[$k]) { "   $k : '$($prevAll[$k])' -> '$($all[$k])'" } }
  $prevAll = $all
  $bad = @(Test-Bad $sAsleep $pidRef) + @(Test-Bad $s1 $pidRef) + @(Test-Bad $s2 $pidRef) | Select-Object -Unique
  W ("cycle {0}: asleep {1}, deep sleep reached: {2}, after wake: pid={3} button={4} uid={5} pkg={6} whitelist={7} mic={8}" -f $cycle, $asleepAt, $deep, $s2.pid, $s2.button, $s2.uidmode, $s2.pkgmode, $s2.whitelist, $s2.mic)
  if ($diff) { W "   settings changed since last cycle:"; $diff | ForEach-Object { W $_ } }
  $sig = ($bad -join '; ')
  if ($bad) {
    if ($sig -ne $lastSig) { W "PROBLEM in cycle ${cycle}: $sig  -> diagnosis saved as diag_cycle$cycle"; Save-Diag "cycle$cycle" }
    else { W "   still the same problem: $sig" }
  } elseif ($lastSig) { W "   problem gone again (was: $lastSig)" }
  $lastSig = $sig
  if ($s2.pid) { $pidRef = $s2.pid }
}
