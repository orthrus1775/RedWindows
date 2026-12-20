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

#### WSL2 and nested virtualization

The built VM runs WSL2 (`RedWindows.ps1` installs it in Stage 2). WSL2 requires
VMware to expose VT-x/AMD-V to the guest (`vhv.enable = TRUE` in the VMX).
Two host-side conditions block this:

**1. Hyper-V launch type** — confirm it is off:
```powershell
bcdedit /enum | findstr -i hypervisor
# should show: hypervisorlaunchtype    Off
```
If it shows `Auto`, disable it and reboot:
```powershell
bcdedit /set hypervisorlaunchtype off
Restart-Computer
```

**2. Memory Integrity (HVCI / Core Isolation)** — this runs a hypervisor even
when Hyper-V is off and blocks `vhv.enable`:
```powershell
(Get-CimInstance -ClassName Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard).SecurityServicesRunning
# 2 = Memory Integrity is active (must be disabled)
```
Disable via **Windows Security → Device Security → Core Isolation → Memory
Integrity → Off → Reboot**, or:
```powershell
Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -Name 'Enabled' -Value 0
Restart-Computer
```

Once both checks pass, `vhv.enable` will allow the VM to start and WSL2 will
work inside the guest. If you cannot or do not want to disable Memory Integrity,
set `$script:SkipWsl = $true` in `RedWindows.ps1` before running to bypass the
WSL install entirely.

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
