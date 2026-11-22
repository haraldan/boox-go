# Reading and writing the Boox library database (NeoReader / library app metadata).
# Dot-source after common.ps1.
#
# Useful Metadata columns: id, title, nativeAbsolutePath, location, nocasePath, idString (all four path
# fields must be changed together when a file moves), progress ("page/total"), lastAccess, readingStatus,
# status (1 = file missing), extraAttributes (JSON: theme, fonts, reading position).
# Other tables on the same provider: Annotation (highlights/notes), Bookmark.

# Query rows. Values may contain ", " - columns are matched in the order given, the last one takes the rest.
function Get-LibraryRows {
  param([string]$Where, [string[]]$Columns = @('id', 'title', 'progress', 'nativeAbsolutePath'), [string]$Table = 'Metadata')
  $w = if ($Where) { ' --where ' + (ConvertTo-ShQuoted $Where) } else { '' }
  $raw = Invoke-GoScript "content query --uri $Provider/$Table --projection $($Columns -join ':')$w`n"
  $pat = '^' + (($Columns | ForEach-Object { [regex]::Escape($_) + '=(.*?)' }) -join ', ') + '$'
  foreach ($chunk in ($raw -split '(?m)^Row: \d+ ')) {
    $m = [regex]::Match($chunk.TrimEnd("`r", "`n"), $pat, 'Singleline')
    if (-not $m.Success) { continue }
    $o = [ordered]@{}; for ($i = 0; $i -lt $Columns.Count; $i++) { $o[$Columns[$i]] = $m.Groups[$i + 1].Value }
    [pscustomobject]$o
  }
}

# Update one or more rows. $Updates: list of @{ Where = 'id=123'; Values = @{ progress = '420/531'; extraAttributes = '...' } }
# All values are bound as strings. Returns the lines that reported a failure (empty = all fine).
# Close the book in NeoReader first, otherwise it writes its own state back when it closes.
function Set-LibraryRows([object[]]$Updates, [string]$Table = 'Metadata') {
  $sb = [Text.StringBuilder]::new()
  foreach ($u in $Updates) {
    $binds = ($u.Values.GetEnumerator() | ForEach-Object { "--bind '$($_.Key):s:$(ConvertTo-BindValue $_.Value)'" }) -join ' '
    [void]$sb.Append("content update --uri $Provider/$Table $binds --where $(ConvertTo-ShQuoted $u.Where) || echo `"FAILED: $($u.Where.Replace('"', ''))`"`n")
  }
  Invoke-GoScript $sb.ToString() | Select-String -Pattern 'FAILED|usage|rror' | ForEach-Object { $_.Line }
}
