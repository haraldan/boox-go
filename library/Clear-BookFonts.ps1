<#
.SYNOPSIS
  Removes per-book font overrides and private themes, so every book uses the global default theme/font.
.DESCRIPTION
  A Boox backup (.booxc) restore brings back per-book font choices (e.g. 思源宋体 / Source Han Serif from
  /storage/emulated/0/fonts) and private per-book themes (theme_style_id doc_private_<uuid>).
  This switches those books to the shared «Исходный» theme (text_reflow_origin), copying its theme data
  from a reference book that already uses it, and points fonts at the system Noto Serif CJK.
  Dry run by default; -Execute writes and then verifies every row byte-for-byte.
  Close NeoReader's open book first. Afterwards delete /sdcard/fonts on the Go if you don't want the fonts.
.PARAMETER ReferenceId
  Library id of a book that uses the plain default theme. Default: picked automatically.
#>
param([int]$ReferenceId, [switch]$Execute)
. "$PSScriptRoot\..\lib\common.ps1"; . "$PSScriptRoot\..\lib\library.ps1"
Assert-Go
$bad = "extraAttributes LIKE '%/storage/emulated/0/fonts/%' OR extraAttributes LIKE '%doc_private_%'"
$jsonStr = '"theme_style_json_data":"((?:[^"\\]|\\.)*)"'

$refWhere = if ($ReferenceId) { "id=$ReferenceId" } else { "extraAttributes LIKE '%`"theme_style_id`":`"text_reflow_origin`"%' AND NOT ($bad)" }
$ref = Get-LibraryRows $refWhere @('id', 'extraAttributes') | Where-Object { $_.extraAttributes -match $jsonStr } | Select-Object -First 1
if (-not $ref -or $ref.extraAttributes -notmatch '"theme_style_id":"text_reflow_origin"') {
  throw 'No reference book with the default theme found. Open any book, choose the «Исходный» theme, close it, and pass its id with -ReferenceId.'
}
$refJson = [regex]::Match($ref.extraAttributes, $jsonStr).Groups[1].Value
"reference book: id $($ref.id)"

$rows = @(Get-LibraryRows $bad @('id', 'extraAttributes'))
$plan = foreach ($r in $rows) {
  $new = [regex]::Replace($r.extraAttributes, '"font_face_mapping":"\{[^}]*\}"', '"font_face_mapping":"{}"')
  if ($new -match '"theme_style_id":"doc_private_\w+"') {
    $new = [regex]::Replace($new, '"theme_style_id":"doc_private_\w+"', '"theme_style_id":"text_reflow_origin"')
    $new = [regex]::Replace($new, $jsonStr, { param($m) '"theme_style_json_data":"' + $refJson + '"' })
  }
  $new = [regex]::Replace($new, '/storage/emulated/0/fonts/[^"\\]*', '/system/fonts/NotoSerifCJK-Regular.ttc')
  if ($new -ne $r.extraAttributes) { [pscustomobject]@{ Id = $r.id; New = $new } }
}
"rows with overrides: $($rows.Count)   rows to change: $(@($plan).Count)"
if (-not $Execute -or -not $plan) { if ($plan) { 'dry run - add -Execute to write' }; return }

$failed = Set-LibraryRows @($plan | ForEach-Object { @{ Where = "id=$($_.Id)"; Values = @{ extraAttributes = $_.New } } })
if ($failed) { 'write errors:'; $failed }
$after = @{}; Get-LibraryRows ('id IN (' + (($plan | ForEach-Object Id) -join ',') + ')') @('id', 'extraAttributes') | ForEach-Object { $after[$_.id] = $_.extraAttributes }
$mismatch = @($plan | Where-Object { $after[$_.Id] -cne $_.New })
"verified identical: $(@($plan).Count - $mismatch.Count)   mismatched: $($mismatch.Count)"
"remaining rows with overrides: " + @(Get-LibraryRows $bad @('id')).Count
