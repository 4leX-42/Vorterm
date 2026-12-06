<#
.SYNOPSIS
    Configures the installed Snow Shot for Win+Shift+S, Print and Ctrl+Print.
.DESCRIPTION
    Backs up config.json, configures shortcuts and starts Snow Shot in the tray.
    -Remove restores the saved Windows shortcut settings and keeps the app and data.
    -DryRun previews the changes. -PassThru returns Ok and Failures.
    -Log accepts a script block for log messages.
    -RestartExplorer applies Windows shortcut changes in the current session.
    The internal BeforeLaunch callback returns true if another app already
    attempted an Explorer restart for the same shortcut changes.
#>
param(
    [switch]$DryRun,
    [scriptblock]$Log,
    [switch]$PassThru,
    [switch]$Remove,
    [switch]$RestartExplorer,
    [scriptblock]$BeforeLaunch
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\components\WindowsHotkeys.ps1')
$statePath = Join-Path $env:LOCALAPPDATA 'Vorterm\snowshot-state.json'
$exe = Join-Path $env:ProgramFiles 'SnowShot\bin\snow_shot.exe'
$dataPath = Join-Path $env:APPDATA 'SnowShot\snow_shot'
$configPath = Join-Path $dataPath 'config.json'
$keyboard = 'HKCU:\Control Panel\Keyboard'
$printValue = 'PrintScreenKeyForSnippingEnabled'
$userSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$taskPrefix = "Vorterm-SnowShot-Start-$userSid-"
$filenameFormat = 'Captura {YYYY-MM-DD HHmmss}'
$script:fail = @()
$script:stage = 'state'

function L([string]$Message) {
    if ($Log) { & $Log $Message | Out-Null } else { Write-Host $Message }
}

function Report-Check([bool]$Ok, [string]$Name, [string]$Message) {
    $tag = if ($Ok) { 'OK' } else { '!!' }
    L "  [$tag] $Message"
    if (-not $Ok) { $script:fail += $Name }
}

function Get-SnowShotProcess {
    Get-Process -Name snow_shot -ErrorAction SilentlyContinue | Where-Object SessionId -eq $sessionId
}

function Stop-SnowShot {
    Get-Process -Name snow_shot, 'snow-ocr-process*' -ErrorAction SilentlyContinue |
        Where-Object SessionId -eq $sessionId |
        Stop-Process -Force -PassThru | Wait-Process -Timeout 10
}

function Start-SnowShot {
    $taskName = $taskPrefix + [guid]::NewGuid().ToString('N')
    $action = New-ScheduledTaskAction -Execute $exe -Argument '--autostart' -WorkingDirectory (Split-Path -Parent $exe)
    $principal = New-ScheduledTaskPrincipal -UserId $userSid -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
    Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Settings $settings | Out-Null
    try {
        Start-ScheduledTask -TaskName $taskName
        for ($i = 0; $i -lt 30; $i++) {
            if (Get-SnowShotProcess) { return }
            Start-Sleep -Seconds 1
        }
        throw 'Snow Shot did not start in the interactive session'
    } finally {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
    }
}

function Get-SnowShotLogs {
    $logs = Join-Path $dataPath 'logs'
    if (Test-Path -LiteralPath $logs) {
        Get-ChildItem -LiteralPath $logs -Recurse -Filter 'snow-shot-*.log' -File
    }
}

function Get-NewShortcutRecords($Offsets) {
    foreach ($file in Get-SnowShotLogs) {
        $stream = [IO.File]::Open($file.FullName, 'Open', 'Read', ([IO.FileShare]'ReadWrite, Delete'))
        try {
            $offset = [long]$Offsets[$file.FullName]
            if ($offset -le $stream.Length) { $stream.Position = $offset }
            $reader = New-Object IO.StreamReader($stream)
            try { $reader.ReadToEnd() -split '\r?\n' | Where-Object { $_ -match 'shortcut\.registration' } }
            finally { $reader.Dispose() }
        } finally { $stream.Dispose() }
    }
}

function Set-ConfigProperty($Object, [string]$Name, $Value) {
    if ($Object.PSObject.Properties[$Name]) { $Object.$Name = $Value }
    else { $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

function Initialize-SnowShotInterop {
    if ('Vorterm.SnowShotWindows' -as [type]) { return }
    Add-Type -Namespace Vorterm -Name SnowShotWindows -MemberDefinition @'
    public delegate bool EnumProc(System.IntPtr window, System.IntPtr data);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc callback, System.IntPtr data);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(System.IntPtr window);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(System.IntPtr window, out uint pid);
    [DllImport("shell32.dll")] public static extern int SHGetKnownFolderPath(
        [MarshalAs(UnmanagedType.LPStruct)] System.Guid folder, uint flags, System.IntPtr token, out System.IntPtr path);
'@
}

function Get-ScreenshotDirectory {
    $folder = (New-Object -ComObject Shell.Application).NameSpace('shell:Screenshots')
    if ($folder) { return $folder.Self.Path }
    # The folder may not exist yet on a fresh Windows profile.
    $path = [IntPtr]::Zero
    try {
        $screenshots = [guid]'B7BEDE81-DF94-4682-A7D8-57A52620B86F'
        $hr = [Vorterm.SnowShotWindows]::SHGetKnownFolderPath($screenshots, 0x4000, [IntPtr]::Zero, [ref]$path)
        if ($hr -ne 0) { throw "Cannot resolve shell:Screenshots (HRESULT $hr)" }
        return [Runtime.InteropServices.Marshal]::PtrToStringUni($path)
    } finally {
        [Runtime.InteropServices.Marshal]::FreeCoTaskMem($path)
    }
}

function Test-SnowShotWindow([int[]]$ProcessIds) {
    $visible = @{ Found = $false }
    $callback = [Vorterm.SnowShotWindows+EnumProc]{
        param($window, $data)
        $owner = [uint32]0
        [void][Vorterm.SnowShotWindows]::GetWindowThreadProcessId($window, [ref]$owner)
        if ($ProcessIds -contains $owner -and [Vorterm.SnowShotWindows]::IsWindowVisible($window)) {
            $visible.Found = $true
            return $false
        }
        return $true
    }
    [void][Vorterm.SnowShotWindows]::EnumWindows($callback, [IntPtr]::Zero)
    return $visible.Found
}

function Remove-SnowShotConfig {
    if (-not (Test-Path -LiteralPath $statePath)) {
        L '  [..] Snow Shot state absent; nothing to reset'
        return
    }
    $state = [IO.File]::ReadAllText($statePath) | ConvertFrom-Json
    foreach ($name in 'DisabledHotkeys', $printValue) {
        if (-not $state.PSObject.Properties[$name]) { throw "Snow Shot state is missing $name" }
    }
    if ($DryRun) {
        L '  [DRY] Clean up one-shot tasks, release the S added by Vorterm and restore the Print Screen registry value'
        return
    }

    Get-ScheduledTask -TaskName "$taskPrefix*" -ErrorAction SilentlyContinue |
        Unregister-ScheduledTask -Confirm:$false
    Restore-VortermDisabledHotkey $state.DisabledHotkeys S ecopaste
    Set-RegistryValue $keyboard $printValue $state.$printValue
    $restored = Get-RegistryValue $keyboard $printValue
    if ($restored.Kind -ne $state.$printValue.Kind -or $restored.Value -cne $state.$printValue.Value) {
        throw 'Could not verify the restored Print Screen registry value'
    }
    Remove-Item -LiteralPath $statePath
    L '  [OK] Snow Shot Windows shortcuts restored. Sign out and back in to reload Windows shortcuts.'
}

function Set-SnowShotConfig {
    if ($DryRun) {
        L "  [DRY] Start Snow Shot once if needed, back up and patch $configPath"
        L '  [DRY] Add S to DisabledHotkeys, set PrintScreenKeyForSnippingEnabled to 0 and stop Windows clipping processes'
        L '  [DRY] Launch with --autostart, then verify settings, shortcut registration and tray startup'
        if ($BeforeLaunch) { & $BeforeLaunch | Out-Null }
        elseif ($RestartExplorer) { L '  [DRY] Restart Explorer before launching Snow Shot' }
        return
    }

    $script:stage = 'exe'
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'snow_shot.exe was not found' }
    Initialize-SnowShotInterop
    $directory = Get-ScreenshotDirectory
    if (-not $directory) { throw 'Cannot resolve the Windows screenshots directory' }
    $expectedDirectory = $directory -replace '\\', '/'

    $script:stage = 'state'
    if (-not (Test-Path -LiteralPath $statePath)) {
        $state = [ordered]@{
            DisabledHotkeys = (Get-RegistryValue $advanced DisabledHotkeys)
            $printValue = (Get-RegistryValue $keyboard $printValue)
        }
        Save-AppState $statePath $state
    }

    $script:stage = 'settings'
    if (-not (Test-Path -LiteralPath $configPath)) {
        if (-not (Get-SnowShotProcess)) { Start-SnowShot }
        for ($i = 0; $i -lt 30 -and -not (Test-Path -LiteralPath $configPath); $i++) { Start-Sleep -Seconds 1 }
        if (-not (Test-Path -LiteralPath $configPath)) { throw "Snow Shot did not create $configPath" }
        Start-Sleep -Seconds 2
    }
    Stop-SnowShot
    $backupPath = "$configPath.bak-$(Get-Date -Format yyyyMMdd-HHmmss-fff)"
    [IO.File]::Copy($configPath, $backupPath)
    L "  [OK] Snow Shot config backup: $backupPath"
    $config = [IO.File]::ReadAllText($configPath) | ConvertFrom-Json
    Set-ConfigProperty $config.global_shortcuts screenshot @(@{ portable = 'Meta+Shift+S' }, @{ portable = 'Print' })
    Set-ConfigProperty $config.global_shortcuts screenshot_ocr @(@{ portable = 'Ctrl+Print' })
    foreach ($name in @($config.global_mouse.PSObject.Properties.Name)) { $config.global_mouse.$name = [pscustomobject]@{} }
    Set-ConfigProperty $config.screenshot image_save_directory $expectedDirectory
    Set-ConfigProperty $config.screenshot auto_save_filename_format $filenameFormat
    Set-ConfigProperty $config.system auto_start_at_boot $true
    New-Item -ItemType Directory -Path $directory -Force | Out-Null
    $pending = "$configPath.vorterm-tmp"
    [IO.File]::WriteAllText($pending, ($config | ConvertTo-Json -Depth 64), (New-Object Text.UTF8Encoding $false))
    [IO.File]::Replace($pending, $configPath, [NullString]::Value)

    $script:stage = 'registry'
    Set-VortermDisabledHotkey S
    Set-RegistryValue $keyboard $printValue @{ Kind = 'DWord'; Value = 0 }
    Get-Process SnippingTool, ScreenClippingHost -ErrorAction SilentlyContinue |
        Where-Object SessionId -eq $sessionId | Stop-Process -Force
    $explorerRestartAttempted = $BeforeLaunch -and (& $BeforeLaunch)
    if ($RestartExplorer -and -not $explorerRestartAttempted) { Restart-VortermExplorer }

    $script:stage = 'start'
    $offsets = @{}
    foreach ($file in Get-SnowShotLogs) { $offsets[$file.FullName] = $file.Length }
    Start-SnowShot

    $script:stage = 'verify'
    $registeredPattern = '"outcome"\s*:\s*"registered"'
    $records = @()
    for ($i = 0; $i -lt 20; $i++) {
        $records = @(Get-NewShortcutRecords $offsets)
        if ($records.Count -ge 3) { break }
        Start-Sleep -Seconds 1
    }
    # Let the tray and remaining registration records settle.
    Start-Sleep -Seconds 2
    $records = @(Get-NewShortcutRecords $offsets)
    $registered = @($records | Where-Object { $_ -match $registeredPattern }).Count
    $failed = $records.Count - $registered
    Report-Check ($registered -ge 3 -and $failed -eq 0) 'hotkeys' "Snow Shot registrations this launch: $registered registered, $failed failed"

    $actual = [IO.File]::ReadAllText($configPath) | ConvertFrom-Json
    $mouseBindings = @($actual.global_mouse.PSObject.Properties | Where-Object {
        $null -eq $_.Value -or $_.Value -isnot [pscustomobject] -or @($_.Value.PSObject.Properties).Count
    })
    $settingsOk = $actual.global_mouse -and $mouseBindings.Count -eq 0 -and
        (($actual.global_shortcuts.screenshot.portable -join ',') -ceq 'Meta+Shift+S,Print') -and
        (($actual.global_shortcuts.screenshot_ocr.portable -join ',') -ceq 'Ctrl+Print') -and
        ($actual.screenshot.image_save_directory -ceq $expectedDirectory) -and
        ($actual.screenshot.auto_save_filename_format -ceq $filenameFormat) -and
        ($actual.system.auto_start_at_boot -is [bool] -and $actual.system.auto_start_at_boot)
    Report-Check $settingsOk 'settings' "Snow Shot settings verified: $settingsOk"
    $startup = Get-RegistryValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' SnowShot
    $startupOk = $startup.Value -match '(?i)snow_shot\.exe"?\s+--autostart(?:\s|$)'
    Report-Check $startupOk 'autostart' "Snow Shot Run entry with --autostart: $startupOk"
    $print = Get-RegistryValue $keyboard $printValue
    $windowsOk = (Get-RegistryValue $advanced DisabledHotkeys).Value -match 'S' -and
        $print.Kind -eq 'DWord' -and $print.Value -eq 0
    Report-Check $windowsOk 'windows-shortcuts' "Windows shortcut settings verified: $windowsOk"
    $processes = @(Get-SnowShotProcess)
    $inTray = $processes.Count -gt 0 -and -not (Test-SnowShotWindow $processes.Id)
    Report-Check $inTray 'tray' "Snow Shot running with no visible windows: $inTray"
}

$mutex = $null
$locked = $false
try {
    if (-not $DryRun) {
        $mutex = New-VortermAppMutex
        try { $locked = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $locked = $true }
        if (-not $locked) { throw 'Another optional app configuration or Reset is in progress' }
    }
    if ($Remove) { Remove-SnowShotConfig } else { Set-SnowShotConfig }
} catch {
    L "  [!!] Snow Shot $($script:stage): $($_.Exception.Message)"
    $script:fail += $script:stage
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    if ($mutex) { $mutex.Dispose() }
}

if ($PassThru) {
    [pscustomobject]@{ Ok = ($script:fail.Count -eq 0); Failures = @($script:fail) }
} elseif ($script:fail.Count) {
    throw "Snow Shot: $($script:fail -join ', ')"
}
