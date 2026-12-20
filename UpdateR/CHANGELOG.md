# Changelog

## 2.5.1
- StifleR clients: fixed the update after the WinRM check. The list of reachable clients came back nested in an extra array, so with several clients the package URL was built from all of them (false HTTP 404) and with one client the update stopped with "The property 'State' cannot be found".
- Clear message when a release zip listed in release.json is not available on the releases site (HTTP 404), with the URL to check.
- Stops right away when the client package can't be prepared; the summary now counts every selected client (updated / restart needed / failed or not reachable).
- The extracted client MSI of a version is reused instead of downloading the StifleR zip again.

## 2.5.0 - StifleR clients
- New **Servers | StifleR clients** switch in the header.
- **Check for updates** in the clients view reads the clients from the StifleR API (`POST /api/search/client-extended`): version, connected or not, last connection; compared with the newest StifleR release in the client's own channel.
- Outdated clients that are connected are ticked; "Select outdated + online", "Clear selection" and a select-all box in the header.
- **Update** checks WinRM on the selected clients first (nothing is downloaded for unreachable clients), then takes `StifleR-ClientApp-x64.msi` out of the StifleR zip (SHA256 + UpgradeCode checked), copies it to each client over WinRM and installs it silently (`msiexec /i /qn /norestart`, log in `C:\Windows\Temp` on the client). The client keeps its settings.
- Up to N clients at the same time (Settings → STIFLER CLIENTS, default 10), 20 minutes per client at most. Same or newer version is skipped unless Force is on.
- Client names come from StifleR as short names; the DNS suffix is taken from the StifleR URL or set in Settings.

## 2.4.0
- The three bars show the facts that matter: **TARGET** (server names + access OK / problem), **STATUS** (time of the last check and what it found, ready to install, installed / failed), **DEPLOYR** (boot image, delay, which server regenerates it). Full details are in the tooltips.
- SOURCE bar removed: the download folder is in the STATUS tooltip, and STATUS turns red when it is missing.
- The bars share the full width when the window is resized.
- "StifleR API URL" is now "StifleR URL" in the UI.

## 2.3.0
- One **Update** button instead of Download / Analyze / Install: it downloads what Check found (SHA256), prepares the packages (extract or copy to the servers + MSI check of version, UpgradeCode and what is installed now) and opens the Install dialog.
- Cancel in the Install dialog keeps the prepared packages; the button then reads "Install N updates" and installs directly.
- Without a check, "Install from folder" uses the zips already in the download folder (offline).
- When the releases site shows an update but the MSI check does not agree, the product is not installed and the log says why.

## 2.2.0
- Check for updates opens Settings with a hint when something it needs is missing (first run: target; remote: StifleR URL or server list; download folder). Settings no longer opens by itself at start.

## 2.1.0
- DeployR passcode field and Connect removed from the main window.
- New Install dialog: list of updates; with a DeployR update also regeneration on/off, passcode (empty = ClientPasscode from the DeployR server registry), boot image ID and delay.
- The passcode is checked before the install starts and kept in memory for that run only.

## 2.0.0
- All setup in a separate **Settings** window: TARGET (this computer / remote servers, server list from StifleR or typed in, account), PACKAGES (download folder), DEPLOYR (boot image, delay; Generate.ps1 and DeployR.Utility only for this computer).
- Remote access is tested automatically before the first remote step ("Test now" stays in Settings).
- Optional: refresh the server list from StifleR at every Check for updates.

## 1.4.0
- Discover: reads the registered infrastructure services from the StifleR API (`GET /api/infrastructureService`) and adds their hosts plus the StifleR host to the server list.
- Check for updates first lists the versions the registered services report.
- After Install: waits up to 3 minutes for the updated services to report the new version, online, in the StifleR API.
- Service types: 1 Beacon, 2 ActionHub, 8 iPXE WS, 9 2PXE, 11 DeployR (StifleR Server and Dashboards are not registered services).

## 1.3.1
- WinRM test, session opening and zip copying run in a thread job with a timeout; the window no longer freezes when a server does not answer.
- Activity log wraps long lines.

## 1.3.0
- Credentials for running outside the domain or with another account: one for all servers plus per-server overrides (Negotiate). Optionally remembered DPAPI-encrypted in `%APPDATA%\2Pint-UpdateR\credentials.json` (this Windows user on this computer only).
- UpdateR does not change TrustedHosts; the access test shows the exact command.

## 1.2.1
- Remote mode uses DeployR.Utility, PowerShell 7 and Generate.ps1 on the DeployR server.

## 1.2.0
- Settings saved next to the script (`2Pint-UpdateR.json`, shared by everyone who starts that copy); `%APPDATA%\2Pint-UpdateR\settings.json` only when the folder is not writable. The passcode is never saved.
- Products that are not installed are hidden.

## 1.1.0
- Built-in access test: DNS, TCP 5985, WinRM, session, admin rights, PowerShell 7, DeployR.Utility, free space, internet. Read-only.

## 1.0.0 - Remote mode
- Check / Analyze / Install on remote servers over PowerShell Remoting (WinRM 5985).
- Zips are downloaded and verified here, then copied to `C:\ProgramData\2Pint-UpdateR\Staging` on the server.
- Remote installs are silent (`msiexec /qn /norestart`, 3010 = "Restart needed"). Open Event Viewer / Config Editor / Log Viewer on a server are reported, not closed.
- Boot image regeneration runs on the DeployR server; the passcode travels inside the encrypted WinRM session.
- Staged and local zips are removed when every product that used them is Done.

## 0.6.0 - Clean-up
- Before the package check the Extracted folders are emptied (fixes the original's leftover-MSI problem).
- After a successful install the extracted files and the zip are deleted; "Restart needed" / "Failed" keep them for a retry. msiexec logs in `C:\Windows\Temp` stay.

## 0.5.5
- 2PXE 4.0.2650 ("2PXE Server") detected; the 2PXE / iPXE WS service start type is restored after the update.
- DeployR is not installed while a PowerShell process has DeployR files loaded.

## 0.5.0
- Setup scheme like AppFetchR, validated values only; DeployR.Utility path discovered automatically.
- DeployR.Utility is never loaded into the UpdateR process (connect and regeneration run in a separate pwsh process).

## 0.4.0
- StifleR is optional: 2PXE / iPXE WS / DeployR are updated without it.
- iPXE Anywhere Web Service added.
- The MSI UpgradeCode must match the installed product ("Wrong package" otherwise, also with Force).

## 0.3.0 - Check for updates / Download
- Reads `releases.2pintsoftware.com/<product>/release.json` and compares with the installed versions.
- Installed channel only: a newer channel (e.g. 1.3 → 1.4) is shown as "New channel" and never downloaded, because it can bring new prerequisites.
- Downloads are verified against the release's SHA256SUMS.

## 0.2.0
- DeployR passcode in the UI (like AppFetchR), with the original fallback: registry ClientPasscode, then `D:\DeployRPasscode.txt`.

## 0.1.0 - Initial version
- GUI around the logic of Update-2PintStifleRFromZip.ps1 by Gary Blok.
