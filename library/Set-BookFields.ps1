<#
.SYNOPSIS
  Writes fields of one library entry (e.g. reading progress), with correct escaping, then verifies.
.DESCRIPTION
  Close the book in NeoReader first (don't force-stop it - that clears the Voice Access button):
  an open book writes its own state back when it is closed.
  To restore a position, take progress AND extraAttributes from a backup dump (Backup-Library.ps1):
  the page shown comes from current_page_position_v2/_v3 inside extraAttributes, not from progress.
.EXAMPLE
  .\Set-BookFields.ps1 -Id 1234 -Values @{ progress = '420/531' }
.EXAMPLE
  .\Set-BookFields.ps1 -Id 1234 -Values @{ progress = '420/531'; extraAttributes = (Get-Content .\attrs.json -Raw).Trim() }
#>
param([Parameter(Mandatory)][int]$Id, [Parameter(Mandatory)][hashtable]$Values)
. "$PSScriptRoot\..\lib\common.ps1"; . "$PSScriptRoot\..\lib\library.ps1"
Assert-Go
$failed = Set-LibraryRows @(@{ Where = "id=$Id"; Values = $Values })
if ($failed) { $failed; throw 'write failed' }
$row = Get-LibraryRows "id=$Id" (@('id') + @($Values.Keys))
foreach ($k in $Values.Keys) { "{0,-16} {1}" -f $k, $(if ($row.$k -ceq $Values[$k]) { 'verified' } else { "MISMATCH, stored: $($row.$k)" }) }
