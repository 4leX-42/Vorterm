# Shared Windows shortcut ownership for the optional app components.
$advanced = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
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
    # Older EcoPaste state files can represent an absent value as {}.
    if (-not $Entry.Kind) {
        if (Get-RegistryValue $Path $Name) {
            Remove-ItemProperty -LiteralPath $Path -Name $Name
        }
        return
    }
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -PropertyType $Entry.Kind -Value $Entry.Value -Force | Out-Null
}

function Save-AppState($Path, $State) {
    New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
    $pending = "$Path.tmp"
    [IO.File]::WriteAllText($pending, ($State | ConvertTo-Json -Depth 8))
    if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($pending, $Path, [NullString]::Value) }
    else { [IO.File]::Move($pending, $Path) }
}

function Set-VortermDisabledHotkey([string]$Letter) {
    $current = Get-RegistryValue $advanced DisabledHotkeys
    if ([string]$current.Value -notmatch $Letter) {
        Set-RegistryValue $advanced DisabledHotkeys @{ Kind = 'String'; Value = ([string]$current.Value + $Letter) }
    }
}

function Restore-VortermDisabledHotkey($Original, [string]$Letter, [string]$Peer) {
    if ([string]$Original.Value -match $Letter) { return }
    $current = Get-RegistryValue $advanced DisabledHotkeys
    $ownedLetter = [regex]::new($Letter, 'IgnoreCase')
    $remaining = $ownedLetter.Replace([string]$current.Value, '', 1)

    # If the peer was configured second, its snapshot includes our letter.
    # Rebase that snapshot before releasing our letter so either reset order works.
    $peerPath = Join-Path (Split-Path -Parent $statePath) "$Peer-state.json"
    if (Test-Path -LiteralPath $peerPath) {
        $peerState = [IO.File]::ReadAllText($peerPath) | ConvertFrom-Json
        $peerOriginal = $peerState.DisabledHotkeys
        if ([string]$peerOriginal.Value -match $Letter) {
            $peerRemaining = $ownedLetter.Replace([string]$peerOriginal.Value, '', 1)
            $peerState.DisabledHotkeys = if ($peerRemaining -ceq [string]$Original.Value) { $Original }
                else { @{ Kind = $peerOriginal.Kind; Value = $peerRemaining } }
            Save-AppState $peerPath $peerState
        }
    }

    if ($remaining -ceq [string]$Original.Value) {
        $target = $Original
    } elseif ($remaining -cne [string]$current.Value) {
        $target = @{ Kind = $current.Kind; Value = $remaining }
    } else {
        return
    }
    Set-RegistryValue $advanced DisabledHotkeys $target
    $restored = Get-RegistryValue $advanced DisabledHotkeys
    if ($restored.Kind -ne $target.Kind -or $restored.Value -cne $target.Value) {
        throw 'Could not verify the restored DisabledHotkeys registry value'
    }
}

function New-VortermAppMutex {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    New-Object Threading.Mutex($false, "Global\Vorterm-AppHotkeys-$sid")
}

function Restart-VortermExplorer {
    $oldExplorer = @(Get-Process -Name explorer -ErrorAction SilentlyContinue |
        Where-Object SessionId -eq $sessionId)
    if ($oldExplorer.Count) {
        $oldExplorer | Stop-Process -Force
        for ($i = 0; $i -lt 10; $i++) {
            Start-Sleep -Seconds 1
            $shell = Get-Process -Name explorer -ErrorAction SilentlyContinue |
                Where-Object { $_.SessionId -eq $sessionId -and $_.Id -notin $oldExplorer.Id }
            if ($shell) { return }
        }
    }
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Explorer did not restart. Sign out and back in to apply the shortcut change.'
    }
    Start-Process explorer.exe
}
