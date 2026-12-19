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

<a href="UpdateR/"><img src="UpdateR/images/updater-servers.png" alt="2Pint UpdateR - servers after Check for updates" width="760"></a>

A PowerShell 7 GUI that keeps 2Pint servers and StifleR clients up to date from one window.

> [!NOTE]
> **UpdateR is built on [Update-2PintStifleRFromZip.ps1](https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1) by [Gary Blok](https://github.com/gwblok)** ([2PintLabs](https://github.com/gwblok/2PintLabs)). The update logic comes from his script: which StifleR, 2PXE and DeployR components are installed and in what order, how msiexec and the services are handled, and the DeployR boot image regeneration. UpdateR adds the GUI and everything around it. Thanks, Gary!

### Servers
<img src="UpdateR/images/updater-install.png" alt="Install dialog" width="380" align="right">

- **Check for updates** compares StifleR, 2PXE, iPXE WS and DeployR with [releases.2pintsoftware.com](https://releases.2pintsoftware.com/), on this computer or on remote servers over WinRM. Installed channel only.
- **Update** downloads (SHA256 checked), checks the MSI (version, UpgradeCode) and installs.
- With a DeployR update the **boot image is regenerated**; the passcode is checked before anything is installed and never saved.

<br clear="right">

### StifleR clients
<img src="UpdateR/images/updater-clients.png" alt="StifleR clients view" width="380" align="right">

- Switch the header to **StifleR clients**. **Check for updates** reads every client from the **StifleR API**: installed version, newest release in its channel, connected or not, last connection.
- Outdated clients that are connected are **ticked automatically**. Tick or untick any client, or use the header box, *Select outdated + online* and *Clear selection*.
- **Update** checks **WinRM** on the ticked clients first: unreachable clients are marked *WinRM not reachable* and skipped, nothing is downloaded for them.
- The client MSI comes from the **same StifleR release** as the servers (SHA256 and UpgradeCode checked). It is copied to each client and installed silently, **up to 10 clients at a time**; the client keeps its settings.
- Same or newer version on a client is skipped (unless Force is on). Every client gets its result in the Status column and the activity log.
- Needs WinRM on the clients (e.g. by GPO, firewall limited to the machine running UpdateR) and admin rights there.

<br clear="right">

### Settings
<img src="UpdateR/images/updater-settings.png" alt="Settings" width="380" align="right">

- This computer or remote servers; server list **from StifleR** or typed in.
- Download folder, DeployR boot image, client DNS suffix and parallel installs. Saved next to the script; the passcode never is.

<br clear="right">

### Get started

```powershell
Unblock-File .\2Pint-UpdateR.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\2Pint-UpdateR.ps1
```
Click **Check for updates**; it asks for anything it still needs. Details in the [UpdateR README](UpdateR/README.md).

<sub>Pictures are illustrations with example data.</sub>

---

## Feedback

Found a bug or have an idea? Open an [issue](https://github.com/d11n/2Pint/issues). Please include the tool and its version, your Windows and product versions, and the relevant lines from the activity log.

## Credits

- **2Pint UpdateR** is based on [Update-2PintStifleRFromZip.ps1](https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1) by [Gary Blok](https://github.com/gwblok), part of [gwblok/2PintLabs](https://github.com/gwblok/2PintLabs). The original update logic (component order, msiexec and service handling, boot image regeneration with `Generate.ps1`, passcode fallback) comes from that script; the GUI, release download and SHA256 check, channel handling, remote servers, StifleR clients and the safety checks were added on top.
- The tools were written with [Claude](https://claude.ai) (Anthropic) as an AI pair-programming assistant.

## License
[GPL-3.0](LICENSE)
