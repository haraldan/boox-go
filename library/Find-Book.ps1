<#
.SYNOPSIS
  Looks up books in the library database by part of the file path or title.
.EXAMPLE
  .\Find-Book.ps1 Slushayu
.EXAMPLE
  .\Find-Book.ps1 -Where "progress LIKE '%/%' AND status=1" -Columns id,title,progress,status
#>
param([string]$Text, [string]$Where, [string[]]$Columns = @('id', 'title', 'progress', 'lastAccess', 'nativeAbsolutePath'))
. "$PSScriptRoot\..\lib\common.ps1"; . "$PSScriptRoot\..\lib\library.ps1"
Assert-Go
if (-not $Where) {
  if (-not $Text) { throw 'Give -Text or -Where' }
  $t = $Text.Replace("'", "''"); $Where = "nativeAbsolutePath LIKE '%$t%' OR title LIKE '%$t%'"
}
Get-LibraryRows $Where $Columns
