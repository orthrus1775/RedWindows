function Install-WingetPackage {
    param(
        [string]$Name,
        [string]$Id,
        [ValidateSet('', 'user', 'machine')]
        [string]$Scope = 'machine'
    )

    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Write-Status "[!] [$Name] winget is not on PATH - skipping" 'Yellow'
        Add-Result -Name $Name -Status Failed -Detail 'winget not on PATH'
        return $false
    }

    Write-Status "[-] [$Name] winget install $Id" 'Cyan'

    $existing = winget list --id $Id --source winget --accept-source-agreements 2>$null
    if ($LASTEXITCODE -eq 0 -and $existing -match [regex]::Escape($Id)) {
        Write-Status "[+] [$Name] already installed" 'DarkGray'
        Add-Result -Name $Name -Status Installed -Detail 'already present'
        return $true
    }

    # Pipe through a filter that strips the -\|/ spinner lines winget emits during
    # download. The progress bar block characters are kept (they show download size).
    # --source winget prevents the "multiple sources" ambiguity error when a package
    # is listed in both the winget source and the Microsoft Store.
    $scopeArg = if ($Scope) { @('--scope', $Scope) } else { @() }
    winget install --id $Id -e --source winget --accept-source-agreements --accept-package-agreements @scopeArg |
        Where-Object { $_ -notmatch '^\s*[-\\|/]\s*$' } |
        Out-Host
    if ($LASTEXITCODE -eq 0) {
        Write-Status "[+] [$Name] installed via winget" 'Green'
        Add-Result -Name $Name -Status Installed -Detail "winget:$Id"
        return $true
    }

    Write-Status "[!] [$Name] winget install failed (exit $LASTEXITCODE)" 'Yellow'
    Add-Result -Name $Name -Status Failed -Detail "winget:$Id (exit $LASTEXITCODE)"
    return $false
}
