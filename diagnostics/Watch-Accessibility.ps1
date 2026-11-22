<#
.SYNOPSIS
  Read-only watcher: logs every settings change on the Go and snapshots the system when an accessibility key changes.
.DESCRIPTION
  Every 15 s: full snapshot of secure/global/system settings; ANY change goes to changes.log (shows what changes
  together - a user toggle in Settings rewrites enabled_accessibility_services too, a system clear touches only
  accessibility_button_targets). timeline.log: Voice Access pid, power/idle state, mic, button - on change only.
  Run Record-Logcat.ps1 alongside. Stop with Ctrl+C.
#>
param([string]$OutDir = "$PSScriptRoot\..\logs\watch_$(Get-Date -Format 'yyyyMMdd_HHmm')")
. "$PSScriptRoot\..\lib\common.ps1"
Assert-Go
New-Item -ItemType Directory -Force $OutDir | Out-Null
$log = "$OutDir\changes.log"; $timeline = "$OutDir\timeline.log"; $va = $VoiceAccess

function Get-Settings {
  $r = & $Adb -s $Serial shell "for n in secure global system; do settings list `$n | sed `"s/^/`$n./`"; done; echo __END__" 2>$null
  if ($LASTEXITCODE -ne 0 -or ($r -notcontains '__END__')) { return $null }
  $h = [ordered]@{}; foreach ($l in $r) { $i = $l.IndexOf('='); if ($i -gt 0) { $h[$l.Substring(0, $i)] = $l.Substring($i + 1) } }
  foreach ($l in (Invoke-GoShell "dumpsys settings | grep -E 'setting: (accessibility_button_targets|enabled_accessibility_services) generation'")) {
    if ($l -match 'setting: (\S+) generation:(\d+)') { $h["generation.$($matches[1])"] = $matches[2] } }
  $h
}
function Save-Snapshot($tag) {
  $f = "$OutDir\snapshot_$tag.txt"
  foreach ($c in @(
      "dumpsys accessibility", "dumpsys power | grep -E 'mWakefulness|mIsPowered|mStayOn|Wake Locks|PARTIAL_WAKE|mLastSleep|mLastWake'",
      "dumpsys deviceidle | grep -E 'mState=|mLightState=|mForceIdle|Whitelist'", "dumpsys activity processes | grep -B2 -A12 $va",
      "dumpsys activity services $va | head -60", "cat /proc/`$(pidof $va)/status 2>/dev/null | grep -E 'State|Name'",
      "dumpsys window windows | grep -E 'Window #|mOwnerUid|isVisible' | grep -iE -A1 'voiceaccess|systemui|FloatingButton|AccessibilityFloating|a11y'",
      "uptime; date")) { "===== $c" | Add-Content $f -Encoding UTF8; (Invoke-GoShell $c) | Add-Content $f -Encoding UTF8 }
  cmd /c "`"$Adb`" -s $Serial exec-out logcat -d -b all -t 4000 > `"$OutDir\logcat_$tag.txt`""
}

"=== watcher started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" | Add-Content $log -Encoding UTF8
"writing to $OutDir"
$prev = $null; $prevLine = ''; $n = 0
while ($true) {
  $cur = Get-Settings
  if ($null -eq $cur) { "$(Get-Date -Format 'HH:mm:ss') device not reachable" | Add-Content $timeline -Encoding UTF8; Start-Sleep 15; continue }
  $line = (Invoke-GoShell "echo va_pid=`$(pidof $va); dumpsys power | grep -oE 'mWakefulness=[A-Za-z_]+'; dumpsys deviceidle | grep -oE 'mState=[A-Za-z_]+|mLightState=[A-Za-z_]+'; cmd appops get $va RECORD_AUDIO | grep -q running && echo mic=listening || echo mic=off; settings get secure accessibility_button_targets | grep -q voiceaccess && echo button=set || echo button=EMPTY") -join ' '
  if ($line -ne $prevLine) { "$(Get-Date -Format 'HH:mm:ss') $line" | Add-Content $timeline -Encoding UTF8; $prevLine = $line }
  if ($null -eq $prev) { "baseline: $($cur.Count) settings" | Add-Content $log -Encoding UTF8; Save-Snapshot 'baseline' }
  else {
    $diff = foreach ($k in (@($cur.Keys) + @($prev.Keys) | Select-Object -Unique)) { if ($cur[$k] -ne $prev[$k]) { "   $k : '$($prev[$k])' -> '$($cur[$k])'" } }
    if ($diff) {
      $n++; $isA11y = [bool]($diff | Where-Object { $_ -match '(secure\.accessibility|secure\.enabled_accessibility|secure\.touch_exploration|generation\.)' })
      "`n--- change #$n at $(Get-Date -Format 'HH:mm:ss')$(if ($isA11y) { '   *** ACCESSIBILITY ***' })" | Add-Content $log -Encoding UTF8
      $diff | Add-Content $log -Encoding UTF8; "   power/va: $line" | Add-Content $log -Encoding UTF8
      if ($isA11y) { Save-Snapshot "change$n" }
    }
  }
  $prev = $cur; Start-Sleep 15
}
