# RedWindows
Customized Windows 10/11 for Red Teams — a winget-first Commando VM-style setup.

`RedWindows.ps1` is a thin staged orchestrator; install logic lives under `lib/`.
The package list is declarative in `packages.json` at the repo root (loaded by `lib/Packages.ps1`).

## To run

Run elevated. Fresh Windows boxes usually don't have Git yet — that's fine; the script installs winget → Git later. Bootstrap by downloading the **full repo ZIP** (needs `RedWindows.ps1`, `lib/`, and `packages.json`), not a single-file `iwr` of the `.ps1` alone:

```powershell
Set-ExecutionPolicy Bypass 
$zip = "$env:TEMP\RedWindows.zip"; $dest = "$env:USERPROFILE\Desktop\RedWindows"
iwr "https://github.com/orthrus1775/RedWindows/archive/refs/heads/main.zip" -OutFile $zip
Expand-Archive $zip $env:TEMP -Force
if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
Move-Item "$env:TEMP\RedWindows-main" $dest
& "$dest\RedWindows.ps1"
```

If Git is already available:

```powershell
git clone https://github.com/orthrus1775/RedWindows.git
cd RedWindows
.\RedWindows.ps1
```


## Building a base VM with Packer

`packer/windows10.pkr.hcl` and `packer/windows11.pkr.hcl` each build a clean,
unattended-installed Windows VM in VMware (`vmware-iso` builder). Neither runs
`RedWindows.ps1` — they produce the base OS image only; run `RedWindows.ps1`
yourself afterward to install the toolset.

### Prerequisites

- [Packer](https://www.packer.io/downloads) installed and on `PATH`.
- VMware Workstation 17+ installed on the build host (the plugin sources
  VMware Tools from the Workstation install directory).
- Packer VMware plugin `github.com/hashicorp/vmware` **1.1.0** — declared in
  the HCL files and installed automatically by `packer init`.
- Packer’s `Starting virtual machine...` line often does **not** update until
  it has guest IP + WinRM (can look hung). Set `PACKER_LOG=1` for verbose
  output if a build appears stalled.

### Windows 10

**Firmware**: BIOS | **Disk**: MBR | **autounattend delivery**: floppy (A:\\)

```
cd packer
packer init windows10.pkr.hcl
cp example.pkrvars.hcl local.pkrvars.hcl
```

Edit `local.pkrvars.hcl`:
```hcl
iso_url      = "C:/isos/win10pro.iso"
iso_checksum = "sha256:<hash>"   # Get-FileHash C:\isos\win10pro.iso -Algorithm SHA256
```

```
packer build -var-file='local.pkrvars.hcl' windows10.pkr.hcl
```

The unattended install creates a local `attacker` / `GoCyber2026!!` admin
account and enables WinRM. If your ISO is a different edition, check the
image name and product key in `packer/http/autounattend.xml`. The finished VM
lands in `packer/output-CL26WIN10/`.

### Windows 11

**Firmware**: BIOS | **Disk**: MBR | **autounattend delivery**: floppy (A:\\)

Windows 11's TPM 2.0 and Secure Boot requirements are bypassed via
`HKLM\SYSTEM\Setup\LabConfig` registry keys set during the `windowsPE` pass
in `autounattend.xml` — the same mechanism used by Stefan Scherer's reference
packer-windows templates. VMware Workstation's vTPM requires VM encryption that
Packer cannot automate, so BIOS + LabConfig bypass is the reliable path.
The answer file is delivered via floppy (the same as the Win10 build).

```
cd packer
packer init windows11.pkr.hcl
cp example.pkrvars.hcl local.pkrvars.hcl
```

Edit `local.pkrvars.hcl`:
```hcl
iso_url      = "C:/isos/win11pro.iso"
iso_checksum = "sha256:<hash>"   # Get-FileHash C:\isos\win11pro.iso -Algorithm SHA256
```

```
packer build -var-file='local.pkrvars.hcl' windows11.pkr.hcl
```

The answer file at `packer/http/win11/autounattend.xml` creates the same
`attacker` admin account, disables Tamper Protection early in FirstLogonCommands,
and inlines the full WinRM setup (no floppy script dependency). The finished VM
lands in `packer/output-CL26WIN11/`.

### Common options

Defaults: 2 CPUs, 16 GB RAM, 150 GB disk, VMware window visible
(`headless = false`). Override any of these with `-var` or in your var-file:

```
packer build -var-file=’local.pkrvars.hcl’ -var cpus=4 -var headless=true windows11.pkr.hcl
```

<!-- ### Next step

Boot the built VM and run `RedWindows.ps1` from an elevated PowerShell prompt
to install the red-team toolset. -->

<!-- ## Volume shadow copies

`vssadmin create shadow` and `diskshadow` are Server-only - client Windows
(10/11 desktop) doesn't support them, so use one of these instead (elevated
shell required either way):

WMI, from an elevated PowerShell prompt:
```powershell
(Get-WmiObject -List Win32_ShadowCopy).Create("C:\", "ClientAccessible")
```

`wmic` (deprecated, removed by default on newer Windows 11 builds unless the
"WMIC" optional feature is re-enabled - check with `where wmic` first), from
an elevated cmd or PowerShell prompt:
```
wmic shadowcopy call create Volume='C:\'
```

<!-- Either way, get the device path and pull files off it:
```powershell
Get-CimInstance Win32_ShadowCopy | Select-Object ID, DeviceObject
```
```
copy \\?\GLOBALROOT\Device\HarddiskVolumeShadowCopyN\Windows\System32\config\SAM C:\temp\SAM
copy \\?\GLOBALROOT\Device\HarddiskVolumeShadowCopyN\Windows\System32\config\SYSTEM C:\temp\SYSTEM
``` -->

Clean up when done:
```
vssadmin delete shadows /for=C: /all
``` -->
