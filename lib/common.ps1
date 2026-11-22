# Shared settings and helpers. Dot-source it:  . "$PSScriptRoot\..\lib\common.ps1"
# Override with environment variables if anything changes: BOOX_ADB, BOOX_SERIAL.
$script:Adb = if ($env:BOOX_ADB) { $env:BOOX_ADB } else { "$env:USERPROFILE\platform-tools\adb.exe" }
$script:Serial = if ($env:BOOX_SERIAL) { $env:BOOX_SERIAL } else { '83af2d80' }   # Boox Go 10.3 (survives a factory reset)
$script:Provider = 'content://com.onyx.content.database.ContentProvider'
$script:LibUri = "$Provider/Metadata"
$script:VoiceAccess = 'com.google.android.apps.accessibility.voiceaccess'
$script:VoiceAccessService = "$VoiceAccess/$VoiceAccess.JustSpeakService"
$script:Utf8 = [Text.UTF8Encoding]::new($false)

function Assert-Go {
  $st = "$(& $Adb -s $Serial get-state 2>&1)"
  if ($st -ne 'device') { throw "Boox Go ($Serial) is not connected over USB with debugging allowed: $st" }
}

# One shell command on the Go; returns its output lines.
function Invoke-GoShell([string]$Command) { & $Adb -s $Serial shell $Command 2>&1 }

# Runs a (long) script on the Go: pushes it, runs it with sh, deletes it again.
# Output is captured byte-exact through exec-out, so Cyrillic text stays intact.
function Invoke-GoScript([string]$Text, [string]$OutFile) {
  $tmp = [IO.Path]::GetTempFileName(); $res = [IO.Path]::GetTempFileName()
  try {
    [IO.File]::WriteAllText($tmp, $Text.Replace("`r`n", "`n"), $Utf8)
    & $Adb -s $Serial push $tmp /data/local/tmp/boox_tmp.sh 2>&1 | Out-Null
    cmd /c "`"$Adb`" -s $Serial exec-out sh /data/local/tmp/boox_tmp.sh > `"$res`" 2>&1"
    $r = [IO.File]::ReadAllText($res, [Text.Encoding]::UTF8)
    if ($OutFile) { [IO.File]::WriteAllText($OutFile, $r, $Utf8) } else { $r }
  } finally {
    & $Adb -s $Serial shell rm -f /data/local/tmp/boox_tmp.sh | Out-Null
    Remove-Item $tmp, $res -ErrorAction SilentlyContinue
  }
}

# sh single-quoting
function ConvertTo-ShQuoted([string]$Value) { "'" + $Value.Replace("'", "'\''") + "'" }

# Value for `content update --bind name:s:VALUE` inside sh single quotes.
# `content` treats  \  and  :  specially, so: \ -> \\ first, then : -> \: , then sh-quote.
# (Getting this order wrong silently corrupts the value - always verify after writing.)
function ConvertTo-BindValue([string]$Value) { $Value.Replace('\', '\\').Replace(':', '\:').Replace("'", "'\''") }
