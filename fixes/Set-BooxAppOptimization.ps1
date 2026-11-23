<#
.SYNOPSIS
  Changes an app's Boox per-app optimisation ("Optimize" panel) settings directly through Boox's oec_service.
.DESCRIPTION
  Why: at every boot Boox's OECService kills every running app whose optimisation is enabled
  (am_kill reason eac_enable_status_changed). For Voice Access that sometimes leaves Android's accessibility
  service stuck until a reboot. At boot Boox also sets the app's RUN_ANY_IN_BACKGROUND uid mode to ignore
  unless "Stay active in the background" (extraConfig.fullPMAccess) is on. The Go's Optimize panel shows no
  master switch, so this sets the values directly.

  How: reads the app's current config JSON from `dumpsys oec_service`, saves a backup, changes only
  the top-level "enable" (optimisation on/off) and/or extraConfig.fullPMAccess, checks that nothing else
  differs, and sends it with `service call oec_service 12` (IOECService.applyAppConfigToService(List<String>, Bundle),
  empty Bundle). The service stores it in its local config (read at boot) - verified to survive a reboot.
  Boox restarts the app to apply the change ("killAppForConfigChange"); the script then checks the
  Voice Access button and service with Set-VoiceAccessFixes.ps1 when the package is Voice Access.

  The Optimize panel's "Reset" or the Apps screen's "Cloud config" may restore Boox's defaults - run this again then.
.EXAMPLE
  .\Set-BooxAppOptimization.ps1 -CheckOnly
.EXAMPLE
  .\Set-BooxAppOptimization.ps1                       # Voice Access: optimisation off, stay active on
.EXAMPLE
  .\Set-BooxAppOptimization.ps1 -Restore <backup.json>  # put a saved config back
#>
param(
  [string]$Package = 'com.google.android.apps.accessibility.voiceaccess',
  [bool]$Optimization = $false,
  [bool]$StayActive = $true,
  [long]$StayActiveTimeout = -1,   # -1 = unlimited; otherwise Boox force-stops the app after this many ms in the background
  [switch]$CheckOnly,
  [switch]$NoFollowUp,
  [string]$Restore,
  [string]$BackupDir = "$PSScriptRoot\..\backups\oec"
)
. "$PSScriptRoot\..\lib\common.ps1"
Assert-Go

function Get-AppConfigJson([string]$pkg) {
  $t = [IO.Path]::GetTempFileName()
  try {
    cmd /c "`"$Adb`" -s $Serial exec-out dumpsys oec_service > `"$t`""
    $line = Get-Content $t -Encoding UTF8 | Where-Object { $_ -like "EACAppConfig:$pkg{*" } | Select-Object -First 1
  } finally { Remove-Item $t -ErrorAction SilentlyContinue }
  if (-not $line) { throw "No Boox optimisation config for $pkg in dumpsys oec_service" }
  $line.Substring($line.IndexOf('{'))
}

# Replace a scalar value (true/false/number) at an exact JSON path ('enable' = top level,
# 'extraConfig/fullPMAccess'), keeping the rest of the text byte-identical.
function Set-JsonValue([string]$json, [string]$targetPath, [string]$want) {
  $path = [Collections.Generic.List[string]]::new(); $lastKey = $null; $depth = 0
  for ($k = 0; $k -lt $json.Length; $k++) {
    $ch = $json[$k]
    if ($ch -eq '"') {
      $end = $k + 1; while ($json[$end] -ne '"') { if ($json[$end] -eq '\') { $end++ }; $end++ }
      if ($json[$end + 1] -eq ':') {
        $lastKey = $json.Substring($k + 1, $end - $k - 1)
        $full = (@($path) + $lastKey) -join '/'
        if ($full -eq $targetPath) {
          $v = $end + 2; $m = [regex]::Match($json.Substring($v), '^(true|false|-?\d+(\.\d+)?)')
          if (-not $m.Success) { throw "$targetPath is not a boolean or number" }
          return $json.Substring(0, $v) + $want + $json.Substring($v + $m.Length)
        }
      }
      $k = $end; continue
    }
    if ($ch -eq '{') { if ($depth -ge 1) { $path.Add($(if ($lastKey) { $lastKey } else { '[]' })) }; $depth++; $lastKey = $null }
    elseif ($ch -eq '}') { $depth--; if ($depth -ge 1 -and $path.Count) { $path.RemoveAt($path.Count - 1) } }
    elseif ($ch -eq '[') { $lastKey = $null }
  }
  throw "$targetPath not found in config"
}
function Set-JsonBool([string]$json, [string]$targetPath, [bool]$value) { Set-JsonValue $json $targetPath $(if ($value) { 'true' } else { 'false' }) }

$cur = Get-AppConfigJson $Package
$o = $cur | ConvertFrom-Json -Depth 100
"$Package : optimisation (enable) = $($o.enable), stay active (fullPMAccess) = $($o.extraConfig.fullPMAccess), stay-active time (fullPMAccessTimeout) = $($o.extraConfig.fullPMAccessTimeout)"
if ($CheckOnly) { return }

if ($Restore) { $new = [IO.File]::ReadAllText((Resolve-Path $Restore)).Trim() }
else {
  if ($o.enable -eq $Optimization -and $o.extraConfig.fullPMAccess -eq $StayActive -and $o.extraConfig.fullPMAccessTimeout -eq $StayActiveTimeout) { 'already as wanted - nothing to do'; return }
  $new = Set-JsonBool $cur 'enable' $Optimization
  $new = Set-JsonBool $new 'extraConfig/fullPMAccess' $StayActive
  $new = Set-JsonValue $new 'extraConfig/fullPMAccessTimeout' "$StayActiveTimeout"
  # safety: valid JSON, same package, nothing but the three values changed
  $a = $cur | ConvertFrom-Json -Depth 100; $b = $new | ConvertFrom-Json -Depth 100
  if ($b.pkgName -ne $Package) { throw 'package name mismatch' }
  $a.enable = $b.enable; $a.extraConfig.fullPMAccess = $b.extraConfig.fullPMAccess; $a.extraConfig.fullPMAccessTimeout = $b.extraConfig.fullPMAccessTimeout
  if (($a | ConvertTo-Json -Depth 100 -Compress) -cne ($b | ConvertTo-Json -Depth 100 -Compress)) { throw 'edit changed more than the intended values - aborting' }
}
New-Item -ItemType Directory -Force $BackupDir | Out-Null
$bk = "$BackupDir\${Package}_$(Get-Date -Format 'yyyyMMdd_HHmmss').json"
[IO.File]::WriteAllText($bk, $cur, $Utf8); "backup of the current config: $bk"

$res = Invoke-GoScript "service call oec_service 12 i32 1 s16 $(ConvertTo-ShQuoted $new) i32 1 i32 0`n"
"service call: $("$res".Trim())"
Start-Sleep 5
$o2 = (Get-AppConfigJson $Package) | ConvertFrom-Json -Depth 100
"stored now: optimisation (enable) = $($o2.enable), stay active (fullPMAccess) = $($o2.extraConfig.fullPMAccess), stay-active time = $($o2.extraConfig.fullPMAccessTimeout)"
if ($Package -eq $VoiceAccess -and -not $NoFollowUp) { Start-Sleep 3; & "$PSScriptRoot\Set-VoiceAccessFixes.ps1" }
