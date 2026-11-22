<#
.SYNOPSIS
  Records the Go's complete log (all buffers) to the PC continuously, reconnecting after sleep or unplugging.
.DESCRIPTION
  The device keeps only a short log history; this preserves it. First file gets the whole buffer, later
  files start at the reconnect time. Stop with Ctrl+C. Files get large (tens of MB per hour).
#>
param([string]$OutDir = "$PSScriptRoot\..\logs\logcat_$(Get-Date -Format 'yyyyMMdd_HHmm')")
. "$PSScriptRoot\..\lib\common.ps1"
New-Item -ItemType Directory -Force $OutDir | Out-Null
"writing to $OutDir"
$part = 0
while ($true) {
  & $Adb -s $Serial wait-for-device
  $part++
  $f = "$OutDir\logcat_$(Get-Date -Format 'MMdd_HHmmss').txt"
  if ($part -eq 1) { cmd /c "`"$Adb`" -s $Serial exec-out logcat -b all -v threadtime > `"$f`"" }
  else { cmd /c "`"$Adb`" -s $Serial exec-out logcat -b all -v threadtime -T `"$(Get-Date -Format 'MM-dd HH:mm:ss').000`" > `"$f`"" }
  Start-Sleep 5
}
