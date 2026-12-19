# 2Pint UpdateR

A PowerShell 7 GUI that checks, downloads and installs updates for **StifleR**, **2PXE**, **iPXE Anywhere Web Service** and **DeployR** servers, on this computer or on remote servers, and for **StifleR clients**, from one window.

> [!IMPORTANT]
> Community tool, not an official 2Pint Software product and not supported by 2Pint. Use at your own risk and test in a lab first.

> [!NOTE]
> **UpdateR is built on [Update-2PintStifleRFromZip.ps1](https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1) by [Gary Blok](https://github.com/gwblok)** ([2PintLabs](https://github.com/gwblok/2PintLabs)). The update logic comes from his script: which StifleR, 2PXE and DeployR components are installed and in what order, how msiexec and the services are handled, and the DeployR boot image regeneration. UpdateR adds the GUI and everything around it. Thanks, Gary!

![2Pint UpdateR - servers after Check for updates](images/updater-servers.png)
<sub>Illustration with example data.</sub>

## How it works

![How UpdateR works](images/updater-workflow.png)

1. **Check for updates** reads the installed versions and compares them with [releases.2pintsoftware.com](https://releases.2pintsoftware.com/). Only the installed channel is used: a newer channel (e.g. 1.3 → 1.4) is shown but never installed, because it can bring new prerequisites. If a setting is missing, Settings opens first.
2. **Update** downloads the new packages (SHA256 checked), prepares them and checks the MSI inside (ProductVersion, UpgradeCode) against what is installed right now.
3. The **Install dialog** lists the updates. With a DeployR update it also asks whether to regenerate the boot image, for the DeployR passcode (checked before anything is installed, never saved), the boot image ID and the delay.

<img src="images/updater-install.png" alt="Install dialog" width="420">

After a successful install the used zips and extracted files are removed. Cancel in the Install dialog keeps the prepared packages; the button then installs directly.

## Targets

![What UpdateR talks to](images/updater-architecture.png)

- **This computer**: run UpdateR as administrator on the server itself.
- **Remote servers**: PowerShell Remoting (WinRM 5985). The server list comes from the **StifleR URL** (registered infrastructure services + the StifleR host) or is typed in. Access is tested automatically before the first remote step. Installs are silent (`msiexec /qn /norestart`).

Running from a domain-joined machine is the simplest. Outside a domain you need credentials (Settings → Account…) and the servers in TrustedHosts; UpdateR shows the command but does not change that setting itself.

## StifleR clients

![StifleR clients view](images/updater-clients.png)
<sub>Illustration with example data.</sub>

Switch the header to **StifleR clients**:

1. **Check for updates** reads the clients from the StifleR API: version, connected or not, last connection, and the newest release in the client's channel. Outdated clients that are connected are ticked.
2. **Update** first checks WinRM on the ticked clients, so nothing is downloaded for clients that can't be reached. It then takes the client MSI out of the same StifleR zip as the servers, checks its UpgradeCode, copies it to each client and installs it silently. The client keeps its settings.
3. Up to 10 clients are updated at the same time (configurable in Settings).

The clients need WinRM, for example by GPO (WinRM service, the "Allow remote server management through WinRM" policy and a firewall rule limited to the machine running UpdateR), and the account running UpdateR needs admin rights on them.

## Settings

<img src="images/updater-settings.png" alt="Settings" width="520">

Target (this computer or remote servers, server list from StifleR or typed in, account), download folder, DeployR boot image and delay, client DNS suffix and how many clients are updated at the same time.

## Requirements

- Windows, PowerShell 7.0 or later
- Administrator rights on this computer (local) or on the servers (remote)
- DeployR.Utility (DeployR client) and Generate.ps1 on the DeployR server for boot image regeneration
- Internet access to releases.2pintsoftware.com from the machine running UpdateR

## Start

```powershell
Unblock-File .\2Pint-UpdateR.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\2Pint-UpdateR.ps1
```

Start it in its own process (`-File`), not with `.\2Pint-UpdateR.ps1` in a console that has DeployR.Utility loaded: the DeployR installer would want to close that console.

## What is stored

| What | Where |
|---|---|
| Settings (target, server list, StifleR URL, download folder, boot image ID, delay) | `2Pint-UpdateR.json` next to the script; `%APPDATA%\2Pint-UpdateR\settings.json` if that folder is not writable |
| Credentials (only with "Remember") | `%APPDATA%\2Pint-UpdateR\credentials.json`, DPAPI-encrypted for this Windows user on this computer |
| DeployR passcode | never stored; in memory for one install run only |

`2Pint-UpdateR.json` contains your server names; it is in `.gitignore`.

## Changes

See [CHANGELOG.md](CHANGELOG.md).

## Credits

- **2Pint UpdateR** is based on [Update-2PintStifleRFromZip.ps1](https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1) by [Gary Blok](https://github.com/gwblok), part of [gwblok/2PintLabs](https://github.com/gwblok/2PintLabs). The original update logic (component order, msiexec and service handling, boot image regeneration with `Generate.ps1`, passcode fallback) comes from that script; the GUI, release download and SHA256 check, channel handling, remote servers, StifleR clients and the safety checks were added on top.
- Written with [Claude](https://claude.ai) (Anthropic) as an AI pair-programming assistant.

