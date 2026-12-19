# 2Pint community tools

Small vibe-coded tools for 2Pint products, built to make my own work easier: getting applications into **[DeployR](https://documentation.2pintsoftware.com/deployr)**, keeping its content library tidy, and keeping **StifleR**, **2PXE**, **iPXE Anywhere Web Service**, **DeployR** and the **StifleR clients** up to date.

> [!IMPORTANT]
> Community tools. Not official 2Pint Software products and not supported by 2Pint. Use at your own risk, and test in a lab or on a non-production server first.

[![License: GPL-3.0](https://img.shields.io/github/license/d11n/2Pint)](LICENSE)
![PowerShell 7+](https://img.shields.io/badge/PowerShell-7%2B-3D7EBF)

## Tools

| Tool | What it does | Docs |
|---|---|---|
| **[AppFetchR](AppFetchR/)** | Import WinGet apps into DeployR, find content that's unused, old or duplicated, delete it safely with a backup, and restore it later. One GUI, three tabs. | [README](AppFetchR/README.md) · [Changelog](AppFetchR/CHANGELOG.md) |
| **[UpdateR](UpdateR/)** | Check, download and install updates for StifleR, 2PXE, iPXE WS and DeployR servers (locally or over WinRM, with DeployR boot image regeneration) and for StifleR clients. | [README](UpdateR/README.md) · [Changelog](UpdateR/CHANGELOG.md) |

---

## AppFetchR

<a href="AppFetchR/"><img src="AppFetchR/images/appfetchr-v2.0.0-cleanup.png" alt="DeployR AppFetchR - Clean up tab" width="760"></a>

A PowerShell 7 GUI that runs on the DeployR server (or an admin machine with the DeployR client) and talks to DeployR through the **DeployR.Utility** module.

### Import
<img src="AppFetchR/images/appfetchr-v2.0.0-import.png" alt="Import tab" width="420" align="right">

- Search the **WinGet** catalog and tick the apps you want, for **x64**, **x86** or **arm64**.
- AppFetchR downloads the installer, **checks its SHA256**, builds the **silent install command** (msi, wix, inno, nullsoft, burn, exe with a silent switch) and creates a ready-to-deploy **Application** content item.
- Shows which apps are already in DeployR, and keeps a tidy source folder per app and version.

<br clear="right">

### Clean up
<img src="AppFetchR/images/appfetchr-v2.0.0-delete.png" alt="Delete confirmation" width="420" align="right">

- Disk usage per content item version, and **where each version is used**: task sequences (any status), boot images and step definitions.
- Findings: **Unused**, **Old version** (keep newest 1/2/3) and **Duplicate**. DeployR's own content is **protected** and can't be ticked.
- **Safe delete**: you tick rows one by one, AppFetchR re-checks them against DeployR, asks for confirmation and **exports each item to a backup folder first**. Optionally removes the matching source folder, but only on an exact file match.

<br clear="right">

### Restore
<img src="AppFetchR/images/appfetchr-v2.0.0-restore.png" alt="Restore tab" width="420" align="right">

- Lists every backed-up version that's no longer in DeployR.
- A deleted item comes back with its **original ID and version numbers**, so task sequence references work again. A version of an item that still exists is added as a new version.
- Nothing in DeployR is overwritten. Moved source folders are put back automatically.
- Every export, delete and restore is written to **`AppFetchR-DeleteLog.csv`**.

<br clear="right">

### Get started

1. Download `DeployR-AppFetchR.ps1` from [AppFetchR/](AppFetchR/) or from its release on the [Releases](https://github.com/d11n/2Pint/releases) page.
2. Run it on the DeployR server in PowerShell 7:
   ```powershell
   Unblock-File .\DeployR-AppFetchR.ps1
   pwsh -ExecutionPolicy Bypass -File .\DeployR-AppFetchR.ps1
   ```
3. Confirm the DeployR.Utility module and the application source root, enter the DeployR passcode and click **Connect**.

**Requirements:** PowerShell 7+, the DeployR.Utility module (installed with DeployR), winget 1.8+ for importing. AppFetchR offers to install the missing PowerShell modules and winget itself. Export and restore of folder items need administrator rights. Tested on **Windows Server 2025**; see the [compatibility notes](AppFetchR/README.md#compatibility) for other versions.

> [!CAUTION]
> **"Unused" means not referenced in DeployR's configuration, not "safe to delete".** Content picked at runtime (for example apps a script adds to a list variable, or content a PowerShell step requests by ID) can't be seen. Keep the backup on unless you're sure.

---

## UpdateR

A PowerShell 7 GUI that keeps 2Pint servers and StifleR clients up to date, built on the update logic of [Update-2PintStifleRFromZip.ps1](https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1) by Gary Blok.

- **Servers:** compares the installed StifleR, 2PXE, iPXE WS and DeployR versions with [releases.2pintsoftware.com](https://releases.2pintsoftware.com/), installed channel only. **Update** downloads (SHA256 checked), checks the MSI (version, UpgradeCode) and installs, on this computer or on remote servers over WinRM. With a DeployR update the boot image is regenerated; the passcode is asked at install time and never saved.
- **StifleR clients:** reads the clients from the StifleR API, ticks the outdated ones that are connected, checks WinRM first, then installs the client MSI from the same release silently, up to 10 at a time.
- Server list from the StifleR API or typed in; credentials for machines outside the domain (DPAPI-encrypted when remembered).

```powershell
Unblock-File .\2Pint-UpdateR.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\2Pint-UpdateR.ps1
```

See the [UpdateR README](UpdateR/README.md) for requirements, WinRM setup and what is stored where.

---

## Feedback

Found a bug or have an idea? Open an [issue](https://github.com/d11n/2Pint/issues). Please include the tool and its version, your Windows and product versions, and the relevant lines from the activity log.

## License
[GPL-3.0](LICENSE)
