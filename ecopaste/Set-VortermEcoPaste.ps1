<#
.SYNOPSIS
    Configures EcoPaste as the Win+V clipboard for the current Windows user.

.DESCRIPTION
    Backs up EcoPaste's settings, applies the Vorterm template and registers a
    least-privilege task for logon and a five-minute keepalive. Saves the original
    Windows clipboard registry values on the first run so Reset can restore them.

.PARAMETER DryRun
    Shows the plan without changing anything.

.PARAMETER Remove
    Removes the task and restores the saved Windows clipboard registry values.
    Keeps EcoPaste, its settings and its history.

.PARAMETER RestartExplorer
    Restarts Explorer so the Win+V registry change takes effect immediately.

.PARAMETER PassThru
    Returns an object with Ok and Failures.

.PARAMETER Log
    Script block that receives each log line. Defaults to the console.

.EXAMPLE
    .\ecopaste\Set-VortermEcoPaste.ps1 -DryRun -PassThru
#>
param(
    [switch]$DryRun,
    [scriptblock]$Log,
    [switch]$PassThru,
    [switch]$Remove,
    [switch]$RestartExplorer
)

$ErrorActionPreference = 'Stop'
$script:fail = @()
$script:stage = 'state'
function L([string]$Message) { if ($Log) { & $Log $Message | Out-Null } else { Write-Host $Message } }

$statePath = Join-Path $env:LOCALAPPDATA 'Vorterm\ecopaste-state.json'
$settingsPath = Join-Path $env:LOCALAPPDATA 'com.ayangweb.eco-paste\prod\config\settings.json'
$template = Join-Path $PSScriptRoot 'settings.json'
$advanced = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$clipboard = 'HKCU:\Software\Microsoft\Clipboard'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$approved = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
$taskArgs = @{ TaskName = 'EcoPaste'; TaskPath = '\' }
$sessionId = (Get-Process -Id $PID).SessionId

function Get-RegistryValue($Path, $Name) {
    if (Test-Path -LiteralPath $Path) {
        $key = Get-Item -LiteralPath $Path
        try {
            if ($key.GetValueNames() -contains $Name) {
                return [pscustomobject]@{
                    Kind = [string]$key.GetValueKind($Name)
                    Value = $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
                }
            }
        } finally { $key.Close() }
    }
    return $null
}

function Set-RegistryValue($Path, $Name, $Entry) {
    # Windows PowerShell 5.1 wrote a no-output value as {} in older state files.
    if ($null -eq $Entry -or ($Entry -is [pscustomobject] -and @($Entry.PSObject.Properties).Count -eq 0)) {
        if (Get-RegistryValue $Path $Name) {
            Remove-ItemProperty -LiteralPath $Path -Name $Name
        }
        return
    }
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType $Entry.Kind -Value $Entry.Value -Force | Out-Null
}

function Format-RegistryValue($Entry) {
    if ($null -eq $Entry) { return '(absent)' }
    return "'$($Entry.Value)' ($($Entry.Kind))"
}

function Get-EcoPasteTask {
    try { Get-ScheduledTask @taskArgs }
    catch {
        if ($_.FullyQualifiedErrorId -ne 'CmdletizationQuery_NotFound,Get-ScheduledTask') { throw }
    }
}

function Get-EcoPasteProcess {
    Get-Process -Name EcoPaste -ErrorAction SilentlyContinue | Where-Object SessionId -eq $sessionId
}

function Get-ClipboardSettings($Path) {
    try { $data = [IO.File]::ReadAllText($Path) | ConvertFrom-Json }
    catch { throw "Cannot read EcoPaste settings: $Path" }
    [ordered]@{
        openClipboard = $data.shortcuts.openClipboard
        winV = $data.shortcuts.winV
        maxCount = $data.clipboard.history.maxCount
        autoPaste = $data.clipboard.content.autoPaste
        autoStart = $data.general.autoStart
    }
}

function Report-Check([bool]$Ok, [string]$Name, [string]$Message) {
    $tag = if ($Ok) { 'OK' } else { '!!' }
    L "  [$tag] $Message"
    if (-not $Ok) { $script:fail += $Name }
}

function Remove-EcoPasteConfig {
    if (-not (Test-Path -LiteralPath $statePath)) {
        L '  [..] EcoPaste state absent; nothing to reset'
        return
    }
    try { $state = [IO.File]::ReadAllText($statePath) | ConvertFrom-Json }
    catch { throw "Cannot read EcoPaste state: $statePath" }
    foreach ($name in 'DisabledHotkeys', 'EnableClipboardHistory') {
        if (-not $state -or -not $state.PSObject.Properties[$name]) {
            throw "EcoPaste state is missing $name"
        }
    }

    $script:stage = 'task'
    $task = Get-EcoPasteTask
    if ($DryRun) {
        $taskChange = if ($task) { "$($task.State) -> unregister" } else { '(absent) -> (absent)' }
        L "  [DRY] EcoPaste task: $taskChange"
        L "  [DRY] DisabledHotkeys: $(Format-RegistryValue (Get-RegistryValue $advanced DisabledHotkeys)) -> $(Format-RegistryValue $state.DisabledHotkeys)"
        L "  [DRY] EnableClipboardHistory: $(Format-RegistryValue (Get-RegistryValue $clipboard EnableClipboardHistory)) -> $(Format-RegistryValue $state.EnableClipboardHistory)"
        L "  [DRY] delete $statePath"
        return
    }

    $script:stage = 'unregister'
    if ($task) { Unregister-ScheduledTask @taskArgs -Confirm:$false }
    $script:stage = 'restore'
    Set-RegistryValue $advanced DisabledHotkeys $state.DisabledHotkeys
    Set-RegistryValue $clipboard EnableClipboardHistory $state.EnableClipboardHistory
    Remove-Item -LiteralPath $statePath
    L '  [OK] EcoPaste task removed and Windows clipboard registry values restored'
}

function Restart-EcoPasteExplorer {
    $oldExplorer = @(Get-Process -Name explorer -ErrorAction SilentlyContinue |
        Where-Object SessionId -eq $sessionId)
    if ($oldExplorer.Count) {
        Stop-Process -Name explorer -Force
        for ($i = 0; $i -lt 10; $i++) {
            Start-Sleep -Seconds 1
            $shell = Get-Process -Name explorer -ErrorAction SilentlyContinue |
                Where-Object { $_.SessionId -eq $sessionId -and $_.Id -notin $oldExplorer.Id }
            if ($shell) { return }
        }
    }
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        L '  [!!] Explorer did not restart. Sign out and back in to apply the Win+V change.'
    } else {
        Start-Process explorer.exe
    }
}

function Set-EcoPasteConfig {
    $script:stage = 'exe'
    $exe = @("$env:ProgramFiles\EcoPaste\EcoPaste.exe",
             "$env:LOCALAPPDATA\EcoPaste\EcoPaste.exe",
             "$env:LOCALAPPDATA\Programs\EcoPaste\EcoPaste.exe") |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if (-not $exe -and -not $DryRun) { throw 'EcoPaste.exe was not found' }

    $script:stage = 'settings'
    $expected = Get-ClipboardSettings $template
    if ($expected.openClipboard -cne 'super+v' -or
        $expected.winV -isnot [bool] -or $expected.winV -or
        $expected.autoStart -isnot [bool] -or $expected.autoStart -or
        $expected.maxCount -isnot [int] -or $expected.maxCount -ne 200 -or
        $expected.autoPaste -cne 'singleClickPaste') {
        throw 'Invalid EcoPaste settings in the template'
    }
    $processes = @(Get-EcoPasteProcess)
    $hasSettings = Test-Path -LiteralPath $settingsPath -PathType Leaf
    $backupPath = $null
    if ($hasSettings) { $backupPath = "$settingsPath.bak-$(Get-Date -Format yyyyMMdd-HHmmss)" }
    $script:stage = 'state'
    $hasState = Test-Path -LiteralPath $statePath -PathType Leaf
    $oldHotkeys = Get-RegistryValue $advanced DisabledHotkeys
    $oldHistory = Get-RegistryValue $clipboard EnableClipboardHistory
    $hotkeys = [string]$oldHotkeys.Value
    if ($hotkeys -notmatch 'V') { $hotkeys += 'V' }
    $newHotkeys = @{ Kind = 'String'; Value = $hotkeys }
    $newHistory = @{ Kind = 'DWord'; Value = 0 }
    $user = "$env:USERDOMAIN\$env:USERNAME"

    if ($DryRun) {
        $exePlan = if ($exe) { $exe } else { '(resolved after winget installs EcoPaste)' }
        L "  [DRY] EcoPaste.exe: $exePlan"
        L "  [DRY] stop EcoPaste before writing settings (running processes: $($processes.Count))"
        if ($backupPath) { L "  [DRY] back up settings.json -> $backupPath" }
        else { L '  [DRY] no existing settings.json to back up' }
        L "  [DRY] copy template -> $settingsPath"
        $current = $null
        if ($hasSettings) {
            try { $current = Get-ClipboardSettings $settingsPath }
            catch { L '  [DRY] could not read current EcoPaste settings' }
        }
        foreach ($name in $expected.Keys) {
            $before = if ($current -and $null -ne $current[$name]) { $current[$name] } else { '(unknown or absent)' }
            L "  [DRY] $($name): $before -> $($expected[$name])"
        }
        if ($hasState) { L "  [DRY] keep the original snapshot at $statePath" }
        else { L "  [DRY] save the current registry values and backup path -> $statePath" }
        L "  [DRY] DisabledHotkeys: $(Format-RegistryValue $oldHotkeys) -> $(Format-RegistryValue $newHotkeys)"
        L "  [DRY] EnableClipboardHistory: $(Format-RegistryValue $oldHistory) -> $(Format-RegistryValue $newHistory)"
        foreach ($path in $run, $approved) {
            $before = if (Get-RegistryValue $path EcoPaste) { '(present)' } else { '(absent)' }
            L "  [DRY] EcoPaste in $($path): $before -> (absent)"
        }
        $script:stage = 'task'
        $task = Get-EcoPasteTask
        $taskBefore = if ($task) { "$($task.State), $($task.Principal.RunLevel)" } else { '(absent)' }
        L "  [DRY] EcoPaste task for $($user): $taskBefore -> logon + 10 s, every 5 min from now, least privilege"
        if ($RestartExplorer) { L '  [DRY] restart Explorer and wait up to 10 s for the shell' }
        else { L '  [DRY] Explorer restart skipped; the shortcut changes after Explorer restarts' }
        L '  [DRY] start task EcoPaste (--auto-launch), then verify the process, task, registry and settings'
        return
    }

    $script:stage = 'stop'
    if ($processes.Count) {
        $processes | Stop-Process -Force -PassThru | Wait-Process -Timeout 5
    }
    $script:stage = 'backup'
    if ($backupPath) {
        [IO.File]::Copy($settingsPath, $backupPath)
        L "  [OK] EcoPaste settings backup: $backupPath"
    }

    $script:stage = 'state'
    if (-not $hasState) {
        $state = [ordered]@{
            DisabledHotkeys = $oldHotkeys
            EnableClipboardHistory = $oldHistory
            BackupPath = $backupPath
        }
        New-Item -ItemType Directory -Path (Split-Path -Parent $statePath) -Force | Out-Null
        $pendingState = "$statePath.tmp"
        [IO.File]::WriteAllText($pendingState, ($state | ConvertTo-Json -Depth 4))
        [IO.File]::Move($pendingState, $statePath)
    }

    $script:stage = 'settings'
    New-Item -ItemType Directory -Path (Split-Path -Parent $settingsPath) -Force | Out-Null
    Copy-Item -LiteralPath $template -Destination $settingsPath -Force

    $script:stage = 'registry'
    Set-RegistryValue $advanced DisabledHotkeys $newHotkeys
    Set-RegistryValue $clipboard EnableClipboardHistory $newHistory
    Set-RegistryValue $run EcoPaste $null
    Set-RegistryValue $approved EcoPaste $null

    $script:stage = 'task'
    $user = [Security.SecurityElement]::Escape($user)
    $exe = [Security.SecurityElement]::Escape($exe)
    $now = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
    $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>EcoPaste in the user session: at logon and every 5 min if it is not running (Vorterm)</Description></RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>$user</UserId>
      <Delay>PT10S</Delay>
    </LogonTrigger>
    <TimeTrigger>
      <Enabled>true</Enabled>
      <StartBoundary>$now</StartBoundary>
      <Repetition><Interval>PT5M</Interval><StopAtDurationEnd>false</StopAtDurationEnd></Repetition>
    </TimeTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$user</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>7</Priority>
    <RestartOnFailure><Interval>PT1M</Interval><Count>3</Count></RestartOnFailure>
    <IdleSettings><StopOnIdleEnd>false</StopOnIdleEnd><RestartOnIdle>false</RestartOnIdle></IdleSettings>
  </Settings>
  <Actions Context="Author">
    <Exec><Command>$exe</Command><Arguments>--auto-launch</Arguments></Exec>
  </Actions>
</Task>
"@
    Register-ScheduledTask @taskArgs -Xml $xml -Force | Out-Null

    if ($RestartExplorer) {
        try { Restart-EcoPasteExplorer }
        catch {
            L "  [!!] Explorer restart: $($_.Exception.Message). Sign out and back in to apply the Win+V change."
            $script:fail += 'explorer'
        }
    }

    $script:stage = 'start'
    Start-ScheduledTask @taskArgs

    $script:stage = 'verify'
    # Task Scheduler can accept the start before the process appears in the session.
    $startWait = [Diagnostics.Stopwatch]::StartNew()
    do {
        $running = [bool](Get-EcoPasteProcess)
        if ($running) { break }
        Start-Sleep -Milliseconds 500
    } while ($startWait.Elapsed.TotalSeconds -lt 15)
    Report-Check $running 'process' "EcoPaste running: $running"
    $task = Get-EcoPasteTask
    Report-Check ($task.State -eq 'Running' -and $task.Principal.RunLevel -eq 'Limited') 'task-check' "EcoPaste task: state=$($task.State), run level=$($task.Principal.RunLevel)"
    $runAbsent = $null -eq (Get-RegistryValue $run EcoPaste)
    $approvedAbsent = $null -eq (Get-RegistryValue $approved EcoPaste)
    Report-Check ($runAbsent -and $approvedAbsent) 'run-key' "EcoPaste startup values absent: Run=$runAbsent, StartupApproved=$approvedAbsent"
    $actual = Get-ClipboardSettings $settingsPath
    $settingsOk = $true
    foreach ($name in $expected.Keys) {
        if ($null -eq $actual[$name] -or $actual[$name].GetType() -ne $expected[$name].GetType() -or
            $actual[$name] -cne $expected[$name]) { $settingsOk = $false }
    }
    Report-Check $settingsOk 'settings-check' "EcoPaste settings: openClipboard=$($actual.openClipboard), winV=$($actual.winV), maxCount=$($actual.maxCount), autoPaste=$($actual.autoPaste)"
}

$mutex = $null
$locked = $false
try {
    if (-not $DryRun) {
        # Serialize apply and Reset for this Windows user.
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $mutex = New-Object Threading.Mutex($false, "Global\Vorterm-EcoPaste-$sid")
        try { $locked = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $locked = $true }
        if (-not $locked) { throw 'Another EcoPaste configuration or Reset is in progress' }
    }
    if ($Remove) { Remove-EcoPasteConfig }
    else { Set-EcoPasteConfig }
} catch {
    L "  [!!] EcoPaste $($script:stage): $($_.Exception.Message)"
    $script:fail += $script:stage
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}

if ($PassThru) { [pscustomobject]@{ Ok = ($script:fail.Count -eq 0); Failures = [string[]]$script:fail } }
elseif ($script:fail.Count -gt 0) { exit 1 }
