<#
.SYNOPSIS
  Read-only sampler for "Voice Access stops listening": logs every change of microphone / process / power state.
.DESCRIPTION
  Every 2 s reads: Voice Access pid and process state, whether its RECORD_AUDIO op is running, whether Android
  silences its recording, the speech service (com.google.android.tts) pid, wakefulness, screen state and the top
  activity. Writes a line to states.log whenever anything changes (with the Go's clock),
  so the moment listening stops can be matched with the full log from Record-Logcat.ps1 (run it alongside with the
  same -OutDir). Stop with Ctrl+C.
#>
param([string]$OutDir = "$PSScriptRoot\..\logs\listen_$(Get-Date -Format 'yyyyMMdd_HHmm')", [int]$IntervalSeconds = 2)
. "$PSScriptRoot\..\lib\common.ps1"
New-Item -ItemType Directory -Force $OutDir | Out-Null
$log = "$OutDir\states.log"; $va = $VoiceAccess
$probe = @"
p=`$(pidof $va); t=`$(pidof com.google.android.tts)
echo "va=`${p:-NONE}"
echo "procstate=`$(dumpsys activity processes $va 2>/dev/null | grep -m1 -oE 'curProcState=[0-9]+|mCurProcState=[0-9]+|procState=[0-9]+')"
echo "mic=`$(cmd appops get $va RECORD_AUDIO | grep -c running)"
echo "silenced=`$(dumpsys audio 2>/dev/null | grep -A2 -i 'voiceaccess' | grep -m1 -oiE 'silenced:? ?(true|false)')"
echo "tts=`${t:-NONE}"
echo "`$(dumpsys power 2>/dev/null | grep -m1 -oE 'mWakefulness=[A-Za-z]+') `$(dumpsys display 2>/dev/null | grep -m1 -oE 'mScreenState=[A-Z_]+')"
echo "top=`$(dumpsys activity activities 2>/dev/null | grep -m1 -oE 'topResumedActivity=[^ ]+ [^ ]+ [^ ]+' | awk '{print `$3}')"
"@
"=== listening watcher started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" | Add-Content $log -Encoding UTF8
"writing to $OutDir"
$prev = ''
while ($true) {
  $r = & $Adb -s $Serial shell $probe 2>&1
  if ($LASTEXITCODE -ne 0) { $line = 'device not reachable' } else { $line = (($r | ForEach-Object { "$_".Trim() }) -join ' ') }
  $state = $line
  if ($state -ne $prev) {
    $now = "$(& $Adb -s $Serial shell date +%H:%M:%S 2>$null)".Trim()
    "$now $line" | Tee-Object -Append -FilePath $log
    $prev = $state
  }
  Start-Sleep $IntervalSeconds
}
