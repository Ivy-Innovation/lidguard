<#
.SYNOPSIS
    End to end on a throwaway Windows machine (the CI runner): install the service, switch on and off, let a timer
    run out, check a refusal, and uninstall, checking the lid action and the service at every step. It changes the
    machine, so it refuses to run without -ThrowawayMachine.
#>
param(
    [Parameter(Mandatory)][string]$Bin,
    [switch]$ThrowawayMachine
)
$ErrorActionPreference = 'Stop'
if (-not $ThrowawayMachine) { Write-Error 'e2e.ps1 installs a service and changes the power plan; pass -ThrowawayMachine on a disposable machine only'; exit 1 }
$lg = Join-Path $Bin 'lidguard.exe'
$script:failures = 0
function Check([bool]$ok, [string]$what) {
    if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:failures++ }
}
function Lg([string[]]$a) {
    $out = & $lg @a 2>&1 | Out-String
    Write-Host "> lidguard $($a -join ' ')  (exit $LASTEXITCODE)"
    Write-Host ($out.TrimEnd() -replace '(?m)^', '  ')
    return @{ code = $LASTEXITCODE; out = $out }
}
function Status { (& $lg status --json | Out-String | ConvertFrom-Json) }

$before = (Lg @('status', '--json'))
Check ($before.code -eq 2) 'before install: status exits 2 (not installed)'

$r = Lg @('install')
Check ($r.code -eq 0) 'install succeeds'
Check ((Get-Service lidguard).Status -eq 'Running') 'the service runs'
Check ((Get-Service lidguard).StartType -eq 'Automatic') 'the service starts automatically'
& schtasks /Query /TN 'lidguard\reset' *> $null
Check ($LASTEXITCODE -eq 0) 'the start-up reset task exists'
Check (Test-Path 'C:\Program Files\lidguard\lidguard-service.exe') 'the service runs from Program Files'
$acl = (Get-Acl 'C:\ProgramData\lidguard').Access
Check (-not ($acl | Where-Object { $_.IdentityReference -match 'Users' -and $_.FileSystemRights -match 'Write|Modify|FullControl' })) 'users cannot write the state folder'

$s = Status
$original = $s.lid_action
Check ($s.on -eq $false) 'off after install'
Check ($null -ne $original) "the lid action is readable: $original"

$r = Lg @('on', '1h')
Check ($r.code -eq 2 -and $r.out -match 'unread') 'with no thermal zone, on is refused (no live heat reading)'
$r = Lg @('config', 'REQUIRE_HEAT_SENSOR', '0')
Check ($r.code -eq 0) 'config REQUIRE_HEAT_SENSOR 0'
$r = Lg @('on', '3h')
Check ($r.code -eq 2 -and $r.out -match 'no-heat-cap') 'without heat, more than 2 hours is refused'
$r = Lg @('on')
Check ($r.code -eq 2 -and $r.out -match 'no-heat-cap') 'without heat, an open-ended run is refused'

$r = Lg @('on', '1h')
Check ($r.code -eq 0) 'on 1h'
$s = Status
Check ($s.on -eq $true -and $s.mode -eq 'timed') 'status: on, timed'
Check ($s.lid_action -eq 'plugged in: do nothing, on battery: do nothing') "the lid action is do nothing: $($s.lid_action)"
Check ($null -ne $s.lid_action_saved) 'the user''s lid action is kept'
$r = Lg @('on', '2h')
$s = Status
Check ($r.code -eq 0 -and $s.lid_action_saved -eq $original) 're-arming keeps the user''s lid action, not do nothing'

$r = Lg @('off')
Check ($r.code -eq 0) 'off'
$s = Status
Check ($s.on -eq $false -and $s.lid_action -eq $original) "off puts the lid action back: $($s.lid_action)"
Check ($null -eq $s.lid_action_saved) 'nothing is kept after off'

$r = Lg @('on', '1m')
Check ($r.code -eq 0) 'on 1m'
$deadline = (Get-Date).AddSeconds(150)
do { Start-Sleep -Seconds 10; $s = Status } while ($s.on -and (Get-Date) -lt $deadline)
Check ($s.on -eq $false) 'the timer switched it off'
Check ($s.last_off.reason -eq 'timer' -and $s.last_off.trip -eq $false) "last switch-off: $($s.last_off.reason), not a trip"
Check ($s.lid_action -eq $original) 'the lid action is back after the timer'

$r = Lg @('kick')
Check ($r.code -eq 0 -and $r.out -match 'checked 0 s ago|checked 1 s ago') 'kick runs a pass now'
$h = (& $lg history --json | Out-String | ConvertFrom-Json)
Check (@($h.events | Where-Object { $_.kind -eq 'on' }).Count -ge 3) 'history records the switch-ons'
Check (@($h.events | Where-Object { $_.kind -eq 'refused' }).Count -ge 3) 'history records the refusals'
Check (@($h.samples).Count -ge 1) 'history records passes'
$r = Lg @('history')
Check ($r.code -eq 0) 'history summary'

# stopping the service switches off: a stopped guard cannot watch
$r = Lg @('on', '1h')
Stop-Service lidguard
$saved = Test-Path 'C:\ProgramData\lidguard\saved-lid-actions'
Check (-not (Test-Path 'C:\ProgramData\lidguard\state') -and -not $saved) 'stopping the service switches off'
Start-Service lidguard
Start-Sleep -Seconds 3
Check ((Status).lid_action -eq $original) 'and the lid action is back'

# a crash with lidguard on and the state lost: the start-up reset puts the lid action back, and the service
# restarts by itself (restart on failure, 10 s)
$r = Lg @('on', '1h')
Stop-Process -Name lidguard-service -Force
Remove-Item 'C:\ProgramData\lidguard\state'
& 'C:\Program Files\lidguard\lidguard-service.exe' reset
Check ($LASTEXITCODE -eq 0) 'the reset task runs'
$cur = (powercfg /query SCHEME_CURRENT SUB_BUTTONS LIDACTION | Out-String)
Check (-not (Test-Path 'C:\ProgramData\lidguard\saved-lid-actions')) 'reset put the lid action back and forgot the kept copy'
$deadline = (Get-Date).AddSeconds(40)
do { Start-Sleep -Seconds 2 } while ((Get-Service lidguard).Status -ne 'Running' -and (Get-Date) -lt $deadline)
Check ((Get-Service lidguard).Status -eq 'Running') 'the killed service restarted by itself'
Start-Sleep -Seconds 2
$s = Status
Check ($s.lid_action -eq $original) "the lid action reads as before: $($s.lid_action)"

$r = Lg @('on', '1h')
$r = Lg @('uninstall')
Check ($r.code -eq 0) 'uninstall'
Check ($null -eq (Get-Service lidguard -ErrorAction SilentlyContinue)) 'the service is gone'
& schtasks /Query /TN 'lidguard\reset' *> $null
Check ($LASTEXITCODE -ne 0) 'the reset task is gone'
$after = (powercfg /query SCHEME_CURRENT SUB_BUTTONS LIDACTION | Out-String)
Check (-not (Test-Path 'C:\ProgramData\lidguard\state')) 'no state left'
$r = Lg @('status')
Check ($r.code -eq 2) 'after uninstall: not installed'
Write-Host $after

if ($script:failures) { Write-Error "$script:failures check(s) failed"; exit 1 }
Write-Host 'e2e: every check passed'
exit 0
