<#
.SYNOPSIS
    CI check of a lidguard-probe run: the files are there, the JSON is a lidguard-probe/1 document, and every section
    either read or says why it could not.
#>
param(
    [Parameter(Mandatory)][string]$Dir,
    [switch]$Watch
)
$ErrorActionPreference = 'Stop'
function Fail([string]$Why) { Write-Error "check-probe-output: $Why"; exit 1 }

$json = @(Get-ChildItem -LiteralPath $Dir -Filter 'lidguard-probe-*.json')
$text = @(Get-ChildItem -LiteralPath $Dir -Filter 'lidguard-probe-*.txt')
if ($json.Count -ne 1 -or $text.Count -ne 1) { Fail "expected one .json and one .txt in $Dir" }
$doc = Get-Content -LiteralPath $json[0].FullName -Raw | ConvertFrom-Json
if ($doc.schema -ne 'lidguard-probe/1') { Fail "schema is '$($doc.schema)'" }
if ($doc.reads_only -ne $true) { Fail 'reads_only is not true' }
foreach ($section in 'machine', 'power_caps', 'powercfg_a', 'hibernation', 'lid_actions', 'lid', 'thermal', 'processor', 'power', 'battery', 'fans', 'sleep_study') {
    if ($null -eq $doc.$section) { Fail "no $section section" }
}
foreach ($section in 'machine', 'power_caps', 'lid_actions', 'power') {
    if ($doc.$section.ok -ne $true) { Fail "$section did not read: $($doc.$section.error)" }
}
if (-not $doc.lid_actions.active_scheme) { Fail 'no active power scheme' }
if (@($doc.lid_actions.schemes).Count -lt 1) { Fail 'no power schemes listed' }
if (@($doc.samples).Count -lt 3) { Fail 'fewer than three samples' }
if (@($doc.summary).Count -lt 8) { Fail 'the summary is short' }
$summary = Get-Content -LiteralPath $text[0].FullName -Raw
if ($summary -notmatch 'nothing on this laptop was changed') { Fail 'the summary does not say it changed nothing' }
if ($summary -match [char]0x2014) { Fail 'the summary has an em dash' }
$name = [Environment]::MachineName
if ((Get-Content -LiteralPath $json[0].FullName -Raw) -match [regex]::Escape($name)) { Fail 'the JSON names the computer' }
if ($Watch) {
    $lines = @(Get-ChildItem -LiteralPath $Dir -Filter 'lidguard-watch-*.jsonl' | Get-Content)
    if ($lines.Count -lt 3) { Fail "the watch wrote $($lines.Count) lines" }
    foreach ($l in $lines) { $null = $l | ConvertFrom-Json }
}
Write-Host "check-probe-output: $($json[0].Name) is a good lidguard-probe/1 document; $(@($doc.summary).Count) summary lines"
Get-Content -LiteralPath $text[0].FullName | Write-Host
