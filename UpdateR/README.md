# 2Pint UpdateR

A PowerShell 7 GUI that checks, downloads and installs updates for **StifleR**, **2PXE**, **iPXE Anywhere Web Service** and **DeployR** servers, on this computer or on remote servers, and for **StifleR clients**, from one window.

> [!IMPORTANT]
> Community tool, not an official 2Pint Software product and not supported by 2Pint. Use at your own risk and test in a lab first.

> [!NOTE]
> **UpdateR is built on [Update-2PintStifleRFromZip.ps1](https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1) by [Gary Blok](https://github.com/gwblok)** ([2PintLabs](https://github.com/gwblok/2PintLabs)). The update logic comes from his script: which StifleR, 2PXE and DeployR components are installed and in what order, how msiexec and the services are handled, and the DeployR boot image regeneration. UpdateR adds the GUI and everything around it. Thanks, Gary!

![2Pint UpdateR - servers after Check for updates](images/updater-servers.png)
<sub>Illustration with example data.</sub>

## What it updates

| Product | Package | Notes |
|---|---|---|
| StifleR Server, Dashboards, WMI Agent, ActionHub, Beacon | `StifleR-<version>.zip` | Installed in this order |
| 2PXE | `2PXE-<version>.zip` | 4.0 and later; older versions are shown as *Older than 4.0* |
| iPXE Anywhere Web Service | `iPXEAnywhereWS-<version>.zip` | |
| DeployR | `DeployR-<version>.zip` | Installed last; boot image regenerated afterwards |
| StifleR Client | `StifleR-ClientApp-x64.msi` from the StifleR zip | **StifleR clients** view |

Only products that are installed are shown and updated. Packages come from [releases.2pintsoftware.com](https://releases.2pintsoftware.com/), **in the installed channel only**: a newer channel (e.g. DeployR 1.3 → 1.4) is shown as *New channel* but never downloaded or installed, because it can bring new prerequisites. That upgrade stays manual.

## How it works

![How UpdateR works](images/updater-workflow.png)

1. **Check for updates** reads the installed versions and compares them with the releases site. Nothing is downloaded. On the first run, or when a setting is missing, Settings opens first.
2. **Update** downloads the new packages and verifies each against the release's `SHA256SUMS`. It then prepares them: extracts them here (or copies them to each server) and reads the MSI inside. The **ProductVersion** must be newer than what is installed right now, and the **UpgradeCode** must match the installed product. A package with the wrong UpgradeCode is never installed, not even with Force.
3. The **Install dialog** lists what will be installed and opens the install.

**Force** (main window) installs even when the MSI is not newer, for example to repair an installation.

**Without a check** (offline), the button reads *Install from folder* and uses the zips already in the download folder.

**Cancel** in the Install dialog keeps the downloaded and prepared packages; the button then reads *Install N updates* and installs directly. After a successful install the used zips and extracted files are removed; on failure or *Restart needed* they are kept for a retry.

### DeployR boot image

<img src="images/updater-install.png" alt="Install dialog" width="420" align="right">

The boot image is regenerated **only when DeployR is updated**, never after a StifleR-only update. In the Install dialog:

- **Regenerate the boot image** can be switched off for this run.
- **Passcode** is checked (Connect + read content items) **before anything is installed**, so a wrong passcode doesn't surface after the update. It is kept in memory for that run only and never saved. Left empty, the passcode comes from the DeployR server: registry `ClientPasscode`, then `D:\DeployRPasscode.txt`, as in the original script.
- **Boot image ID** (default `00000003-0000-0000-0000-000000000001`, Windows PE x64) and **delay** (default 180 s after the DeployR service starts) are prefilled from Settings.

Regeneration runs `Generate.ps1` with DeployR.Utility in a separate PowerShell 7 process. DeployR isn't installed while a PowerShell process has DeployR files loaded, because the installer would close it.

<br clear="right">

## This computer or remote servers

![What UpdateR talks to](images/updater-architecture.png)

| | This computer | Remote servers |
|---|---|---|
| Connection | – | PowerShell Remoting, WinRM 5985, Windows PowerShell 5.1 endpoint on the server |
| msiexec | `/qb!` (progress visible); 2PXE, iPXE WS, DeployR with `/norestart` | `/qn /norestart` for every product |
| Restart | StifleR MSIs run **without** `/norestart`: Windows Installer may restart the server if needed | never; exit code 3010 is shown as *Restart needed* |
| Open consoles | Event Viewer and 2Pint Config Editor are **closed** (unsaved work is lost) | Event Viewer, Config Editor and DeployR Log Viewer are only reported (they may belong to another user's session) |
| Packages | extracted in the download folder | copied to `C:\ProgramData\2Pint-UpdateR\Staging` on the server |
| Logs | `C:\Windows\Temp\*.log` | `C:\Windows\Temp\*.log` on the server, live lines in the activity log |

Services: the StifleR services and DeployR are set to *Automatic* and started after the update; the start type of 2PXE and iPXE WS is restored to what it was before.

**Server list:** from the **StifleR URL** (the registered infrastructure services plus the StifleR host, optionally refreshed at every Check), or typed in. Before the first remote step UpdateR tests each server: DNS, TCP 5985, WinRM, a session, admin rights, PowerShell 7, DeployR.Utility, free space and internet access (*Test now* in Settings shows the details). After an install it waits up to 3 minutes for the updated services to report the new version in the StifleR API.

**Run it from a domain-joined machine** (e.g. the DeployR server). Outside a domain it needs credentials (Settings → *Account…*) and the servers in TrustedHosts; UpdateR shows the exact command but never changes TrustedHosts itself.

## StifleR clients

![StifleR clients view](images/updater-clients.png)
<sub>Illustration with example data.</sub>

Switch the header to **StifleR clients**:

1. **Check for updates** reads the clients from the StifleR API (`POST /api/search/client-extended`): installed version, connected or not, last connection, and the newest release in the client's channel. Outdated clients that are connected are ticked; tick by hand, use the box in the header, *Select outdated + online* or *Clear selection*.
2. **Update** first checks **WinRM** on the ticked clients (30 s at most). Clients that don't answer are marked *WinRM not reachable* and skipped, and nothing is downloaded if none answers.
3. The client MSI is taken out of the **same StifleR release** as the servers (SHA256 and UpgradeCode checked), copied to each client and installed with `msiexec /i /qn /norestart`. The installed client is found by its UpgradeCode; the same or a newer version is skipped unless Force is on. The client keeps its settings, and the `StifleRClient` service is started again if needed.
4. **Up to 10 clients at the same time** (Settings), at most 20 minutes per client. Each client gets its result in the Status column (*Updated*, *Restart needed*, *WinRM not reachable*, *msiexec failed (code)*…); the msiexec log stays in `C:\Windows\Temp` on the client.

Client names come from StifleR as short names; the DNS suffix is taken from the StifleR URL or set in Settings. StifleR shows the new versions once the clients reconnect, so click Check for updates again a few minutes later.

### WinRM on the clients

Clients don't have WinRM by default. A GPO on the clients' OU, under *Computer Configuration → Policies*:

1. *Administrative Templates → Windows Components → Windows Remote Management (WinRM) → WinRM Service* → **Allow remote server management through WinRM**: Enabled, IPv4 filter `*`.
2. *Windows Settings → Security Settings → System Services* → **Windows Remote Management (WS-Management)**: Automatic.
3. *Windows Settings → Security Settings → Windows Defender Firewall with Advanced Security → Inbound Rules* → New Rule → Predefined **Windows Remote Management**, profile **Domain** only.

> [!WARNING]
> This opens remote administration on the clients. In the firewall rule, under **Scope → Remote IP address**, allow **only the machine that runs UpdateR**. The account running UpdateR needs local admin rights on the clients.

Check from the UpdateR machine: `Test-WSMan <client>.<domain>`.

## Settings

<img src="images/updater-settings.png" alt="Settings" width="520">

| Section | Settings |
|---|---|
| Target | This computer or remote servers; server list from StifleR (StifleR URL, refresh at every Check) or typed in; *Test now*; account |
| Packages | Download folder (default: Downloads) |
| DeployR | Boot image ID and delay; on this computer also `Generate.ps1` and the DeployR.Utility module path |
| StifleR clients | DNS suffix of the clients; how many clients are updated at the same time (1–50) |

Settings opens from the header, from a status bar, or by itself when Check for updates needs something.

## Requirements

| Where | What |
|---|---|
| Machine running UpdateR | Windows, **PowerShell 7+** (the ThreadJob module is installed for the current user if missing), internet access to releases.2pintsoftware.com, admin rights for installs on this computer, the StifleR certificate trusted when the StifleR URL is used |
| Servers (remote) | WinRM 5985, admin rights for the account; no internet access needed |
| DeployR server | DeployR.Utility, `Generate.ps1` and PowerShell 7 (MSI) for boot image regeneration |
| StifleR clients | WinRM (see above), admin rights for the account; PowerShell 7 not needed |

Without administrator rights UpdateR offers to restart elevated; otherwise it runs in *Check only* mode.

## Start

```powershell
Unblock-File .\2Pint-UpdateR.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\2Pint-UpdateR.ps1
```

Start it in its own process (`-File`), not with `.\2Pint-UpdateR.ps1` in a console that has DeployR.Utility loaded: the DeployR installer would want to close that console. Then click **Check for updates**.

## What is stored

| What | Where |
|---|---|
| Settings (target, server list, StifleR URL, download folder, boot image ID, delay, client options) | `2Pint-UpdateR.json` next to the script, shared by everyone who starts that copy; `%APPDATA%\2Pint-UpdateR\settings.json` if that folder is not writable |
| Credentials (only with *Remember on this computer*) | `%APPDATA%\2Pint-UpdateR\credentials.json`, DPAPI-encrypted for this Windows user on this computer |
| DeployR passcode | never stored; in memory for one install run only |
| Downloaded zips, extracted packages | download folder (`StifleR\Extracted`, `2PXE\Extracted`, `iPXEWS\Extracted`, `DeployR\Extracted`, `StifleRClient\<version>`); removed after a successful install |
| Packages on servers / clients | `C:\ProgramData\2Pint-UpdateR\Staging`; removed after the install |

`2Pint-UpdateR.json` contains your server names; it is in `.gitignore`.

## Tested with

- StifleR 3.1, 2PXE 4.0, iPXE Anywhere Web Service and DeployR 1.4, on separate StifleR and DeployR servers in a lab domain
- Updates on this computer (StifleR, 2PXE, DeployR with boot image regeneration), Check for updates on remote servers, server discovery from the StifleR API, StifleR client updates on Windows 11 clients (WinRM check, silent install)

Not verified yet: a remote server install with boot image regeneration, the post-install check in the StifleR API, and client installs at scale (many clients at once). Please report how it goes.

## Changes

See [CHANGELOG.md](CHANGELOG.md).

## Credits

- **2Pint UpdateR** is based on [Update-2PintStifleRFromZip.ps1](https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1) by [Gary Blok](https://github.com/gwblok), part of [gwblok/2PintLabs](https://github.com/gwblok/2PintLabs). The original update logic (component order, msiexec and service handling, boot image regeneration with `Generate.ps1`, passcode fallback) comes from that script; the GUI, release download and SHA256 check, channel handling, remote servers, StifleR clients and the safety checks were added on top.
- Written with [Claude](https://claude.ai) (Anthropic) as an AI pair-programming assistant.

## License

[GPL-3.0](../LICENSE)
