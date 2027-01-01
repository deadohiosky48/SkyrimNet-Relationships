<#
    Number settings whose slider cannot do its job. Returns one line per
    problem, nothing when all is well. check.ps1 reports them; package.ps1
    refuses to build a package that has any.

    WHY. SkyrimNet's settings page draws every int and float as a slider, and
    without a "min" and "max" it assumes 0 to 100. A player who touched a
    setting whose default is 2000 could not put it back: 100 was the most the
    page would take, by dragging or by typing (a player's report, 2026-12-31,
    every version up to 2.7.0).

    A fraction moves in steps of 0.01 up to a span of 10, and of 0.1 beyond it.
    A default between two steps cannot be picked again either: 0.25 was lost the
    same way. So the default has to be inside the range AND on a step.
#>
param([Parameter(Mandatory)][string]$Manifest)

$inv = [Globalization.CultureInfo]::InvariantCulture
$text = [IO.File]::ReadAllText($Manifest)
$blocks = [regex]::Split($text, '(?m)^(?=\s*-\s+name:)')
$seen = 0
foreach ($b in $blocks) {
    if ($b -notmatch '(?m)^\s*path:\s*"([^"]+)"') { continue }
    $path = $Matches[1]
    if ($b -notmatch '(?m)^\s*type:\s*"?(int|float)"?\s*$') { continue }
    $type = $Matches[1]
    $seen++
    $n = @{}
    foreach ($k in 'defaultValue', 'min', 'max') {
        $m = [regex]::Match($b, "(?m)^\s*${k}:\s*(-?[0-9.]+)\s*$")
        if ($m.Success) { $n[$k] = [decimal]::Parse($m.Groups[1].Value, $inv) }
    }
    $missing = @('defaultValue', 'min', 'max' | Where-Object { -not $n.ContainsKey($_) })
    if ($missing) { "$path has no $($missing -join ' or '): its slider runs from 0 to 100"; continue }
    if ($n.min -ge $n.max) { "$path runs from $($n.min) to $($n.max)"; continue }
    if ($n.defaultValue -lt $n.min -or $n.defaultValue -gt $n.max) {
        "$path defaults to $($n.defaultValue), outside its range of $($n.min) to $($n.max)"; continue
    }
    $step = if ($type -eq 'int') { 1d } elseif (($n.max - $n.min) -gt 10) { 0.1d } else { 0.01d }
    $step = [decimal]$step
    if ((($n.defaultValue - $n.min) % $step) -ne 0) {
        "$path defaults to $($n.defaultValue), which a slider in steps of $step from $($n.min) cannot land on"
    }
}
# A manifest this cannot read must not pass for one without problems.
if ($seen -eq 0) { "no number settings found in $Manifest - has its layout changed?" }
