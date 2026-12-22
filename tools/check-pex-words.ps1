<#
    Refuses a compiled script holding one of the game's own effect names in
    another spelling.

    The game keeps ONE spelling of a word, whichever it meets first, whatever
    the capitals. Its lightning looks these names up by exact spelling. A script
    loads before any spell is cast, so a local variable called "generation" left
    Sparks and its like without their bolts for everyone who had this mod
    (2.0.0 to 2.6.1, reported on Nexus 2026-12).

    A script that does not hold the word at all is the fix; spelling it the
    game's way also passes.

        tools\check-pex-words.ps1 -Path <folder with .pex files>
#>
param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Stop'

# The names BSProceduralLightningController answers to (read from the game's
# executable), and the particle ones its meshes use beside them.
$names = 'Generation', 'Mutation', 'Subdivision', 'NumBranches', 'NumBranchesVar',
         'Length', 'LengthVar', 'Width', 'ArcOffset', 'EmitterActive', 'BirthRate'

$files = @(Get-ChildItem -LiteralPath $Path -Filter '*.pex' -File -Recurse)
if ($files.Count -eq 0) { throw "check-pex-words: no .pex files under the folder given." }

$found = @()
$total = 0
foreach ($file in $files) {
    $b = [IO.File]::ReadAllBytes($file.FullName)
    $script:at = 16   # magic, version, game id, compile time
    function Read-Word {
        $n = ([int]$b[$script:at] -shl 8) -bor [int]$b[$script:at + 1]
        $text = [Text.Encoding]::UTF8.GetString($b, $script:at + 2, $n)
        $script:at += 2 + $n
        $text
    }
    1..3 | ForEach-Object { [void](Read-Word) }   # source, user, machine
    $count = ([int]$b[$script:at] -shl 8) -bor [int]$b[$script:at + 1]
    $script:at += 2
    $total += $count
    # A misread table finds nothing, and would pass everything.
    if ($count -lt 5) { throw "check-pex-words: $($file.Name) was not read properly ($count words)." }
    for ($i = 0; $i -lt $count; $i++) {
        $word = Read-Word
        foreach ($name in $names) {
            if ($word -ieq $name -and $word -cne $name) { $found += "$($file.Name): '$word' (the game's is '$name')" }
        }
    }
}
Write-Host "  Words     $total in $($files.Count) script(s) checked against the game's effect names"
if ($found.Count -gt 0) {
    throw ("A script holds one of the game's effect names in another spelling, which breaks lightning spells. " +
           "Rename the variable:`n  " + ($found -join "`n  "))
}
