# 2Pint community tools

Small vibe-coded tools for 2Pint products, built to make my own work easier.

> [!IMPORTANT]
> Community tools. Not official 2Pint Software products and not supported by 2Pint. Use at your own risk, and test in a lab or on a non-production server first.

[![License: GPL-3.0](https://img.shields.io/github/license/d11n/2Pint)](LICENSE)
![PowerShell 7+](https://img.shields.io/badge/PowerShell-7%2B-3D7EBF)

## Tools

<table>
<tr>
<td width="50%" valign="top">

### [AppFetchR](AppFetchR/)
<a href="AppFetchR/"><img src="AppFetchR/images/appfetchr-v2.0.0-import.png" alt="DeployR AppFetchR"></a>

Gets applications into **DeployR** and keeps its content library tidy.

- **Import** WinGet apps as ready-to-deploy Application content items
- **Clean up** unused, old and duplicate content, with a backup first
- **Restore** deleted content with its original IDs

[README](AppFetchR/README.md) · [Changelog](AppFetchR/CHANGELOG.md) · [Releases](https://github.com/d11n/2Pint/releases)

</td>
<td width="50%" valign="top">

### [UpdateR](UpdateR/)
<a href="UpdateR/"><img src="UpdateR/images/updater-servers.png" alt="2Pint UpdateR"></a>

Keeps 2Pint servers and StifleR clients up to date from one window.

- **Servers:** StifleR, 2PXE, iPXE WS and DeployR, locally or over WinRM, with DeployR boot image regeneration
- **StifleR clients:** from the StifleR API, installed silently, 10 at a time
- Installed channel only, SHA256 and MSI checks before anything is installed

[README](UpdateR/README.md) · [Changelog](UpdateR/CHANGELOG.md) · [Releases](https://github.com/d11n/2Pint/releases)

<sub>Built on [Update-2PintStifleRFromZip.ps1](https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1) by [Gary Blok](https://github.com/gwblok).</sub>

</td>
</tr>
</table>

## Get started

Download the `.ps1` from the tool's folder or its release, then in PowerShell 7:

```powershell
Unblock-File .\<script>.ps1
pwsh -NoProfile -ExecutionPolicy Bypass -File .\<script>.ps1
```

Requirements and setup are in each tool's README.

## Feedback

Found a bug or have an idea? Open an [issue](https://github.com/d11n/2Pint/issues). Please include the tool and its version, your Windows and product versions, and the relevant lines from the activity log.

## Credits

- **UpdateR** is based on [Update-2PintStifleRFromZip.ps1](https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1) by [Gary Blok](https://github.com/gwblok) ([gwblok/2PintLabs](https://github.com/gwblok/2PintLabs)). See the [UpdateR README](UpdateR/README.md#credits) for what comes from his script.
- Written with [Claude](https://claude.ai) (Anthropic) as an AI pair-programming assistant.

## License

[GPL-3.0](LICENSE)
