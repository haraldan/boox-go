<#
.SYNOPSIS
  Waits (on the PC side only) until the Go is plugged in over USB, then immediately saves its full log.
.DESCRIPTION
  Polls `adb devices` once a second - this sends nothing to an unplugged Go, so it can't keep it awake.
  On every new connection it saves logcat (all buffers) plus the kernel's power-state lines and Voice Access's
  microphone start/stop lines, prints a short summary, and keeps waiting for the next connection.
  Use: unplug, use the Go until a problem shows, plug in at once (ideally without touching the screen first).
#>
param([string]$OutDir = "$PSScriptRoot\..\logs\connect_$(Get-Date -Format 'yyyyMMdd_HHmm')")
. "$PSScriptRoot\..\lib\common.ps1"
New-Item -ItemType Directory -Force $OutDir | Out-Null
"watching for $Serial, saving to $OutDir"
$connected = $false
while ($true) {
  $now = "$(& $Adb devices 2>$null)" -match "$Serial\s+device"
  if ($now -and -not $connected) {
    $t = Get-Date -Format 'HHmmss'
    $f = "$OutDir\logcat_connect_$t.txt"
    cmd /c "`"$Adb`" -s $Serial exec-out logcat -d -b all -v threadtime > `"$f`""
    $l = Get-Content $f -Encoding UTF8
    "$(Get-Date -Format 'HH:mm:ss') CONNECTED - log saved: $f ($($l.Count) lines)"
    $l | Where-Object { $_ -match 'AudioRecordAudioSource.*(#start|#stop)|ONYX_PM_STATE|usb.*(connect|disconnect)|healthd.*st=' } |
      Select-Object -Last 25 | ForEach-Object { '   ' + ($_ -replace 'com\.google\.android\.apps\.accessibility\.voiceaccess\.speech\.recognitionservice\.audio\.impl\.', '') }
  } elseif (-not $now -and $connected) { "$(Get-Date -Format 'HH:mm:ss') disconnected" }
  $connected = $now
  Start-Sleep 1
}
