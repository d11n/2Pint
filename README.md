# 2Pint UpdateR

A PowerShell 7 GUI that checks, downloads and installs updates for **StifleR**, **2PXE**, **iPXE Anywhere Web Service** and **DeployR**, on this computer or on remote servers, from one window.

> Internal tool, not an official 2Pint Software product. Based on the update logic of [Update-2PintStifleRFromZip.ps1](https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1) by Gary Blok.

## How it works

1. **Check for updates** reads the installed versions and compares them with [releases.2pintsoftware.com](https://releases.2pintsoftware.com/). Only the installed channel is used: a newer channel (e.g. 1.3 → 1.4) is shown but never installed, because it can bring new prerequisites. If a setting is missing, Settings opens first.
2. **Update** downloads the new packages (SHA256 checked), prepares them and checks the MSI inside (ProductVersion, UpgradeCode) against what is installed right now.
3. The **Install dialog** lists the updates. With a DeployR update it also asks whether to regenerate the boot image, for the DeployR passcode (checked before anything is installed, never saved), the boot image ID and the delay.

After a successful install the used zips and extracted files are removed. Cancel in the Install dialog keeps the prepared packages; the button then installs directly.

## Targets

- **This computer**: run UpdateR as administrator on the server itself.
- **Remote servers**: PowerShell Remoting (WinRM 5985). The server list comes from the **StifleR URL** (registered infrastructure services + the StifleR host) or is typed in. Access is tested automatically before the first remote step. Installs are silent (`msiexec /qn /norestart`).

Running from a domain-joined machine is the simplest. Outside a domain you need credentials (Settings → Account…) and the servers in TrustedHosts; UpdateR shows the command but does not change that setting itself.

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
