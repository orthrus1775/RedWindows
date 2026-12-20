packer {
  required_plugins {
    vmware = {
      version = "1.1.0"
      source  = "github.com/hashicorp/vmware"
    }
  }
}

# iso_url can be a downloadable URL or a local path (e.g. "file:///C:/isos/win11pro.iso"
# or just "C:/isos/win11pro.iso"). autounattend.xml is set up for a Windows 11 Pro
# image - see http/win11/autounattend.xml for the image-name / product-key selection if
# your ISO is a different edition.
variable "iso_url" {
  type        = string
  description = "URL or local path to the Windows 11 Pro ISO."
}

variable "iso_checksum" {
  type        = string
  description = "Checksum for iso_url, e.g. \"sha256:AAAA...\". For a local ISO: Get-FileHash <path> -Algorithm SHA256."
}

variable "vm_name" {
  type    = string
  default = "CL26WIN11"
}

# Must match the account created in http/win11/autounattend.xml - that file isn't
# templated by Packer, so if you change the password there, update it here too.
variable "winrm_username" {
  type    = string
  default = "attacker"
}

variable "winrm_password" {
  type      = string
  default   = "GoCyber2026!!"
  sensitive = true
}

variable "cpus" {
  type    = number
  default = 2
}

variable "memory" {
  type    = number
  default = 16384
}

variable "disk_size" {
  type    = number
  default = 153600 # MB, 150GB
}

variable "headless" {
  type    = bool
  default = false
}

source "vmware-iso" "windows11" {
  vm_name       = var.vm_name
  guest_os_type = "windows11-64"

  # Hardware 20 = Workstation 17.x. Firmware stays BIOS so the floppy exists
  # and Setup picks up autounattend.xml the same way as the Win10 build.
  # Win11's TPM 2.0 and Secure Boot requirements are bypassed via LabConfig
  # registry keys in the windowsPE pass of autounattend.xml.
  version           = "20"
  disk_adapter_type = "lsisas1068"

  iso_url      = var.iso_url
  iso_checksum = var.iso_checksum

  cpus      = var.cpus
  memory    = var.memory
  disk_size = var.disk_size
  disk_type_id = "0" # growable, single file

  floppy_files = [
    "${path.root}/http/win11/autounattend.xml",
    "${path.root}/http/enable-winrm.ps1",
  ]

  communicator   = "winrm"
  winrm_username = var.winrm_username
  winrm_password = var.winrm_password
  winrm_timeout  = "6h" # unattended install + first boot can take a while on slower hosts

  headless = var.headless

  # Uploads the host's bundled VMware Tools windows.iso into the guest via the
  # communicator once WinRM is up; a provisioner below mounts it and runs the
  # silent installer. Requires VMware Workstation/Player to be installed on
  # the build host (that's where the plugin sources the ISO from).
  tools_upload_flavor = "windows"
  tools_upload_path   = "C:/Windows/Temp/vmware-tools.iso"

  shutdown_command = "shutdown /s /t 10 /f /d p:4:1"
  shutdown_timeout = "15m"

  output_directory = "output-${var.vm_name}"

  vmx_data = {
    "firmware"                                  = "bios"
    "vhv.enable"                                = "TRUE"  # expose VT-x/AMD-V to guest (required for WSL2)
    "gui.fitguestusingnativedisplayresolution" = "TRUE"
  }
}

build {
  sources = ["source.vmware-iso.windows11"]

  # Sanity check that WinRM actually came up cleanly and the box is what we expect
  # before Packer calls the build "done".
  provisioner "windows-shell" {
    inline = [
      "whoami",
      "systeminfo | findstr /B /C:\"OS Name\" /C:\"OS Version\""
    ]
  }

  provisioner "file" {
    source      = "${path.root}/scripts/install-vmware-tools.ps1"
    destination = "C:/Windows/Temp/install-vmware-tools.ps1"
  }

  provisioner "windows-shell" {
    inline = [
      "powershell -ExecutionPolicy Bypass -File C:\\Windows\\Temp\\install-vmware-tools.ps1"
    ]
  }

  provisioner "windows-restart" {
    restart_timeout = "15m"
  }
}
