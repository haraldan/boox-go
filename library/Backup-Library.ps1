<#
.SYNOPSIS
  Saves the library database (books, progress, themes, highlights, bookmarks) to the PC as text dumps.
.DESCRIPTION
  A safety net next to Boox's own backup (.booxc from Settings > Backup), not a replacement:
  the .booxc is what actually restores everything after a factory reset. These dumps let you check
  and repair single books afterwards (progress, positions, themes) with Set-LibraryRows.
  Handwritten notes inside books are NOT in these tables - they are in the .booxc.
#>
param([string]$Dest = "$env:USERPROFILE\Boox-Go-backup\$(Get-Date -Format 'yyyy-MM-dd_HHmm')")
. "$PSScriptRoot\..\lib\common.ps1"
Assert-Go
New-Item -ItemType Directory -Force $Dest | Out-Null
foreach ($t in 'Metadata', 'Annotation', 'Bookmark') {
  Invoke-GoScript "content query --uri $Provider/$t`n" -OutFile "$Dest\${t}_full.txt"
  "{0,-11} {1,6} rows" -f $t, (Select-String -Path "$Dest\${t}_full.txt" -Pattern '^Row: ' -Encoding UTF8).Count
}
cmd /c "`"$Adb`" -s $Serial exec-out `"cd /sdcard/Books && find . -type f | cut -c3- | sort`" > `"$Dest\book_files.txt`""
"book files  {0,6}" -f (Get-Content "$Dest\book_files.txt" -Encoding UTF8).Count
"saved to $Dest"
