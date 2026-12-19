function New-SshKeyPair {
    $sshDir  = Join-Path $env:USERPROFILE '.ssh'
    $keyPath = Join-Path $sshDir 'id_ed25519'

    Write-Status "[-] [SSH keypair] generating ed25519 key" 'Cyan'
    try {
        if (Test-Path $keyPath) {
            Write-Status "[+] [SSH keypair] already exists at $keyPath" 'DarkGray'
            Add-Result -Name 'SSH keypair' -Status Installed -Detail 'already present'
            return $true
        }

        if (-not (Test-Path $sshDir)) {
            New-Item -ItemType Directory -Path $sshDir -Force | Out-Null
        }

        # Use '""' for empty -N; PowerShell drops truly-empty native args.
        Invoke-NativeQuiet { ssh-keygen -t ed25519 -f $keyPath -N '""' -q *>$null }
        if ($LASTEXITCODE -ne 0) {
            throw "ssh-keygen exited with code $LASTEXITCODE"
        }

        Write-Status "[+] [SSH keypair] generated $keyPath" 'Green'
        Add-Result -Name 'SSH keypair' -Status Installed -Detail $keyPath
        return $true
    } catch {
        Write-Status "[!] [SSH keypair] failed: $($_.Exception.Message)" 'Yellow'
        Add-Result -Name 'SSH keypair' -Status Skipped -Detail $_.Exception.Message
        return $false
    }
}

function Install-SshConfig {
    Write-Status "[-] [SSH config] copying to attacker ~/.ssh/config" 'Cyan'
    try {
        $source = @(
            (Join-Path $script:RedWindowsRoot 'lib\ssh-config'),
            (Join-Path $script:ToolsRoot 'lib\ssh-config')
        ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

        if (-not $source) {
            throw 'lib\ssh-config not found under RedWindowsRoot or ToolsRoot'
        }

        $destPaths = @()
        if ($script:AttackerUsername) {
            $destPaths += (Join-Path "C:\Users\$($script:AttackerUsername)" '.ssh\config')
        }
        $current = Join-Path $env:USERPROFILE '.ssh\config'
        if ($destPaths -notcontains $current) {
            $destPaths += $current
        }

        foreach ($dest in $destPaths) {
            $sshDir = Split-Path -Parent $dest
            if (-not (Test-Path -LiteralPath $sshDir)) {
                New-Item -ItemType Directory -Path $sshDir -Force | Out-Null
            }
            Copy-Item -LiteralPath $source -Destination $dest -Force
            Write-Status "[+] [SSH config] $source -> $dest" 'Green'
        }

        Add-Result -Name 'SSH config' -Status Installed -Detail ($destPaths -join ', ')
        return $true
    } catch {
        Write-Status "[!] [SSH config] failed: $($_.Exception.Message)" 'Yellow'
        Add-Result -Name 'SSH config' -Status Skipped -Detail $_.Exception.Message
        return $false
    }
}

function Set-SshCopyIdFunction {
    Write-Status "[-] [ssh-copy-id] adding function to PowerShell profile" 'Cyan'
    try {
        if ((Test-Path $PROFILE) -and (Select-String -Path $PROFILE -Pattern '^function ssh-copy-id' -Quiet)) {
            Write-Status "[+] [ssh-copy-id] already present in $PROFILE" 'DarkGray'
            Add-Result -Name 'ssh-copy-id function' -Status Installed -Detail 'already present'
            return $true
        }

        $profileDir = Split-Path -Path $PROFILE -Parent
        if (-not (Test-Path $profileDir)) {
            New-Item -ItemType Directory -Path $profileDir -Force | Out-Null
        }

        $funcDef = @'

function ssh-copy-id {
    param(
        [string]$Server,
        [string]$IdentityFile = "$env:USERPROFILE\.ssh\id_ed25519.pub",
        [Alias('h')]
        [switch]$Help
    )

    $usage = "Usage: ssh-copy-id <user@host> [-IdentityFile <path>] (default: $IdentityFile)"

    if ($Help -or -not $Server) {
        Write-Host $usage
        return
    }

    if (-not (Test-Path $IdentityFile)) {
        Write-Host "ssh-copy-id: identity file not found: $IdentityFile" -ForegroundColor Yellow
        Write-Host $usage
        return
    }

    try {
        Get-Content $IdentityFile | ssh $Server "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
        if ($LASTEXITCODE -ne 0) {
            throw "ssh exited with code $LASTEXITCODE"
        }
    } catch {
        Write-Host "ssh-copy-id: $($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host $usage
    }
}
'@
        Add-Content -Path $PROFILE -Value $funcDef

        Write-Status "[+] [ssh-copy-id] added to $PROFILE" 'Green'
        Add-Result -Name 'ssh-copy-id function' -Status Installed -Detail $PROFILE
        return $true
    } catch {
        Write-Status "[!] [ssh-copy-id] failed: $($_.Exception.Message)" 'Yellow'
        Add-Result -Name 'ssh-copy-id function' -Status Skipped -Detail $_.Exception.Message
        return $false
    }
}

function Set-TerminalHostsProfileFunction {
    Write-Status "[-] [Set-TerminalHosts] adding function to PowerShell profile" 'Cyan'
    try {
        $scriptPath = Join-Path $script:ToolsRoot 'Set-TerminalHosts.ps1'
        if (-not (Test-Path -LiteralPath $scriptPath)) {
            throw "$scriptPath not found - run Set-WindowsTerminalConfig first"
        }

        $funcDef = @"

# BEGIN RedWindows Set-TerminalHosts
function Set-TerminalHosts {
    `$scriptPath = '$($scriptPath.Replace("'", "''"))'
    if (-not (Test-Path -LiteralPath `$scriptPath)) {
        Write-Host "Set-TerminalHosts: script not found: `$scriptPath" -ForegroundColor Yellow
        return
    }
    & `$scriptPath @args
}
# END RedWindows Set-TerminalHosts
"@

        $profilePaths = @(
            (Join-Path $env:USERPROFILE 'Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1'),
            (Join-Path $env:USERPROFILE 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1'),
            (Join-Path "C:\Users\$($script:AttackerUsername)" 'Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1'),
            (Join-Path "C:\Users\$($script:AttackerUsername)" 'Documents\PowerShell\Microsoft.PowerShell_profile.ps1')
        ) | Select-Object -Unique

        $updated = 0
        foreach ($profilePath in $profilePaths) {
            $profileDir = Split-Path -Path $profilePath -Parent
            if (-not (Test-Path -LiteralPath $profileDir)) {
                New-Item -ItemType Directory -Path $profileDir -Force | Out-Null
            }

            $existing = ''
            if (Test-Path -LiteralPath $profilePath) {
                $existing = Get-Content -LiteralPath $profilePath -Raw
                if ($null -eq $existing) { $existing = '' }
                $existing = [regex]::Replace($existing, '(?s)# BEGIN RedWindows Set-TerminalHosts.*?# END RedWindows Set-TerminalHosts\r?\n?', '')
                # Drop the pre-marker wrapper (param list that blocked -Name).
                $existing = [regex]::Replace($existing, '(?ms)^function Set-TerminalHosts\s*\{(?:[^{}]|\{(?:[^{}]|\{[^{}]*\})*\})*\}\r?\n?', '')
            }

            Set-Content -LiteralPath $profilePath -Value (($existing.TrimEnd()) + $funcDef) -Encoding UTF8
            $updated++
        }

        if ($updated -eq 0) {
            Write-Status "[+] [Set-TerminalHosts] already present in profile(s)" 'DarkGray'
            Add-Result -Name 'Set-TerminalHosts function' -Status Installed -Detail 'already present'
        } else {
            Write-Status "[+] [Set-TerminalHosts] added to $updated profile(s) - run Set-TerminalHosts in a new shell" 'Green'
            Add-Result -Name 'Set-TerminalHosts function' -Status Installed -Detail "$updated profile(s)"
        }
        return $true
    } catch {
        Write-Status "[!] [Set-TerminalHosts] profile update failed: $($_.Exception.Message)" 'Yellow'
        Add-Result -Name 'Set-TerminalHosts function' -Status Skipped -Detail $_.Exception.Message
        return $false
    }
}

function Invoke-RebuildTool {
    param(
        [Parameter(Mandatory)]
        [string]$Tool
    )

    $dispatch = [ordered]@{
        'ConfuserEx'  = { Install-ConfuseEx }
        'FaceDancer'  = { Install-FaceDancerOffline }
        'CrystalKit'  = { Install-CrystalKit }
        'Reflectra'   = { Install-Reflectra }
        'Client'      = { Install-Client }
    }

    if (-not $dispatch.ContainsKey($Tool)) {
        Write-Status "[!] [Rebuild] unknown tool '$Tool'" 'Yellow'
        Write-Status "    Available: $($dispatch.Keys -join ', ')" 'Yellow'
        return $false
    }

    Write-Status "[-] [Rebuild] rebuilding $Tool" 'Cyan'
    return (& $dispatch[$Tool])
}

function Set-Rebuild {
    $rebuildPath = Join-Path $script:ToolsRoot 'Rebuild.ps1'

    Write-Status "[-] [Rebuild script] generating $rebuildPath" 'Cyan'
    try {
        $content = @'
#Requires -RunAsAdministrator
param(
    [Parameter(Mandatory)]
    [string]$Tool
)
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'RedWindows.ps1')
$script:RebuildOnly = $true
Initialize-Environment
Invoke-RebuildTool -Tool $Tool
'@
        Set-Content -LiteralPath $rebuildPath -Value $content -NoNewline -Encoding UTF8

        Write-Status "[+] [Rebuild script] generated $rebuildPath" 'Green'
        Write-Status "    Usage: Rebuild.ps1 -Tool <name>  (ConfuserEx, FaceDancer, CrystalKit, Reflectra, Client)" 'DarkGray'
        Add-Result -Name 'Rebuild script' -Status Installed -Detail $rebuildPath
        return $true
    } catch {
        Write-Status "[!] [Rebuild script] failed: $($_.Exception.Message)" 'Yellow'
        Add-Result -Name 'Rebuild script' -Status Skipped -Detail $_.Exception.Message
        return $false
    }
}

function Clear-EventLogs {
    Write-Status "[-] [Event logs] clearing" 'Cyan'
    try {
        $logs = Get-WinEvent -ListLog * -Force -ErrorAction SilentlyContinue
        $cleared = 0
        $failed = 0
        foreach ($log in $logs) {
            # wevtutil stderr can terminate under EAP Stop; use Invoke-NativeQuiet.
            Invoke-NativeQuiet { wevtutil.exe cl "$($log.LogName)" *>$null }
            if ($LASTEXITCODE -eq 0) { $cleared++ } else { $failed++ }
        }

        $historyPath = (Get-PSReadLineOption).HistorySavePath
        if ($historyPath -and (Test-Path $historyPath)) {
            Remove-Item -Path $historyPath -Force -ErrorAction SilentlyContinue
        }
        Clear-History -ErrorAction SilentlyContinue

        Write-Status "[+] [Event logs] cleared $cleared/$($logs.Count) logs ($failed could not be cleared), PowerShell history removed" 'Green'
        Add-Result -Name 'Event logs' -Status Installed -Detail "cleared $cleared/$($logs.Count)"
    } catch {
        Write-Status "[!] [Event logs] failed: $($_.Exception.Message)" 'Yellow'
        Add-Result -Name 'Event logs' -Status Skipped -Detail $_.Exception.Message
    }
}

function Optimize-VmDisk {
    $vmwareToolboxCmd = 'C:\Program Files\VMware\VMware Tools\VMwareToolboxCmd.exe'

    # VMware Tools expects C:\ (C: alone fails with "Unable to find partition C:").
    Write-Status "[-] [Disk shrink] running VMwareToolboxCmd disk shrink C:\" 'Cyan'
    try {
        if (-not (Test-Path $vmwareToolboxCmd)) {
            Write-Status "[!] [Disk shrink] VMware Tools not found - skipping" 'Yellow'
            Add-Result -Name 'Disk shrink' -Status Skipped -Detail 'VMwareToolboxCmd.exe not found'
            return $false
        }

        # Capture stderr via Invoke-NativeQuiet so EAP Stop doesn't abort before LASTEXITCODE.
        $raw = Invoke-NativeQuiet { & $vmwareToolboxCmd disk shrink 'C:\' 2>&1 }
        $output = ($raw | ForEach-Object { "$_" }) -join ' '
        $output = ($output -replace '\s+', ' ').Trim()
        $exitCode = $LASTEXITCODE

        if ($exitCode -eq 0) {
            if ($output) { Write-Status $output 'DarkGray' }
            Write-Status "[+] [Disk shrink] completed" 'Green'
            Add-Result -Name 'Disk shrink' -Status Installed -Detail 'VMwareToolboxCmd disk shrink C:\'
            return $true
        }

        # Exit 72 / "disabled" is normal for linked clones, snapshots, thick/preallocated disks.
        if ($exitCode -eq 72 -or $output -match 'Shrink disk is disabled|Shrinking is disabled') {
            Write-Status "[!] [Disk shrink] disabled on this VM (linked clone, snapshot, or preallocated disk) - skipping" 'Yellow'
            Add-Result -Name 'Disk shrink' -Status Skipped -Detail 'disabled by VMware (clone/snapshot/preallocated)'
            return $false
        }

        Write-Status "[!] [Disk shrink] exited with code $exitCode - skipping" 'Yellow'
        if ($output) { Write-Status $output 'DarkGray' }
        Add-Result -Name 'Disk shrink' -Status Skipped -Detail "exit $exitCode"
        return $false
    } catch {
        Write-Status "[!] [Disk shrink] failed: $($_.Exception.Message)" 'Yellow'
        Add-Result -Name 'Disk shrink' -Status Skipped -Detail $_.Exception.Message
        return $false
    }
}

function Get-WindowsTerminalV5Guid {
    param(
        [Parameter(Mandatory)]
        [string]$Name,
        [guid]$Namespace = '2bde4a90-d05f-401c-9492-e40884ead1d8'
    )
    $nsBytes = $Namespace.ToByteArray()
    [Array]::Reverse($nsBytes, 0, 4)
    [Array]::Reverse($nsBytes, 4, 2)
    [Array]::Reverse($nsBytes, 6, 2)
    $sha1 = [System.Security.Cryptography.SHA1]::Create()
    try {
        $hash = $sha1.ComputeHash($nsBytes + [System.Text.Encoding]::Unicode.GetBytes($Name))
    } finally {
        $sha1.Dispose()
    }
    $hash[6] = [byte](($hash[6] -band 0x0F) -bor 0x50)
    $hash[8] = [byte](($hash[8] -band 0x3F) -bor 0x80)
    # Slice yields Object[] in Windows PowerShell; [guid] needs a byte[].
    $guidBytes = [byte[]]$hash[0..15]
    [Array]::Reverse($guidBytes, 0, 4)
    [Array]::Reverse($guidBytes, 4, 2)
    [Array]::Reverse($guidBytes, 6, 2)
    return [guid]$guidBytes
}

function Get-WindowsTerminalOwnedProfileNames {
    @(
        'Team Server'
        'RD1'
        'RD2'
        'RD3'
        'Payload'
        'Kali'
        'File Server'
        'Exfil Server'
        'Command Prompt Admin'
    )
}

function Test-WindowsTerminalPlaceholderCommandLine {
    param([string]$CommandLine)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $true }
    return $CommandLine -match '<(TeamServer|RD[123]|Payload|Kali)IP>' -or
        $CommandLine -match 'domain_of_file_(exfil_)?server\.com'
}

function Get-WindowsTerminalUbuntuIcon {
    param([string]$PicturesDir)
    foreach ($name in @('linux.ico', 'ubuntu.ico', 'ubuntu.png')) {
        $path = Join-Path $PicturesDir $name
        if (Test-Path -LiteralPath $path) { return $path }
    }
    return (Join-Path $PicturesDir 'linux.ico')
}

function ConvertTo-WindowsTerminalJson {
    param($Settings)
    $jsonOut = $Settings | ConvertTo-Json -Depth 100
    return ($jsonOut -replace '\\/', '/')
}

function Update-WindowsTerminalUbuntuProfiles {
    param(
        [Parameter(Mandatory)]
        [object[]]$List,
        [string]$PicturesDir
    )
    $icon = Get-WindowsTerminalUbuntuIcon -PicturesDir $PicturesDir
    foreach ($p in $List) {
        $source = [string]$p.source
        $name = [string]$p.name
        if ($source -eq 'Windows.Terminal.Wsl' -and $name -match 'Ubuntu') {
            $p.hidden = $true
        }
        if ($source -like 'CanonicalGroupLimited.Ubuntu*') {
            $p.hidden = $false
            if ($p.PSObject.Properties['icon']) {
                $p.icon = $icon
            } else {
                $p | Add-Member -NotePropertyName icon -NotePropertyValue $icon
            }
        }
    }
}

function Merge-WindowsTerminalOwnedProfiles {
    param(
        $ExistingSettings,
        $TemplateSettings,
        [string]$PicturesDir
    )
    $existingList = [System.Collections.Generic.List[object]]::new()
    foreach ($p in @($ExistingSettings.profiles.list)) {
        [void]$existingList.Add($p)
    }
    $templateList = @($TemplateSettings.profiles.list)

    foreach ($name in (Get-WindowsTerminalOwnedProfileNames)) {
        $fromTemplate = $templateList | Where-Object { $_.name -eq $name } | Select-Object -First 1
        if (-not $fromTemplate) { continue }
        $clone = $fromTemplate | ConvertTo-Json -Depth 20 | ConvertFrom-Json
        $existing = $existingList | Where-Object { $_.name -eq $name } | Select-Object -First 1
        if ($existing) {
            if ($clone.icon) {
                if ($existing.PSObject.Properties['icon']) {
                    $existing.icon = $clone.icon
                } else {
                    $existing | Add-Member -NotePropertyName icon -NotePropertyValue $clone.icon
                }
            }
            if (Test-WindowsTerminalPlaceholderCommandLine ([string]$existing.commandline)) {
                $existing.commandline = $clone.commandline
            }
        } else {
            [void]$existingList.Add($clone)
        }
    }

    $merged = $existingList.ToArray()
    Update-WindowsTerminalUbuntuProfiles -List $merged -PicturesDir $PicturesDir
    $ExistingSettings.profiles.list = $merged
    return $ExistingSettings
}

function Get-WindowsTerminalWslProfileJson {
    # Seed only the auto WSL fragment as hidden. Do not invent Canonical AppX
    # GUIDs — Terminal assigns those on first launch, and they are not UUID v5
    # of the package family name (this image uses CanonicalGroupLimited.Ubuntu_*
    # with guid {51855cb2-8cce-5362-8f54-464b92b32386}, not Ubuntu22.04LTS).
    $blocks = [System.Collections.Generic.List[string]]::new()

    $ubuntuPkg = Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'CanonicalGroupLimited.Ubuntu*' } |
        Select-Object -First 1

    $distro = $null
    if (Get-Command Get-WslDistroName -ErrorAction SilentlyContinue) {
        $distro = Get-WslDistroName
    }
    if ($distro) {
        $wslGuid = Get-WindowsTerminalV5Guid -Name $distro
        if (-not $ubuntuPkg) {
            [void]$blocks.Add(@"
            {
                "commandline": "wsl.exe -d $distro",
                "guid": "{58ad8b0c-3ef8-5f4d-87d3-6bf403d3a4f8}",
                "hidden": false,
                "icon": "__PICTURES__\\linux.ico",
                "name": "$distro",
                "startingDirectory": "~"
            }
"@)
        }
        [void]$blocks.Add(@"
            {
                "guid": "{$wslGuid}",
                "hidden": true,
                "name": "$distro",
                "source": "Windows.Terminal.Wsl"
            }
"@)
    }

    if ($blocks.Count -eq 0) { return '' }
    return ",`r`n" + ($blocks -join ",`r`n")
}

function Set-WindowsTerminalConfig {
    Write-Status "[-] [Windows Terminal] copying icons and writing settings.json" 'Cyan'
    try {
        $attackerHome = Join-Path 'C:\Users' $script:AttackerUsername
        $picturesDir  = Join-Path $attackerHome 'Pictures'
        $sshKeyPath   = Join-Path $attackerHome '.ssh\id_ed25519'
        $appDataLocal = Join-Path $attackerHome 'AppData\Local'

        $iconsSrc = @(
            (Join-Path $script:RedWindowsRoot 'lib\icons'),
            (Join-Path $script:ToolsRoot 'lib\icons')
        ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

        $templatePath = @(
            (Join-Path $script:RedWindowsRoot 'lib\windows-terminal-settings.json'),
            (Join-Path $script:ToolsRoot 'lib\windows-terminal-settings.json')
        ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

        if (-not $iconsSrc) {
            throw 'lib\icons not found under RedWindowsRoot or ToolsRoot'
        }
        if (-not $templatePath) {
            throw 'lib\windows-terminal-settings.json not found'
        }

        if (-not (Test-Path -LiteralPath $picturesDir)) {
            New-Item -ItemType Directory -Path $picturesDir -Force | Out-Null
        }
        Copy-Item -Path (Join-Path $iconsSrc '*') -Destination $picturesDir -Force
        Write-Status "[+] [Windows Terminal] icons -> $picturesDir" 'Green'

        $pkgRoot = Get-ChildItem -Path (Join-Path $appDataLocal 'Packages') -Directory -Filter 'Microsoft.WindowsTerminal_*' -ErrorAction SilentlyContinue |
            Sort-Object Name |
            Select-Object -First 1

        if (-not $pkgRoot) {
            # Terminal may not have been launched yet; create the usual package folder name.
            $pkgRootPath = Join-Path $appDataLocal 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe'
            New-Item -ItemType Directory -Path (Join-Path $pkgRootPath 'LocalState') -Force | Out-Null
            $pkgRoot = Get-Item -LiteralPath $pkgRootPath
            Write-Status "[!] [Windows Terminal] package folder not found - created $pkgRootPath" 'Yellow'
        }

        $localState = Join-Path $pkgRoot.FullName 'LocalState'
        if (-not (Test-Path -LiteralPath $localState)) {
            New-Item -ItemType Directory -Path $localState -Force | Out-Null
        }

        # JSON needs escaped backslashes in string values.
        $sshKeyJson   = $sshKeyPath.Replace('\', '\\')
        $picturesJson = $picturesDir.Replace('\', '\\')
        $templateJson = Get-Content -LiteralPath $templatePath -Raw -Encoding UTF8
        $templateJson = $templateJson.Replace('__SSH_KEY__', $sshKeyJson).Replace('__PICTURES__', $picturesJson)

        $settingsPath = Join-Path $localState 'settings.json'
        $existing = $null
        if (Test-Path -LiteralPath $settingsPath) {
            try {
                $existing = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            } catch {
                Write-Status "[!] [Windows Terminal] existing settings.json not parseable - replacing" 'Yellow'
            }
        }

        if ($existing) {
            $parseJson = $templateJson.Replace('__WSL_PROFILES__', '')
            $template = $parseJson | ConvertFrom-Json
            $merged = Merge-WindowsTerminalOwnedProfiles -ExistingSettings $existing -TemplateSettings $template -PicturesDir $picturesDir
            $json = ConvertTo-WindowsTerminalJson -Settings $merged
            $backup = "$settingsPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
            Copy-Item -LiteralPath $settingsPath -Destination $backup -Force
            Write-Status "[+] [Windows Terminal] merged SSH profiles into existing settings (backup $backup)" 'Green'
        } else {
            $json = $templateJson.Replace('__WSL_PROFILES__', (Get-WindowsTerminalWslProfileJson))
        }

        Set-Content -LiteralPath $settingsPath -Value $json -Encoding UTF8 -Force
        Write-Status "[+] [Windows Terminal] wrote $settingsPath" 'Green'

        $hostsSrc = @(
            (Join-Path $script:RedWindowsRoot 'Set-TerminalHosts.ps1'),
            (Join-Path $script:ToolsRoot 'Set-TerminalHosts.ps1')
        ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        if ($hostsSrc) {
            $hostsDst = Join-Path $script:ToolsRoot 'Set-TerminalHosts.ps1'
            # By later stages this script runs from C:\Tools itself, so hostsSrc
            # and hostsDst can be the same file - Copy-Item rejects that.
            if ([System.IO.Path]::GetFullPath($hostsSrc) -ne [System.IO.Path]::GetFullPath($hostsDst)) {
                Copy-Item -LiteralPath $hostsSrc -Destination $hostsDst -Force
            }
            Write-Status "[+] [Windows Terminal] helper -> $hostsDst" 'Green'
        }

        if (Test-Path -LiteralPath $settingsPath) {
            $live = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($live.profiles -and $live.profiles.list) {
                $liveList = @($live.profiles.list)
                Update-WindowsTerminalUbuntuProfiles -List $liveList -PicturesDir $picturesDir
                $live.profiles.list = $liveList
                Set-Content -LiteralPath $settingsPath -Value (ConvertTo-WindowsTerminalJson $live) -Encoding UTF8 -Force
            }
        }

        Add-Result -Name 'Windows Terminal' -Status Installed -Detail $settingsPath
        return $true
    } catch {
        Write-Status "[!] [Windows Terminal] failed: $($_.Exception.Message)" 'Yellow'
        Add-Result -Name 'Windows Terminal' -Status Skipped -Detail $_.Exception.Message
        return $false
    }
}

function Set-TaskbarPins {
    # Win10: LayoutModification.xml. Win11: TaskBar folder method (.lnk copy).
    Write-Status "[-] [Taskbar] pinning VS Code, File Explorer" 'Cyan'
    try {
        $osBuild = [System.Environment]::OSVersion.Version.Build
        $isWin11 = $osBuild -ge 22000
        $user = $script:AttackerUsername
        if (-not $user) { $user = 'attacker' }
        $userHome = Join-Path 'C:\Users' $user
        $local = Join-Path $userHome 'AppData\Local'
        $roaming = Join-Path $userHome 'AppData\Roaming'
        $pinDir = Join-Path $roaming 'Microsoft\Windows\Start Menu\Programs'

        $codeCmd = Get-Command code.cmd -ErrorAction SilentlyContinue
        $codeFromCmd = $null
        if ($codeCmd) {
            $maybe = Join-Path (Split-Path -Parent $codeCmd.Source) '..\Code.exe'
            if (Test-Path -LiteralPath $maybe) {
                $codeFromCmd = [System.IO.Path]::GetFullPath($maybe)
            }
        }

        $desktopTargets = [ordered]@{
            'Visual Studio Code' = @(
                (Join-Path $local 'Programs\Microsoft VS Code\Code.exe'),
                'C:\Program Files\Microsoft VS Code\Code.exe',
                $codeFromCmd
            )
            'File Explorer'      = @(
                (Join-Path $env:WINDIR 'explorer.exe')
            )
        }

        Remove-Item -LiteralPath (Join-Path $pinDir 'Windows Terminal.lnk') -Force -ErrorAction SilentlyContinue
        $pinnedWt = Join-Path $roaming 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Windows Terminal.lnk'
        Remove-Item -LiteralPath $pinnedWt -Force -ErrorAction SilentlyContinue

        $pinXmlLines = [System.Collections.Generic.List[string]]::new()
        $names = [System.Collections.Generic.List[string]]::new()
        $wshell = New-Object -ComObject WScript.Shell
        if (-not (Test-Path -LiteralPath $pinDir)) {
            New-Item -ItemType Directory -Path $pinDir -Force | Out-Null
        }

        foreach ($name in $desktopTargets.Keys) {
            $exe = $desktopTargets[$name] | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
            if (-not $exe) {
                Write-Status "[!] [Taskbar] $name not found - skip" 'Yellow'
                continue
            }
            $lnkPath = Join-Path $pinDir "$name.lnk"
            $lnk = $wshell.CreateShortcut($lnkPath)
            $lnk.TargetPath = $exe
            $lnk.IconLocation = "$exe,0"
            $parent = Split-Path -Parent $exe
            if ($parent) { $lnk.WorkingDirectory = $parent }
            $lnk.Save()
            [void]$pinXmlLines.Add("        <taskbar:DesktopApp DesktopApplicationLinkPath=`"$lnkPath`"/>")
            [void]$names.Add($name)
        }
        if ($pinXmlLines.Count -eq 0) { throw 'no pin targets found' }

        if ($isWin11) {
            $taskbarDir = Join-Path $roaming 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
            if (-not (Test-Path -LiteralPath $taskbarDir)) {
                New-Item -ItemType Directory -Path $taskbarDir -Force | Out-Null
            }
            foreach ($name in $names) {
                Copy-Item -LiteralPath (Join-Path $pinDir "$name.lnk") -Destination (Join-Path $taskbarDir "$name.lnk") -Force
            }
        } else {
            $pinXml = $pinXmlLines -join "`r`n"
            $xml = @"
<?xml version="1.0" encoding="utf-8"?>
<LayoutModificationTemplate xmlns="http://schemas.microsoft.com/Start/2014/LayoutModification" xmlns:defaultlayout="http://schemas.microsoft.com/Start/2014/FullDefaultLayout" xmlns:start="http://schemas.microsoft.com/Start/2014/StartLayout" xmlns:taskbar="http://schemas.microsoft.com/Start/2014/TaskbarLayout" Version="1">
  <CustomTaskbarLayoutCollection PinListPlacement="Replace">
    <defaultlayout:TaskbarLayout>
      <taskbar:TaskbarPinList>
$pinXml
      </taskbar:TaskbarPinList>
    </defaultlayout:TaskbarLayout>
  </CustomTaskbarLayoutCollection>
</LayoutModificationTemplate>
"@
            $shellDir = Join-Path $local 'Microsoft\Windows\Shell'
            New-Item -ItemType Directory -Path $shellDir -Force | Out-Null
            $layoutPath = Join-Path $shellDir 'LayoutModification.xml'
            $utf8 = New-Object System.Text.UTF8Encoding $false
            [System.IO.File]::WriteAllText($layoutPath, $xml.Trim() + "`r`n", $utf8)

            Remove-Item -LiteralPath (Join-Path $shellDir 'DefaultLayouts.xml') -Force -ErrorAction SilentlyContinue
        }

        Remove-Item -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Taskband' -Recurse -Force -ErrorAction SilentlyContinue

        Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
        if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) {
            Start-Process explorer.exe
        }

        $detail = $names -join ', '
        Write-Status "[+] [Taskbar] pinned $detail" 'Green'
        Add-Result -Name 'Taskbar' -Status Installed -Detail $detail
        return $true
    } catch {
        Write-Status "[!] [Taskbar] failed: $($_.Exception.Message)" 'Yellow'
        Add-Result -Name 'Taskbar' -Status Skipped -Detail $_.Exception.Message
        return $false
    }
}

function Remove-LocalSupportUser {
    # Remove vuln-config support user; only needed between Stage 3 and 4.
    Write-Status "[-] [LocalSupport user] removing (created by vuln-config.ps1)" 'Cyan'
    try {
        $existingUser = Get-LocalUser -Name 'LocalSupport' -ErrorAction SilentlyContinue
        if (-not $existingUser) {
            Write-Status "[+] [LocalSupport user] not present - skipping" 'DarkGray'
            Add-Result -Name 'LocalSupport user' -Status Skipped -Detail 'not present'
            return
        }

        if (Get-LocalGroupMember -Group 'Administrators' -Member 'LocalSupport' -ErrorAction SilentlyContinue) {
            Remove-LocalGroupMember -Group 'Administrators' -Member 'LocalSupport'
        }
        Remove-LocalUser -Name 'LocalSupport'

        Write-Status "[+] [LocalSupport user] removed from Administrators and deleted" 'Green'
        Add-Result -Name 'LocalSupport user' -Status Installed -Detail 'removed from Administrators + deleted'
    } catch {
        Write-Status "[!] [LocalSupport user] removal failed: $($_.Exception.Message)" 'Yellow'
        Add-Result -Name 'LocalSupport user' -Status Skipped -Detail $_.Exception.Message
    }
}

function Show-Summary {
    Write-Status "`n=== Summary (all stages) ===" 'Magenta'

    # Full run results live in ResultsCsv across stage reboots.
    $allResults = if (Test-Path $script:ResultsCsv) { Import-Csv -Path $script:ResultsCsv } else { $script:Results }
    $allResults | Sort-Object Stage, Status, Name | Format-Table -Property Stage, Name, Status, Detail -AutoSize

    $installed = ($allResults | Where-Object { $_.Status -eq 'Installed' }).Count
    $skipped   = ($allResults | Where-Object { $_.Status -eq 'Skipped' }).Count
    Write-Status "`n$installed installed, $skipped skipped (see above for reasons)." 'White'
    Write-Status "Full transcript: $script:TranscriptFile" 'White'
    Write-Status "Full results log: $script:ResultsCsv" 'White'
}

function Install-AllPackages {
    $packages = Get-PackageTable

    Write-Status "`n=== RedWindows: installing $($packages.Count) packages ===" 'Magenta'

    foreach ($pkg in $packages) {
        $name = $pkg.Name
        $done = $false

        for ($attempt = 1; $attempt -le 3 -and -not $done; $attempt++) {
            foreach ($tier in $pkg.Tiers) {
                try {
                    if (& $tier) { $done = $true; break }
                } catch {}
            }

            if (-not $done -and $attempt -lt 3) {
                Write-Status "[!] [$name] attempt $attempt/3 failed - retrying" 'Yellow'
                Start-Sleep -Seconds 10
            }
        }

        if (-not $done) {
            Write-Status "[x] [$name] all install tiers failed after 3 attempts - skipping" 'Red'
            Add-Result -Name $name -Status Skipped -Detail 'Failed'
        } else {
            Start-Sleep -Seconds 3
        }
    }
}
