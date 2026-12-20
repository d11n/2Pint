<#
.SYNOPSIS
    2Pint UpdateR - check, download and install updates for StifleR, 2PXE, iPXE Anywhere Web Service and
    DeployR servers, on this computer or on remote servers, from one window.

.DESCRIPTION
    PowerShell 7 Windows Forms GUI (dark theme like DeployR AppFetchR), built on the update logic of
    Update-2PintStifleRFromZip.ps1 by Gary Blok.

    Workflow
      1. Check for updates - reads the installed versions (this computer, or the servers over PowerShell
         Remoting) and compares them with releases.2pintsoftware.com, installed channel only. Asks for missing
         settings first. With a StifleR URL the server list comes from the StifleR API.
      2. Update - downloads the new packages (SHA256 checked), prepares them (extract / copy to the servers,
         check MSI ProductVersion and UpgradeCode against what is installed now) and opens the Install dialog.
      3. Install dialog - list of updates; with a DeployR update also boot image regeneration on/off, DeployR
         passcode (checked before the install, never saved), boot image ID and delay.
      After a successful install the used zips and extracted files are removed.

      StifleR clients (view next to SERVERS): Check reads the clients from the StifleR API; Update installs the
      client MSI from the same StifleR zip on the selected clients over WinRM, N at a time.

.EXAMPLE
    PS> Unblock-File .\2Pint-UpdateR.ps1
    PS> pwsh -NoProfile -ExecutionPolicy Bypass -File .\2Pint-UpdateR.ps1

.NOTES
    Name        : 2Pint-UpdateR.ps1
    Version     : 2.5.1
    Author      : denissk
    Repository  : https://github.com/d11n/2Pint
    Co-author   : Claude (Anthropic) - AI pair programming assistant
    Based on    : Update-2PintStifleRFromZip.ps1 by Gary Blok
                  https://github.com/gwblok/2PintLabs/blob/main/StifleR/AutoUpdates/Update-2PintStifleRFromZip.ps1

    Requirements
      - Windows, PowerShell 7.0 or later (ThreadJob module is installed for the current user if missing)
      - Administrator rights to install on this computer; admin rights on the servers for remote mode
      - Remote mode: WinRM (5985) on the servers; outside a domain also credentials + TrustedHosts
      - DeployR.Utility (DeployR client) on the DeployR server for boot image regeneration
      - StifleR clients view: StifleR URL, WinRM on the clients (e.g. by GPO), admin rights on the clients

    Change history: CHANGELOG.md
#>

#Requires -Version 7.0

$AppVersion = '2.5.1'
$AppTitle = '2Pint UpdateR'
$AppSubtitle = "Update StifleR, 2PXE, iPXE WS and DeployR  -  v$AppVersion"

# Paths from the original script
$sourceFolder = "$env:USERPROFILE\Downloads\"
$targetFolder = "$env:USERPROFILE\Downloads\StifleR\Extracted"
$DefaultBootImageId = '00000003-0000-0000-0000-000000000001'   # Windows PE x64
$DefaultGenerateScriptPath = 'C:\Program Files\2Pint Software\DeployR\WebServer\Scripts\Generate.ps1'
$DefaultRegenerateDelaySeconds = 180
$DefaultModulePath = 'C:\Program Files\2Pint Software\DeployR\Client\PSModules\DeployR.Utility'
$DeployRModulePath = $DefaultModulePath      # replaced by the validated path from the setup

# Required module: ThreadJob (Start-ThreadJob) - part of PowerShell 7; installed for the current user if missing,
# otherwise UpdateR falls back to Start-Job (slower, separate process).
$script:HasThreadJob = [bool](Get-Command Start-ThreadJob -ErrorAction SilentlyContinue)
if (-not $script:HasThreadJob) {
    try {
        Install-Module -Name ThreadJob -Scope CurrentUser -Force -ErrorAction Stop
        Import-Module ThreadJob -ErrorAction Stop
        $script:HasThreadJob = $true
    }
    catch { Write-Host "ThreadJob module not available ($($_.Exception.Message)) - using Start-Job." -ForegroundColor Yellow }
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------------------------------------------------------------------------
# Theme - same as DeployR AppFetchR
# ---------------------------------------------------------------------------
function ConvertTo-Color { param([string]$Hex) [System.Drawing.ColorTranslator]::FromHtml($Hex) }
$Theme = @{
    Bg        = ConvertTo-Color '#16181D'
    Panel     = ConvertTo-Color '#1E2128'
    PanelAlt  = ConvertTo-Color '#22252D'
    Header    = ConvertTo-Color '#2A2E37'
    Border    = ConvertTo-Color '#363B45'
    Text      = ConvertTo-Color '#DADDE3'
    Muted     = ConvertTo-Color '#8A909C'
    Accent    = ConvertTo-Color '#3D7EBF'
    AccentHov = ConvertTo-Color '#4A8BCC'
    Selection = ConvertTo-Color '#2C4A6B'
    Ok        = ConvertTo-Color '#5FA877'
    Warn      = ConvertTo-Color '#C9A24E'
    Err       = ConvertTo-Color '#C96A6A'
    ErrHov    = ConvertTo-Color '#D67B7B'
}
$FontNormal = New-Object System.Drawing.Font('Segoe UI', 10)
$FontSmall = New-Object System.Drawing.Font('Segoe UI', 9)
$FontLabel = New-Object System.Drawing.Font('Segoe UI Semibold', 9.5)
$FontTitle = New-Object System.Drawing.Font('Segoe UI Semibold', 18)
$FontSection = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
$FontButtonPrimary = New-Object System.Drawing.Font('Segoe UI Semibold', 10)

if (-not ('UpdateRNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class UpdateRNative {
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
}
'@
}
function Set-DarkTitleBar {
    param([System.Windows.Forms.Form]$Window)
    $Window.Add_HandleCreated({
        param($s, $e)
        try { $v = 1; [void][UpdateRNative]::DwmSetWindowAttribute($s.Handle, 20, [ref]$v, 4) } catch {}
    })
}

function New-RoundedPath {
    param([System.Drawing.RectangleF]$Rect, [float]$Radius)
    $d = [Math]::Min($Radius * 2, [Math]::Min($Rect.Width, $Rect.Height))
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $p.AddArc($Rect.X, $Rect.Y, $d, $d, 180, 90)
    $p.AddArc($Rect.Right - $d, $Rect.Y, $d, $d, 270, 90)
    $p.AddArc($Rect.Right - $d, $Rect.Bottom - $d, $d, $d, 0, 90)
    $p.AddArc($Rect.X, $Rect.Bottom - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

function Invoke-RoundedFill {
    param([System.Drawing.Graphics]$G, [System.Windows.Forms.Control]$Control, $Fill, $Border, [float]$Radius = 8)
    $G.SmoothingMode = 'AntiAlias'
    $G.Clear($Control.Parent.BackColor)
    $rect = New-Object System.Drawing.RectangleF(0.5, 0.5, ($Control.Width - 1.5), ($Control.Height - 1.5))
    $path = New-RoundedPath -Rect $rect -Radius $Radius
    $brush = New-Object System.Drawing.SolidBrush($Fill)
    $G.FillPath($brush, $path)
    if ($Border) {
        $pen = New-Object System.Drawing.Pen($Border, 1)
        $G.DrawPath($pen, $path)
        $pen.Dispose()
    }
    $brush.Dispose(); $path.Dispose()
}

function New-ThemedButton {
    param([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H = 34, [switch]$Primary, [switch]$Danger)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Location = New-Object System.Drawing.Point($X, $Y)
    $b.Size = New-Object System.Drawing.Size($W, $H)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = $Theme.Bg
    $b.FlatAppearance.MouseDownBackColor = $Theme.Bg
    $b.BackColor = $Theme.Bg
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    if ($Primary -or $Danger) { $b.Font = $FontButtonPrimary }
    $b.Tag = @{ Primary = [bool]$Primary; Danger = [bool]$Danger; Hover = $false; Down = $false }
    $b.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
    $b.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Tag.Down = $false; $this.Invalidate() })
    $b.Add_MouseDown({ $this.Tag.Down = $true; $this.Invalidate() })
    $b.Add_MouseUp({ $this.Tag.Down = $false; $this.Invalidate() })
    $b.Add_EnabledChanged({ $this.Invalidate() })
    $b.Add_Paint({
        param($s, $e)
        $t = $s.Tag
        if (-not $s.Enabled) {
            $fill = $Theme.Header; $border = $Theme.Header; $fore = $Theme.Muted
        }
        elseif ($t.Danger) {
            $fill = if ($t.Hover -and -not $t.Down) { $Theme.ErrHov } else { $Theme.Err }
            $border = $fill; $fore = [System.Drawing.Color]::White
        }
        elseif ($t.Primary) {
            $fill = if ($t.Hover -and -not $t.Down) { $Theme.AccentHov } else { $Theme.Accent }
            $border = $fill; $fore = [System.Drawing.Color]::White
        }
        else {
            $fill = if ($t.Down) { $Theme.Header } elseif ($t.Hover) { $Theme.Border } else { $Theme.Header }
            $border = $Theme.Border; $fore = $Theme.Text
        }
        Invoke-RoundedFill -G $e.Graphics -Control $s -Fill $fill -Border $border -Radius 8
        [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $s.Text, $s.Font, $s.ClientRectangle, $fore,
            [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, EndEllipsis')
    })
    return $b
}

function New-ThemedLabel {
    param([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H = 22, $Font = $FontLabel, $Color = $Theme.Muted)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text
    $l.Location = New-Object System.Drawing.Point($X, $Y)
    $l.Size = New-Object System.Drawing.Size($W, $H)
    $l.Font = $Font
    $l.ForeColor = $Color
    $l.BackColor = [System.Drawing.Color]::Transparent
    return $l
}

function New-ThemedTextBox {
    param([int]$X, [int]$Y, [int]$W, [int]$H = 34, [System.Windows.Forms.Control]$Parent = $form,
        [System.Windows.Forms.AnchorStyles]$Anchor = 'Top, Left')
    $host_ = New-Object System.Windows.Forms.Panel
    $host_.Location = New-Object System.Drawing.Point($X, $Y)
    $host_.Size = New-Object System.Drawing.Size($W, $H)
    $host_.BackColor = $Theme.Bg
    $host_.Anchor = $Anchor
    $host_.Cursor = [System.Windows.Forms.Cursors]::IBeam
    $host_.Tag = @{ Error = $false }
    $t = New-Object System.Windows.Forms.TextBox
    $t.BorderStyle = 'None'
    $t.BackColor = $Theme.Panel
    $t.ForeColor = $Theme.Text
    $t.Font = $FontNormal
    $t.Location = New-Object System.Drawing.Point(12, [int](($H - $t.Height) / 2))
    $t.Width = $W - 24
    $t.Anchor = 'Left, Right'
    $t.Tag = $host_
    $host_.Controls.Add($t)
    $host_.Add_Paint({
        param($s, $e)
        $box = $s.Controls[0]
        $border = if ($box.Focused) { $Theme.Accent } elseif ($s.Tag.Error) { $Theme.Err } else { $Theme.Border }
        Invoke-RoundedFill -G $e.Graphics -Control $s -Fill $Theme.Panel -Border $border -Radius 8
    })
    $host_.Add_Resize({ $this.Invalidate() })
    $host_.Add_Click({ $this.Controls[0].Focus() })
    $t.Add_GotFocus({ $this.Tag.Invalidate() })
    $t.Add_LostFocus({ $this.Tag.Invalidate() })
    $Parent.Controls.Add($host_)
    return $t
}

function New-ThemedCheck {
    <# Rounded tick box + text (same look as the AppFetchR grid checkboxes). State in .Tag.Checked; .Tag.OnChange runs on click. #>
    param([string]$Text, [int]$X, [int]$Y, [int]$W, [System.Windows.Forms.Control]$Parent = $form)
    $check = New-Object System.Windows.Forms.Panel
    $check.Location = New-Object System.Drawing.Point($X, $Y)
    $check.Size = New-Object System.Drawing.Size($W, 24)
    $check.BackColor = $Theme.Bg
    $check.Cursor = [System.Windows.Forms.Cursors]::Hand
    $check.Tag = @{ Checked = $false; Hover = $false; Text = $Text; OnChange = $null }
    $check.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $g.Clear($Theme.Bg)
        $g.SmoothingMode = 'AntiAlias'
        $x = 0; $y = 3; $size = 18
        $path = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF($x, $y, $size, $size)) -Radius 5
        if ($s.Tag.Checked) {
            $fill = if (-not $s.Enabled) { $Theme.Border } elseif ($s.Tag.Hover) { $Theme.AccentHov } else { $Theme.Accent }
            $brush = New-Object System.Drawing.SolidBrush($fill)
            $g.FillPath($brush, $path); $brush.Dispose()
            $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 2)
            $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
            $points = [System.Drawing.PointF[]]@(
                (New-Object System.Drawing.PointF(($x + 4.5), ($y + 9.5))),
                (New-Object System.Drawing.PointF(($x + 7.8), ($y + 12.8))),
                (New-Object System.Drawing.PointF(($x + 13.5), ($y + 5.8))))
            $g.DrawLines($pen, $points); $pen.Dispose()
        }
        else {
            $brush = New-Object System.Drawing.SolidBrush($Theme.Panel)
            $g.FillPath($brush, $path); $brush.Dispose()
            $pen = New-Object System.Drawing.Pen($(if ($s.Tag.Hover -and $s.Enabled) { $Theme.Muted } else { $Theme.Border }), 1.5)
            $g.DrawPath($pen, $path); $pen.Dispose()
        }
        $path.Dispose()
        $color = if ($s.Enabled) { $Theme.Text } else { $Theme.Muted }
        [System.Windows.Forms.TextRenderer]::DrawText($g, $s.Tag.Text, $FontNormal,
            (New-Object System.Drawing.Rectangle(28, 0, ($s.Width - 28), $s.Height)), $color,
            [System.Windows.Forms.TextFormatFlags]'VerticalCenter, SingleLine, EndEllipsis')
    })
    $check.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
    $check.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Invalidate() })
    $check.Add_EnabledChanged({ $this.Invalidate() })
    $check.Add_Click({
        $this.Tag.Checked = -not $this.Tag.Checked
        $this.Invalidate()
        if ($this.Tag.OnChange) { & $this.Tag.OnChange }
    })
    $Parent.Controls.Add($check)
    return $check
}

function New-RoundedContainer {
    param([System.Windows.Forms.Control]$Child, [int]$X, [int]$Y, [int]$W, [int]$H,
        [System.Windows.Forms.AnchorStyles]$Anchor = 'Top, Left, Right')
    $c = New-Object System.Windows.Forms.Panel
    $c.Location = New-Object System.Drawing.Point($X, $Y)
    $c.Size = New-Object System.Drawing.Size($W, $H)
    $c.BackColor = $Theme.Bg
    $c.Padding = New-Object System.Windows.Forms.Padding(8)
    $c.Anchor = $Anchor
    $Child.Dock = 'Fill'
    $c.Controls.Add($Child)
    $c.Add_Paint({
        param($s, $e)
        Invoke-RoundedFill -G $e.Graphics -Control $s -Fill $Theme.Panel -Border $Theme.Border -Radius 10
    })
    $c.Add_Resize({ $this.Invalidate() })
    return $c
}

function Set-GridTheme {
    param([System.Windows.Forms.DataGridView]$Grid)
    $Grid.BackgroundColor = $Theme.Panel
    $Grid.BorderStyle = 'None'
    $Grid.GridColor = $Theme.Border
    $Grid.EnableHeadersVisualStyles = $false
    $Grid.CellBorderStyle = 'SingleHorizontal'
    $Grid.ColumnHeadersBorderStyle = 'None'
    $Grid.ColumnHeadersHeightSizeMode = 'DisableResizing'
    $Grid.ColumnHeadersHeight = 34
    $Grid.RowTemplate.Height = 28
    $Grid.RowHeadersVisible = $false
    $Grid.AllowUserToAddRows = $false
    $Grid.AllowUserToDeleteRows = $false
    $Grid.AllowUserToResizeRows = $false
    $Grid.SelectionMode = 'FullRowSelect'
    $Grid.AutoSizeColumnsMode = 'Fill'
    $Grid.ReadOnly = $true
    $h = $Grid.ColumnHeadersDefaultCellStyle
    $h.BackColor = $Theme.Panel; $h.ForeColor = $Theme.Muted; $h.Font = $FontLabel
    $h.SelectionBackColor = $Theme.Panel; $h.SelectionForeColor = $Theme.Muted
    $h.WrapMode = [System.Windows.Forms.DataGridViewTriState]::False
    $c = $Grid.DefaultCellStyle
    $c.BackColor = $Theme.Panel; $c.ForeColor = $Theme.Text; $c.Font = $FontSmall
    $c.SelectionBackColor = $Theme.Selection; $c.SelectionForeColor = $Theme.Text
    $Grid.AlternatingRowsDefaultCellStyle.BackColor = $Theme.PanelAlt
}

function Show-UpdateRDialog {
    <# Dark replacement for MessageBox. Returns 'Yes', 'No' or 'OK'. #>
    param(
        [string]$Title,
        [string]$Message,
        [ValidateSet('OK', 'YesNo')][string]$Buttons = 'OK',
        [ValidateSet('Info', 'Question', 'Warning', 'Error')][string]$Kind = 'Info',
        [string]$YesText = 'Yes',
        [string]$NoText = 'No'
    )
    $stripe = switch ($Kind) { 'Error' { $Theme.Err } 'Warning' { $Theme.Warn } default { $Theme.Accent } }
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = $AppTitle
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterScreen'
    $dlg.BackColor = $Theme.Bg
    $dlg.Font = $FontNormal
    $dlg.TopMost = $true
    Set-DarkTitleBar $dlg

    $bar = New-Object System.Windows.Forms.Panel
    $bar.BackColor = $stripe
    $bar.Location = New-Object System.Drawing.Point(24, 22)
    $lblTitle = New-ThemedLabel -Text $Title -X 40 -Y 18 -W 470 -H 30 -Font $FontSection -Color $Theme.Text
    $lblMsg = New-ThemedLabel -Text $Message -X 42 -Y 52 -W 470 -H 20 -Font $FontNormal -Color $Theme.Text
    $msgHeight = $lblMsg.GetPreferredSize((New-Object System.Drawing.Size(470, 0))).Height
    $lblMsg.Size = New-Object System.Drawing.Size(470, $msgHeight)
    $bar.Size = New-Object System.Drawing.Size(4, ($msgHeight + 34))
    $btnY = 52 + $msgHeight + 28
    $dlg.ClientSize = New-Object System.Drawing.Size(540, ($btnY + 56))
    $dlg.Controls.AddRange(@($bar, $lblTitle, $lblMsg))

    if ($Buttons -eq 'YesNo') {
        $no = New-ThemedButton -Text $NoText -X 168 -Y $btnY -W 170 -H 34
        $no.DialogResult = 'No'
        $yes = New-ThemedButton -Text $YesText -X 348 -Y $btnY -W 170 -H 34 -Primary
        $yes.DialogResult = 'Yes'
        $dlg.Controls.AddRange(@($no, $yes))
        $dlg.AcceptButton = $yes; $dlg.CancelButton = $no
    }
    else {
        $ok = New-ThemedButton -Text 'OK' -X 348 -Y $btnY -W 170 -H 34 -Primary
        $ok.DialogResult = 'OK'
        $dlg.Controls.Add($ok)
        $dlg.AcceptButton = $ok; $dlg.CancelButton = $ok
    }
    $result = $dlg.ShowDialog()
    $dlg.Dispose()
    return [string]$result
}

# ---------------------------------------------------------------------------
# Administrator check - Install needs admin rights, Analyze does not
# ---------------------------------------------------------------------------
$script:IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $script:IsAdmin) {
    $answer = Show-UpdateRDialog -Title 'Not running as administrator' -Kind Warning -Buttons YesNo `
        -YesText 'Restart as admin' -NoText 'Check only' -Message (
        "Installing updates needs administrator rights.`r`n`r`n" +
        "Restart $AppTitle as administrator? With 'Check only' you can compare versions, but not install on this computer.")
    if ($answer -eq 'Yes') {
        try {
            $pwshPath = (Get-Process -Id $PID).Path
            Start-Process -FilePath $pwshPath -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
            exit 0
        }
        catch {
            [void](Show-UpdateRDialog -Title 'Could not restart' -Kind Error -Message "Restart as administrator failed:`r`n$($_.Exception.Message)`r`n`r`nContinuing in Check only mode.")
        }
    }
}

# ---------------------------------------------------------------------------
# UI
# ---------------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text = $AppTitle
$form.ClientSize = New-Object System.Drawing.Size(1100, 900)
$form.MinimumSize = New-Object System.Drawing.Size(1116, 940)     # not narrower than the layout (header buttons)
$form.StartPosition = 'CenterScreen'
$form.BackColor = $Theme.Bg
$form.ForeColor = $Theme.Text
$form.Font = $FontNormal
Set-DarkTitleBar $form

$anchorTLR = [System.Windows.Forms.AnchorStyles]'Top, Left, Right'
$anchorTR = [System.Windows.Forms.AnchorStyles]'Top, Right'
$anchorTL = [System.Windows.Forms.AnchorStyles]'Top, Left'
$anchorAll = [System.Windows.Forms.AnchorStyles]'Top, Bottom, Left, Right'
$Dot = [string][char]0x25CF

# --- Header ---
$accentBar = New-Object System.Windows.Forms.Panel
$accentBar.BackColor = $Theme.Accent
$accentBar.Location = New-Object System.Drawing.Point(28, 22)
$accentBar.Size = New-Object System.Drawing.Size(4, 52)
$form.Controls.Add($accentBar)
$form.Controls.Add((New-ThemedLabel -Text $AppTitle -X 42 -Y 16 -W 400 -H 36 -Font $FontTitle -Color $Theme.Text))
$form.Controls.Add((New-ThemedLabel -Text $AppSubtitle -X 44 -Y 52 -W 480 -H 22 -Font $FontNormal -Color $Theme.Muted))

# --- Header right (2.1.0): Settings + Check for updates. The DeployR passcode is asked at Install (only when needed). ---
$buttonSetup = New-ThemedButton -Text 'Settings' -X 790 -Y 36 -W 110
$buttonSetup.Anchor = $anchorTR
$form.Controls.Add($buttonSetup)
$buttonCheck = New-ThemedButton -Text 'Check for updates' -X 910 -Y 36 -W 162 -Primary
$buttonCheck.Anchor = $anchorTR
$form.Controls.Add($buttonCheck)

# ---------------------------------------------------------------------------
# Setup (0.5.0) - same scheme as AppFetchR: collapsed summary strip <-> expanded fields,
# values are checked and only valid values are saved to %APPDATA%\2Pint-UpdateR\settings.json
# ---------------------------------------------------------------------------
# 1.2.0: the setup is saved next to the script (2Pint-UpdateR.json), so everyone who starts this copy of UpdateR
# (other admins, other servers via a share) gets the same setup without editing it. Per-user %APPDATA% is used
# only when that folder is not writable (then the shared file is still read first, the user file on top).
$SharedSettingsPath = Join-Path $PSScriptRoot '2Pint-UpdateR.json'
$UserSettingsPath = Join-Path $env:APPDATA '2Pint-UpdateR\settings.json'
function Test-FolderWritable {
    param([string]$Dir)
    try { $t = Join-Path $Dir ('.write-test-' + [guid]::NewGuid().ToString()); [IO.File]::WriteAllText($t, ''); Remove-Item -LiteralPath $t -Force; return $true }
    catch { return $false }
}
$SettingsPath = if (Test-FolderWritable $PSScriptRoot) { $SharedSettingsPath } else { $UserSettingsPath }
$script:Settings = @{
    SourceFolder           = "$env:USERPROFILE\Downloads"
    BootImageId            = $DefaultBootImageId
    RegenerateDelaySeconds = [string]$DefaultRegenerateDelaySeconds
    GenerateScriptPath     = $DefaultGenerateScriptPath
    DeployRModulePath      = $DeployRModulePath
    RemoteServers          = ''
    StifleRApiUrl          = ''
    TargetMode             = ''         # 'Local' or 'Remote' (2.0.0)
    ServerSource           = ''         # 'Api' or 'Manual'
    AutoDiscover           = ''         # 'True' / 'False'
    ClientDnsSuffix        = ''         # 2.5.0: empty = domain of the StifleR URL
    ClientParallel         = '10'       # 2.5.0: clients updated at the same time
}
$script:SettingsLoadNote = ''
$script:SettingsLoadedFrom = @()
# Read order: shared file, then (only when the shared folder is not writable) the user's own file on top.
# A user file from an earlier version is taken over into the shared file once (first start of 1.2.0).
$readOrder = @($SharedSettingsPath)
if ($SettingsPath -eq $UserSettingsPath -or -not (Test-Path -LiteralPath $SharedSettingsPath)) { $readOrder += $UserSettingsPath }
foreach ($path in $readOrder) {
    if (-not (Test-Path -LiteralPath $path)) { continue }
    try {
        $saved = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable
        foreach ($k in @($saved.Keys)) { if ($script:Settings.ContainsKey($k) -and $null -ne $saved[$k]) { $script:Settings[$k] = [string]$saved[$k] } }
        $script:SettingsLoadedFrom += $path
    }
    catch { $script:SettingsLoadNote = "Settings file unreadable ($path), using defaults for it." }
}
$script:Valid = @{ SourceFolder = $false; BootImageId = $false; RegenerateDelaySeconds = $false; GenerateScriptPath = $false; Module = $false }
$script:ModuleVersion = ''

function Save-Settings {
    try {
        New-Item -ItemType Directory -Path (Split-Path $SettingsPath) -Force | Out-Null
        $script:Settings | ConvertTo-Json | Set-Content -LiteralPath $SettingsPath -Encoding UTF8
    }
    catch {
        if ($SettingsPath -ne $UserSettingsPath) {
            # Shared file not writable (e.g. read-only share) - keep this user's changes in %APPDATA%
            $script:SettingsPath = $UserSettingsPath
            try {
                New-Item -ItemType Directory -Path (Split-Path $UserSettingsPath) -Force | Out-Null
                $script:Settings | ConvertTo-Json | Set-Content -LiteralPath $UserSettingsPath -Encoding UTF8
            }
            catch { Write-Host "Could not save settings: $($_.Exception.Message)" -ForegroundColor Yellow }
        }
        else { Write-Host "Could not save settings: $($_.Exception.Message)" -ForegroundColor Yellow }
    }
}

function Get-CleanPath {
    # Forgiving input (as in AppFetchR): strips quotes/spaces, expands %VARS%, fixes slashes, drops trailing backslash
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $p = $Path.Trim().Trim('"', "'").Trim()
    $p = [Environment]::ExpandEnvironmentVariables($p)
    $p = $p -replace '/', '\'
    if ($p.Length -gt 3) { $p = $p.TrimEnd('\') }
    if ($p -match '^[A-Za-z]:$') { $p += '\' }
    return $p
}

function Set-FieldState {
    # Status line next to a field label: coloured dot + message; red border on the field when invalid
    param([System.Windows.Forms.TextBox]$Box, [System.Windows.Forms.Label]$StatusLabel, [bool]$Ok, [string]$Message, [switch]$Info)
    if ($Box) { $Box.Tag.Tag.Error = -not $Ok; $Box.Tag.Invalidate() }
    if ($StatusLabel) {
        $StatusLabel.Text = "$Dot  $Message"
        $StatusLabel.ForeColor = if (-not $Ok) { $Theme.Err } elseif ($Info) { $Theme.Warn } else { $Theme.Ok }
    }
}

# --- Status strip (2.0.0): TARGET / SOURCE / DEPLOYR + Settings ---
# The setup lives in its own Settings window; the main window only shows its state (dot = OK / warning / problem,
# details in the tooltip, click = open Settings at that section).
$setupStrip = New-Object System.Windows.Forms.Panel
$setupStrip.Location = New-Object System.Drawing.Point(28, 100)
$setupStrip.Size = New-Object System.Drawing.Size(1044, 34)
$setupStrip.Anchor = $anchorTLR
$setupStrip.BackColor = $Theme.Bg

function Get-RemoteDeployRBarInfo {
    <# Remote mode: what counts is DeployR.Utility / pwsh / Generate.ps1 on the DeployR server(s), found by the access test. #>
    param([string]$Kind)
    if ($null -eq $script:AccessOk) { return @{ Value = 'checked on the DeployR server before the first remote step'; State = 'Warn' } }
    $servers = @($script:RemoteDeployR.Keys | Where-Object { $script:RemoteDeployR[$_] })
    if (-not $servers.Count) { return @{ Value = 'not needed - no DeployR on the servers'; State = 'Ok' } }
    $bad = @(); $good = @()
    foreach ($srv in $servers) {
        $st = $script:RemoteDeployR[$srv]
        if ($Kind -eq 'Module') {
            if ($st.Module -and $st.Pwsh) { $good += "$srv`: DeployR.Utility + PowerShell 7 found" }
            else { $bad += "$srv`: $(if (-not $st.Module) { 'DeployR.Utility missing' } else { 'PowerShell 7 (MSI) missing' })" }
        }
        else {
            if ($st.Generate) { $good += "$srv`: $($st.Generate)" } else { $bad += "$srv`: Generate.ps1 not found" }
        }
    }
    return @{ Value = (($good + $bad) -join '; '); State = $(if ($bad.Count) { 'Warn' } else { 'Ok' }) }
}

function Get-ShortHost { param([string]$Name) ($Name -split '\.')[0].ToLowerInvariant() }

function Get-SetupBarInfo {
    <# Caption + Short (drawn in the bar: the critical part) + Value (tooltip: everything) + State (dot colour). #>
    param([string]$Kind)
    $i = Get-SetupBarInfoCore $Kind
    if (-not $i.Short) { $i.Short = $i.Value }
    return $i
}

function Get-SetupBarInfoCore {
    param([string]$Kind)
    switch ($Kind) {
        'Status' {
            # 2.4.0: what the last step found; the download folder only shows up here when it is missing
            if (-not $script:Valid.SourceFolder) { return @{ Caption = 'STATUS'; Short = 'download folder not set'; Value = 'Download folder not set - click to fix'; State = 'Err' } }
            $folder = "Download folder: $($script:Settings.SourceFolder)"
            $at = if ($script:LastCheckTime) { $script:LastCheckTime.ToString('HH:mm') } else { '' }
            switch ($script:Mode) {
                'Check' {
                    $n = @($script:Products | Where-Object { $_.Status -in 'New release', 'Downloaded', 'In Downloads', 'Failed' })
                    $other = @($script:Products | Where-Object { $_.Status -in 'New channel', 'No channel', 'Check failed', 'Unknown version', 'Older than 4.0' })
                    if ($n.Count) {
                        $what = ($n | ForEach-Object { "$($_.Name)$(if ($_.Server) { " ($(Get-ShortHost $_.Server))" })" }) -join ', '
                        return @{ Caption = 'STATUS'; Short = "$at  -  $($n.Count) update$(if ($n.Count -ne 1) { 's' }) found"; Value = "Checked $at`: $what. $folder"; State = 'Info' }
                    }
                    $s2 = if ($other.Count) { "up to date, $($other.Count) need attention" } else { 'all up to date' }
                    return @{ Caption = 'STATUS'; Short = "$at  -  $s2"; Value = "Checked $at`: $s2. $folder"; State = $(if ($other.Count) { 'Warn' } else { 'Ok' }) }
                }
                'Analyze' {
                    $ready = @($script:Products | Where-Object { $_.Status -eq 'Update' }).Count
                    $done = @($script:Products | Where-Object { $_.Status -eq 'Done' }).Count
                    $failed = @($script:Products | Where-Object { $_.Status -eq 'Failed' }).Count
                    $restart = @($script:Products | Where-Object { $_.Status -eq 'Restart needed' }).Count
                    if ($done -or $failed -or $restart) {
                        $txt = "installed $done$(if ($restart) { ", $restart need a restart" })$(if ($failed) { ", $failed failed" })"
                        return @{ Caption = 'STATUS'; Short = $txt; Value = "Last install: $txt. $folder"; State = $(if ($failed) { 'Err' } elseif ($restart) { 'Warn' } else { 'Ok' }) }
                    }
                    if ($ready) { return @{ Caption = 'STATUS'; Short = "$ready ready to install"; Value = "$ready package(s) prepared and checked - click Install. $folder"; State = 'Info' } }
                    return @{ Caption = 'STATUS'; Short = 'nothing to install'; Value = "Packages checked - nothing to install. $folder"; State = 'Ok' }
                }
                default { return @{ Caption = 'STATUS'; Short = 'not checked yet'; Value = "Click Check for updates. $folder"; State = 'Idle' } }
            }
        }
        'Target' {
            if ($script:Settings.TargetMode -ne 'Remote') { return @{ Caption = 'TARGET'; Short = "this computer ($($env:COMPUTERNAME.ToLowerInvariant()))"; Value = "This computer ($env:COMPUTERNAME)"; State = 'Ok' } }
            $names = @($script:RemoteServers)
            $src = if ($script:Settings.ServerSource -eq 'Api') { "StifleR ($(([Uri]$script:Settings.StifleRApiUrl).Host))" } else { 'manual list' }
            if (-not $names.Count) {
                $how = if ($script:Settings.ServerSource -eq 'Api') { 'found by Discover at the next Check for updates' } else { 'open Settings and add servers' }
                return @{ Caption = 'TARGET'; Short = 'no servers yet'; Value = "Remote - no servers yet ($how)"; State = $(if ($script:Settings.ServerSource -eq 'Api' -and $script:Settings.StifleRApiUrl) { 'Warn' } else { 'Err' }) }
            }
            $base = "$($names.Count) server(s) from $src`: $($names -join ', ')  [$(Get-CredentialSummary)]"
            $hosts = ($names | ForEach-Object { Get-ShortHost $_ }) -join ', '
            switch ($script:AccessOk) {
                $true { return @{ Caption = 'TARGET'; Short = "$hosts  -  access OK"; Value = "$base - access OK"; State = 'Ok' } }
                $false { return @{ Caption = 'TARGET'; Short = "$hosts  -  access problem"; Value = "$base - access problem (Settings > Test now)"; State = 'Err' } }
                default { return @{ Caption = 'TARGET'; Short = "$hosts  -  access not tested"; Value = "$base - access is tested before the first step"; State = 'Warn' } }
            }
        }
        default {
            # DEPLOYR: boot image + delay, and Generate.ps1 / DeployR.Utility (this computer, or the DeployR server)
            if (-not $script:Valid.RegenerateDelaySeconds) {
                return @{ Caption = 'DEPLOYR'; Short = 'delay invalid'; Value = 'Regenerate delay invalid - click to fix'; State = 'Err' }
            }
            if (-not $script:Valid.BootImageId) {
                return @{ Caption = 'DEPLOYR'; Short = 'boot image ID not set'; Value = 'Boot image ID not set - needed to regenerate the boot image after a DeployR update'; State = 'Warn' }
            }
            $boot = "Boot image $($script:Settings.BootImageId), regenerated $($script:Settings.RegenerateDelaySeconds) s after DeployR starts"
            $bootShort = "$(([string]$script:Settings.BootImageId).Trim('{}').Substring(0, 8))...  -  $($script:Settings.RegenerateDelaySeconds) s"
            if ($script:Settings.TargetMode -eq 'Remote') {
                $m = Get-RemoteDeployRBarInfo 'Module'; $g = Get-RemoteDeployRBarInfo 'Generate'
                $state = if ('Err' -in $m.State, $g.State) { 'Err' } elseif ('Warn' -in $m.State, $g.State) { 'Warn' } else { 'Ok' }
                $detail = if ($m.Value -eq $g.Value) { $m.Value } else { "$($m.Value); $($g.Value)" }
                $where = @($script:RemoteDeployR.Keys | Where-Object { $script:RemoteDeployR[$_] } | ForEach-Object { Get-ShortHost $_ }) -join ', '
                $tail = if ($state -eq 'Ok' -and $where) { "on $where" } elseif ($state -eq 'Ok') { 'no DeployR' } elseif ($null -eq $script:AccessOk) { 'not tested' } else { 'check tooltip' }
                return @{ Caption = 'DEPLOYR'; Short = "$bootShort  -  $tail"; Value = "$boot. DeployR server: $detail"; State = $state }
            }
            $issues = @()
            if (-not $script:Valid.Module) { $issues += 'DeployR.Utility not found' }
            if (-not $script:Valid.GenerateScriptPath) { $issues += 'Generate.ps1 not found' }
            $val = if ($issues.Count) { "$boot. $($issues -join ', ') - boot image regeneration not available" } else { "$boot. DeployR.Utility $(if ($script:ModuleVersion) { "v$script:ModuleVersion" }), Generate.ps1 found" }
            return @{ Caption = 'DEPLOYR'; Short = "$bootShort$(if ($issues.Count) { '  -  regeneration not available' })"; Value = $val; State = $(if ($issues.Count) { 'Warn' } else { 'Ok' }) }
        }
    }
}

function New-SetupBar {
    param([string]$Kind, [int]$X, [int]$W, [System.Windows.Forms.AnchorStyles]$Anchor)
    $bar = New-Object System.Windows.Forms.Panel
    $bar.Location = New-Object System.Drawing.Point($X, 0)
    $bar.Size = New-Object System.Drawing.Size($W, 34)
    $bar.Anchor = $Anchor
    $bar.BackColor = $Theme.Bg
    $bar.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bar.Tag = @{ Kind = $Kind; Hover = $false }
    $bar.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $info = Get-SetupBarInfo $s.Tag.Kind
        $stateColor = switch ($info.State) { 'Ok' { $Theme.Ok } 'Warn' { $Theme.Warn } 'Info' { $Theme.Accent } 'Idle' { $Theme.Muted } default { $Theme.Err } }
        $border = if ($info.State -eq 'Err') { $Theme.Err } elseif ($s.Tag.Hover) { $Theme.Muted } else { $Theme.Border }
        Invoke-RoundedFill -G $g -Control $s -Fill $Theme.Panel -Border $border -Radius 8
        $b = New-Object System.Drawing.SolidBrush($stateColor)
        $g.FillEllipse($b, [float]14, [float](($s.Height - 8) / 2), [float]8, [float]8); $b.Dispose()
        $flags = [System.Windows.Forms.TextFormatFlags]'VerticalCenter, SingleLine, EndEllipsis'
        $capColor = switch ($info.State) { 'Warn' { $Theme.Warn } 'Err' { $Theme.Err } default { $Theme.Text } }
        $capW = [System.Windows.Forms.TextRenderer]::MeasureText($info.Caption, $FontLabel).Width
        [System.Windows.Forms.TextRenderer]::DrawText($g, $info.Caption, $FontLabel,
            (New-Object System.Drawing.Rectangle(30, 0, $capW, $s.Height)), $capColor, $flags)
        # Critical part after the name (full text in the tooltip)
        $short = [string]$info.Short
        if ($short) {
            [System.Windows.Forms.TextRenderer]::DrawText($g, $short, $FontSmall,
                (New-Object System.Drawing.Rectangle((36 + $capW), 0, [Math]::Max(0, $s.Width - $capW - 46), $s.Height)), $(if ($info.State -eq 'Idle') { $Theme.Muted } else { $Theme.Text }), $flags)
        }
    })
    $bar.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
    $bar.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Invalidate() })
    $bar.Add_Resize({ $this.Invalidate() })
    $bar.Add_Click({ if (-not $script:Busy) { Show-Settings -Focus $(if ($this.Tag.Kind -eq 'Status') { 'Source' } else { $this.Tag.Kind }) } })
    $setupStrip.Controls.Add($bar)
    return $bar
}
$setupBarTarget = New-SetupBar -Kind 'Target' -X 0 -W 344 -Anchor $anchorTL
$setupBarStatus = New-SetupBar -Kind 'Status' -X 350 -W 344 -Anchor $anchorTL
$setupBarDeployR = New-SetupBar -Kind 'DeployR' -X 700 -W 344 -Anchor $anchorTL
$setupStrip.Add_Resize({
    # three equal bars over the full width when the window is resized
    $w = [int](($setupStrip.Width - 12) / 3)
    $setupBarTarget.SetBounds(0, 0, $w, 34)
    $setupBarStatus.SetBounds(($w + 6), 0, $w, 34)
    $setupBarDeployR.SetBounds((2 * $w + 12), 0, ($setupStrip.Width - 2 * $w - 12), 34)
})
$script:AccessOk = $null
$setupTip = New-Object System.Windows.Forms.ToolTip
function Update-SetupTips {
    foreach ($bar in @($setupBarTarget, $setupBarStatus, $setupBarDeployR)) {
        $info = Get-SetupBarInfo $bar.Tag.Kind
        $setupTip.SetToolTip($bar, "$($info.Caption): $($info.Value)")
    }
}
$form.Controls.Add($setupStrip)


# ---------------------------------------------------------------------------
# Settings window (2.0.0)
#   Sections: TARGET (this computer / remote servers; server list from the StifleR API or typed in; account),
#   PACKAGES (download folder), DEPLOYR (boot image, delay; Generate.ps1 + DeployR.Utility only for this computer).
#   Rows that do not apply are hidden and the window shrinks. Values are checked when a field is left, as before.
# ---------------------------------------------------------------------------
$settingsForm = New-Object System.Windows.Forms.Form
$settingsForm.Text = "$AppTitle - Settings"
$settingsForm.FormBorderStyle = 'FixedDialog'
$settingsForm.MaximizeBox = $false; $settingsForm.MinimizeBox = $false
$settingsForm.ShowInTaskbar = $false
$settingsForm.StartPosition = 'CenterParent'
$settingsForm.BackColor = $Theme.Bg
$settingsForm.ForeColor = $Theme.Text
$settingsForm.Font = $FontNormal
$settingsForm.ClientSize = New-Object System.Drawing.Size(880, 700)
Set-DarkTitleBar $settingsForm

$script:SettingsRows = New-Object System.Collections.Generic.List[object]
$script:RowRel = @{}
function Add-SettingsRow {
    <# Controls are created at Y relative to their row; Update-SettingsLayout stacks the visible rows. #>
    param([object[]]$Controls, [int]$Height, [scriptblock]$When = { $true })
    foreach ($c in $Controls) { $script:RowRel[$c] = $c.Top }
    $script:SettingsRows.Add(@{ Controls = $Controls; Height = $Height; When = $When })
}
function New-SettingsLabel {
    param([string]$Text, [int]$X, [int]$Y, [int]$W, [switch]$Section, [switch]$Status)
    $l = if ($Section) { New-ThemedLabel -Text $Text -X $X -Y $Y -W $W -H 28 -Font $FontSection -Color $Theme.Text }
         elseif ($Status) { New-ThemedLabel -Text $Text -X $X -Y $Y -W $W -H 18 -Font $FontSmall }
         else { New-ThemedLabel -Text $Text -X $X -Y $Y -W $W }
    if ($Status) { $l.AutoEllipsis = $true }
    $settingsForm.Controls.Add($l)
    return $l
}
function New-SettingsButton {
    param([string]$Text, [int]$X, [int]$Y, [int]$W = 120, [switch]$Primary)
    $b = if ($Primary) { New-ThemedButton -Text $Text -X $X -Y $Y -W $W -Primary } else { New-ThemedButton -Text $Text -X $X -Y $Y -W $W }
    $settingsForm.Controls.Add($b)
    return $b
}
$whenRemote = { $script:Settings.TargetMode -eq 'Remote' }
$whenApi = { $script:Settings.TargetMode -eq 'Remote' -and $script:Settings.ServerSource -eq 'Api' }
$whenLocal = { $script:Settings.TargetMode -ne 'Remote' }

# TARGET
$secTarget = New-SettingsLabel -Text 'TARGET' -X 24 -Y 0 -W 400 -Section
Add-SettingsRow @($secTarget) 36
$radioLocal = New-ThemedCheck -Text 'This computer' -X 24 -Y 2 -W 220 -Parent $settingsForm
$radioRemote = New-ThemedCheck -Text 'Remote servers (PowerShell Remoting)' -X 260 -Y 2 -W 360 -Parent $settingsForm
Add-SettingsRow @($radioLocal, $radioRemote) 38
$labelListFrom = New-SettingsLabel -Text 'SERVER LIST' -X 24 -Y 4 -W 120
$radioApi = New-ThemedCheck -Text 'From StifleR' -X 150 -Y 2 -W 220 -Parent $settingsForm
$radioManual = New-ThemedCheck -Text 'Typed in' -X 390 -Y 2 -W 200 -Parent $settingsForm
Add-SettingsRow @($labelListFrom, $radioApi, $radioManual) 40 $whenRemote
$labelApi = New-SettingsLabel -Text 'STIFLER URL' -X 24 -Y 0 -W 200
$labelApiStatus = New-SettingsLabel -Text '' -X 230 -Y 2 -W 626 -Status
$textApi = New-ThemedTextBox -X 24 -Y 24 -W 700 -Parent $settingsForm
$textApi.PlaceholderText = 'https://stifler.contoso.com:9000'
$buttonDiscover = New-SettingsButton -Text 'Discover now' -X 736 -Y 24
$checkAutoDiscover = New-ThemedCheck -Text 'Refresh the server list from StifleR at every Check for updates' -X 24 -Y 68 -W 700 -Parent $settingsForm
Add-SettingsRow @($labelApi, $labelApiStatus, $textApi.Tag, $buttonDiscover, $checkAutoDiscover) 104 $whenApi
$labelServers = New-SettingsLabel -Text 'SERVERS' -X 24 -Y 0 -W 200
$labelServersStatus = New-SettingsLabel -Text '' -X 230 -Y 2 -W 626 -Status
$textServers = New-ThemedTextBox -X 24 -Y 24 -W 700 -Parent $settingsForm
$textServers.PlaceholderText = 'Server names separated by commas (filled in by Discover when the list comes from StifleR)'
$buttonTestAccess = New-SettingsButton -Text 'Test now' -X 736 -Y 24
Add-SettingsRow @($labelServers, $labelServersStatus, $textServers.Tag, $buttonTestAccess) 72 $whenRemote
$labelCredStatus = New-SettingsLabel -Text '' -X 24 -Y 10 -W 700 -Status
$buttonCredentials = New-SettingsButton -Text 'Account...' -X 736 -Y 2
Add-SettingsRow @($labelCredStatus, $buttonCredentials) 52 $whenRemote
$script:RemoteServers = @()

# PACKAGES
$secPackages = New-SettingsLabel -Text 'PACKAGES' -X 24 -Y 6 -W 400 -Section
Add-SettingsRow @($secPackages) 42
$labelSource = New-SettingsLabel -Text 'DOWNLOAD FOLDER' -X 24 -Y 0 -W 200
$labelSourceStatus = New-SettingsLabel -Text '' -X 230 -Y 2 -W 626 -Status
$textSource = New-ThemedTextBox -X 24 -Y 24 -W 700 -Parent $settingsForm
$textSource.PlaceholderText = 'Folder the zip files are downloaded to and read from, e.g. C:\Users\<you>\Downloads'
$buttonSourceBrowse = New-SettingsButton -Text 'Browse' -X 736 -Y 24
Add-SettingsRow @($labelSource, $labelSourceStatus, $textSource.Tag, $buttonSourceBrowse) 76

# DEPLOYR
$secDeployR = New-SettingsLabel -Text 'DEPLOYR' -X 24 -Y 6 -W 400 -Section
Add-SettingsRow @($secDeployR) 42
$labelBootImage = New-SettingsLabel -Text 'BOOT IMAGE ID' -X 24 -Y 0 -W 300
$labelDelay = New-SettingsLabel -Text 'REGENERATE DELAY (S)' -X 340 -Y 0 -W 170
$labelBootStatus = New-SettingsLabel -Text '' -X 520 -Y 2 -W 336 -Status
$textBootImage = New-ThemedTextBox -X 24 -Y 24 -W 300 -Parent $settingsForm
$textDelay = New-ThemedTextBox -X 340 -Y 24 -W 160 -Parent $settingsForm
Add-SettingsRow @($labelBootImage, $labelDelay, $labelBootStatus, $textBootImage.Tag, $textDelay.Tag) 76
$labelGenerate = New-SettingsLabel -Text 'GENERATE.PS1 (THIS COMPUTER)' -X 24 -Y 0 -W 400
$textGenerate = New-ThemedTextBox -X 24 -Y 24 -W 700 -Parent $settingsForm
$buttonGenerateBrowse = New-SettingsButton -Text 'Browse' -X 736 -Y 24
Add-SettingsRow @($labelGenerate, $textGenerate.Tag, $buttonGenerateBrowse) 76 $whenLocal
$labelModulePath = New-SettingsLabel -Text 'DEPLOYR.UTILITY MODULE' -X 24 -Y 0 -W 200
$labelModuleStatus = New-SettingsLabel -Text '' -X 230 -Y 2 -W 626 -Status
$textModule = New-ThemedTextBox -X 24 -Y 24 -W 700 -Parent $settingsForm
$textModule.PlaceholderText = 'Folder of DeployR.Utility (or its parent, or the .psd1 file)'
$buttonModuleBrowse = New-SettingsButton -Text 'Browse' -X 736 -Y 24
Add-SettingsRow @($labelModulePath, $labelModuleStatus, $textModule.Tag, $buttonModuleBrowse) 76 $whenLocal

# CLIENTS (2.5.0)
$secClients = New-SettingsLabel -Text 'STIFLER CLIENTS' -X 24 -Y 6 -W 400 -Section
Add-SettingsRow @($secClients) 42
$labelClientSuffix = New-SettingsLabel -Text 'DNS SUFFIX OF THE CLIENTS' -X 24 -Y 0 -W 300
$labelClientParallel = New-SettingsLabel -Text 'AT THE SAME TIME' -X 340 -Y 0 -W 170
$labelClientStatus = New-SettingsLabel -Text '' -X 520 -Y 2 -W 336 -Status
$textClientSuffix = New-ThemedTextBox -X 24 -Y 24 -W 300 -Parent $settingsForm
$textClientSuffix.PlaceholderText = 'e.g. holonet.lab (empty = domain of the StifleR URL)'
$textClientParallel = New-ThemedTextBox -X 340 -Y 24 -W 160 -Parent $settingsForm
Add-SettingsRow @($labelClientSuffix, $labelClientParallel, $labelClientStatus, $textClientSuffix.Tag, $textClientParallel.Tag) 76

function Get-ClientDnsSuffix {
    <# Suffix for client names from the StifleR API (ComputerName is the short name): setting, else the StifleR host's domain. #>
    $s = ([string]$script:Settings.ClientDnsSuffix).Trim().Trim('.')
    if ($s) { return $s }
    try { $h = ([Uri]$script:Settings.StifleRApiUrl).Host; if ($h -match '\.') { return ($h -split '\.', 2)[1] } } catch { }
    return ''
}

function Update-ClientFields {
    $suffix = $textClientSuffix.Text.Trim().Trim('.')
    $par = 0
    $suffixOk = (-not $suffix) -or ($suffix -match '^[A-Za-z0-9][A-Za-z0-9\.\-]*$')
    $parOk = [int]::TryParse($textClientParallel.Text.Trim(), [ref]$par) -and $par -ge 1 -and $par -le 50
    $textClientSuffix.Tag.Tag.Error = -not $suffixOk; $textClientSuffix.Tag.Invalidate()
    $textClientParallel.Tag.Tag.Error = -not $parOk; $textClientParallel.Tag.Invalidate()
    if ($suffixOk) { $script:Settings.ClientDnsSuffix = $suffix }
    if ($parOk) { $script:Settings.ClientParallel = [string]$par }
    if ($suffixOk -and $parOk) { Save-Settings }
    if (-not $suffixOk) { Set-FieldState -Box $null -StatusLabel $labelClientStatus -Ok $false -Message 'Not a DNS suffix' }
    elseif (-not $parOk) { Set-FieldState -Box $null -StatusLabel $labelClientStatus -Ok $false -Message '1 - 50 clients at the same time' }
    else {
        $eff = Get-ClientDnsSuffix
        Set-FieldState -Box $null -StatusLabel $labelClientStatus -Ok $true -Info:(-not $suffix) -Message $(if ($suffix) { 'OK' } elseif ($eff) { "Using $eff (from the StifleR URL)" } else { 'Set the StifleR URL or a suffix' })
    }
    return ($suffixOk -and $parOk)
}
$textClientSuffix.Add_Leave({ [void](Update-ClientFields) })
$textClientParallel.Add_Leave({ [void](Update-ClientFields) })

$buttonSettingsDone = New-SettingsButton -Text 'Done' -X 736 -Y 0 -Primary
$labelSettingsHint = New-SettingsLabel -Text '' -X 24 -Y 0 -W 700 -Status
$labelSettingsHint.AutoEllipsis = $true

function Update-SettingsLayout {
    $y = 18
    foreach ($row in $script:SettingsRows) {
        $vis = [bool](& $row.When)
        foreach ($c in $row.Controls) {
            $c.Visible = $vis
            if ($vis) { $c.Top = $y + $script:RowRel[$c] }
        }
        if ($vis) { $y += $row.Height }
    }
    $buttonSettingsDone.Top = $y + 8
    $labelSettingsHint.Top = $y + 16
    $settingsForm.ClientSize = New-Object System.Drawing.Size(880, ($y + 62))
    foreach ($pair in @(@($radioLocal, ($script:Settings.TargetMode -ne 'Remote')), @($radioRemote, ($script:Settings.TargetMode -eq 'Remote')),
            @($radioApi, ($script:Settings.ServerSource -eq 'Api')), @($radioManual, ($script:Settings.ServerSource -ne 'Api')),
            @($checkAutoDiscover, ($script:Settings.AutoDiscover -eq 'True')))) {
        $pair[0].Tag.Checked = [bool]$pair[1]; $pair[0].Invalidate()
    }
}

function Set-TargetMode {
    param([string]$Mode)
    $script:Settings.TargetMode = $Mode
    Save-Settings
    [void](Update-ServersField $textServers.Text)
    Update-SettingsLayout
    [void](Update-BootFields)
}

function Set-ServerSource {
    param([string]$Source)
    $script:Settings.ServerSource = $Source
    Save-Settings
    Update-SettingsLayout
    $setupStrip.Invalidate($true); Update-SetupTips
}

function Update-ApiField {
    $u = $textApi.Text.Trim().TrimEnd('/')
    $parsed = $null
    if (-not $u) {
        $script:Settings.StifleRApiUrl = ''; Save-Settings
        Set-FieldState -Box $textApi -StatusLabel $labelApiStatus -Ok $false -Message 'Enter the StifleR URL, e.g. https://stifler.contoso.com:9000'
        return $false
    }
    if (-not ([Uri]::TryCreate($u, [UriKind]::Absolute, [ref]$parsed) -and $parsed.Scheme -in 'https', 'http')) {
        Set-FieldState -Box $textApi -StatusLabel $labelApiStatus -Ok $false -Message 'Not a URL - e.g. https://stifler.contoso.com:9000'
        return $false
    }
    $textApi.Text = $u
    if ($script:Settings.StifleRApiUrl -ne $u) {
        $script:Settings.StifleRApiUrl = $u; Save-Settings
        Set-FieldState -Box $textApi -StatusLabel $labelApiStatus -Ok $true -Info -Message 'Saved - click Discover now to read the servers'
    }
    elseif ($labelApiStatus.ForeColor -eq $Theme.Err -or -not $labelApiStatus.Text) {
        Set-FieldState -Box $textApi -StatusLabel $labelApiStatus -Ok $true -Message 'OK'
    }
    return $true
}

function Show-Settings {
    <# Opens the Settings window (modal), optionally at a section and with a hint (e.g. what Check for updates needs). #>
    param([string]$Focus, [string]$Hint)
    Update-SettingsLayout
    $labelSettingsHint.Text = if ($Hint) { "$Dot  $Hint" } else { '' }
    $labelSettingsHint.ForeColor = $Theme.Warn
    $target = switch ($Focus) {
        'Target' { if ($script:Settings.TargetMode -eq 'Remote') { if ($script:Settings.ServerSource -eq 'Api') { $textApi } else { $textServers } } else { $null } }
        'Source' { $textSource }
        'DeployR' { $textBootImage }
        default { $null }
    }
    if ($target) { $settingsForm.ActiveControl = $target }
    [void]$settingsForm.ShowDialog($form)
    $setupStrip.Invalidate($true); Update-SetupTips; Update-Buttons
}

$RequiredDeployRCommands = @('Connect-DeployR', 'Get-DeployRContentItem')

function Resolve-DeployRModule {
    <#
      Same as AppFetchR: accepts the module folder, its parent (e.g. PSModules), or the .psd1/.psm1 file.
      Imports it and checks the cmdlets this tool needs exist. Returns @{ Ok; Path; Version; Message }
    #>
    param([string]$InputPath)
    $p = Get-CleanPath $InputPath
    if (-not $p) {
        return @{ Ok = $false; Message = 'Point to the DeployR.Utility module folder (usually ...\DeployR\Client\PSModules\DeployR.Utility).' }
    }
    if (-not (Test-Path -LiteralPath $p)) {
        return @{ Ok = $false; Message = "Path not found: $p" }
    }
    $file = $null
    $item = Get-Item -LiteralPath $p
    if (-not $item.PSIsContainer) {
        if ($item.Name -match '^DeployR\.Utility\.ps[dm]1$') { $file = $item }
        else { return @{ Ok = $false; Message = 'That file is not the DeployR.Utility module. Select its folder or DeployR.Utility.psd1.' } }
    }
    else {
        foreach ($name in 'DeployR.Utility.psd1', 'DeployR.Utility.psm1') {
            foreach ($dir in @($p, (Join-Path $p 'DeployR.Utility'))) {
                $candidate = Join-Path $dir $name
                if (-not $file -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { $file = Get-Item -LiteralPath $candidate }
            }
        }
        if (-not $file) {
            $file = Get-ChildItem -LiteralPath $p -Recurse -Depth 4 -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -in 'DeployR.Utility.psd1', 'DeployR.Utility.psm1' } |
                Sort-Object { $_.Extension -ne '.psd1' } | Select-Object -First 1
        }
        if (-not $file) {
            return @{ Ok = $false; Message = "No DeployR.Utility module found in $p (searched 4 levels deep)." }
        }
    }
    # 0.5.4: the module is NOT imported into this process. Its DLLs would stay locked until UpdateR is closed,
    # and the DeployR installer must replace them (it then asked to close "PowerShell 7" = UpdateR itself).
    # Only the manifest is read here; Connect and boot image regeneration import the module in a separate pwsh process.
    $ver = ''
    $note = ''
    $psd1 = if ($file.Extension -eq '.psd1') { $file } else { Get-Item -LiteralPath (Join-Path $file.DirectoryName 'DeployR.Utility.psd1') -ErrorAction SilentlyContinue }
    if ($psd1) {
        try {
            $manifest = Import-PowerShellDataFile -LiteralPath $psd1.FullName -ErrorAction Stop
            if ($manifest.ModuleVersion) { $ver = [string]$manifest.ModuleVersion }
            $exported = @($manifest.FunctionsToExport) + @($manifest.CmdletsToExport) | Where-Object { $_ }
            if ($exported.Count -and -not ($exported -contains '*')) {
                $missing = @($RequiredDeployRCommands | Where-Object { $_ -notin $exported })
                if ($missing.Count) {
                    return @{ Ok = $false; Message = "Module manifest does not export: $($missing -join ', '). Wrong or outdated DeployR version?" }
                }
            }
            else { $note = ' (commands are checked on Connect)' }
        }
        catch { return @{ Ok = $false; Message = "Module manifest could not be read: $($_.Exception.Message)" } }
    }
    else { $note = ' (no manifest - commands are checked on Connect)' }
    return @{ Ok = $true; Path = $file.Directory.FullName; File = $file.FullName; Version = $ver
              Message = ("DeployR.Utility $ver".Trim() + " - found, not loaded into UpdateR$note") }
}

function Update-ModuleField {
    # Not required for Check / Download / Analyze / Install - only for Connect and boot image regeneration (yellow when missing)
    param([string]$Path)
    $r = Resolve-DeployRModule $Path
    if ($r.Ok) {
        $textModule.Text = $r.Path
        $script:Valid.Module = $true
        $script:ModuleVersion = $r.Version
        $script:DeployRModulePath = $r.Path
        $script:DeployRModuleFile = $r.File
        $script:Settings.DeployRModulePath = $r.Path
        Save-Settings
        Set-FieldState -Box $textModule -StatusLabel $labelModuleStatus -Ok $true -Message $r.Message
    }
    else {
        $textModule.Text = Get-CleanPath $Path
        $script:Valid.Module = $false
        $script:ModuleVersion = ''
        $textModule.Tag.Tag.Error = -not $script:RemoteServers.Count; $textModule.Tag.Invalidate()
        Set-FieldState -Box $null -StatusLabel $labelModuleStatus -Ok $true -Info -Message "$($r.Message)  -  Connect and boot image regeneration are not available"
    }
    $setupStrip.Invalidate($true)
    Update-SetupTips
    return $r.Ok
}

function Update-CredentialLabel {
    $labelCredStatus.Text = "$Dot  $(Get-CredentialSummary)"
    $labelCredStatus.ForeColor = if (-not $script:Creds.Count -and -not $script:IsDomainJoined -and $script:RemoteServers.Count) { $Theme.Warn } elseif ($script:Creds.Count) { $Theme.Ok } else { $Theme.Muted }
}

function Update-ServersField {
    <# The typed / discovered list is always kept; it is the target only when TARGET = Remote servers. #>
    param([string]$Text)
    $names = @(([string]$Text) -split '[,;\s]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
    $bad = @($names | Where-Object { $_ -notmatch '^[A-Za-z0-9][A-Za-z0-9\.\-]*$' })
    if ($bad.Count) {
        $textServers.Tag.Tag.Error = $true; $textServers.Tag.Invalidate()
        Set-FieldState -Box $null -StatusLabel $labelServersStatus -Ok $false -Message "Not a server name: $($bad -join ', ')"
        return $false
    }
    $textServers.Tag.Tag.Error = $false; $textServers.Tag.Invalidate()
    $textServers.Text = $names -join ', '
    $effective = if ($script:Settings.TargetMode -eq 'Remote') { $names } else { @() }
    if ((@($script:RemoteServers) -join ',') -ne ($effective -join ',')) {
        if (Get-Command Close-RemoteSessions -ErrorAction SilentlyContinue) { Close-RemoteSessions }
        $script:RemoteInventory = @{}
        $script:AccessOk = $null
        $script:RemoteDeployR = @{}
        if ($script:Products.Count -and (Get-Command Write-Log -ErrorAction SilentlyContinue)) {
            $gridProducts.Rows.Clear(); $script:Products = @(); $script:DownloadTargets = @{}; $script:Mode = ''
            Write-Log 'Target changed - run Check for updates again.' Warn
        }
    }
    $script:RemoteServers = $effective
    $script:Settings.RemoteServers = $names -join ', '
    Save-Settings
    if ($script:Settings.TargetMode -eq 'Remote') {
        $msg = if ($names.Count) { "$($names.Count) server(s) - access is tested automatically before the first step" }
               elseif ($script:Settings.ServerSource -eq 'Api') { 'Empty - filled in by Discover now / at Check for updates' } else { 'Enter at least one server' }
        Set-FieldState -Box $null -StatusLabel $labelServersStatus -Ok ($names.Count -gt 0 -or $script:Settings.ServerSource -eq 'Api') -Info:(-not $names.Count) -Message $msg
        $labelTarget.Text = if ($names.Count) { "TARGET:  $($names -join ', ')  (remote)" } else { 'TARGET:  remote - no servers yet' }
        $labelTarget.ForeColor = $Theme.Warn
    }
    else {
        $labelTarget.Text = "TARGET:  this computer ($env:COMPUTERNAME)"
        $labelTarget.ForeColor = $Theme.Muted
    }
    if (Get-Command Update-CredentialLabel -ErrorAction SilentlyContinue) { Update-CredentialLabel }
    $setupStrip.Invalidate($true)
    Update-SetupTips
    if (Get-Command Update-Buttons -ErrorAction SilentlyContinue) { Update-Buttons }
    return ($names.Count -gt 0 -or $script:Settings.TargetMode -ne 'Remote' -or $script:Settings.ServerSource -eq 'Api')
}

function Update-SourceField {
    param([string]$Path)
    $p = Get-CleanPath $Path
    $textSource.Text = $p
    if ($p -and (Test-Path -LiteralPath $p -PathType Container)) {
        $script:Valid.SourceFolder = $true
        $script:Settings.SourceFolder = $p
        $script:sourceFolder = $p
        $script:targetFolder = Join-Path $p 'StifleR\Extracted'
        Save-Settings
        Set-FieldState -Box $textSource -StatusLabel $labelSourceStatus -Ok $true -Message "OK - zips are downloaded to and read from here; extracted to StifleR\, 2PXE\, iPXEWS\, DeployR\ inside it"
    }
    else {
        $script:Valid.SourceFolder = $false
        Set-FieldState -Box $textSource -StatusLabel $labelSourceStatus -Ok $false -Message $(if ($p) { 'Folder not found' } else { 'Enter a folder' })
    }
    $setupStrip.Invalidate($true)
    Update-SetupTips
    if (Get-Command Update-Buttons -ErrorAction SilentlyContinue) { Update-Buttons }
    return $script:Valid.SourceFolder
}

function Update-BootFields {
    # Boot image ID (GUID), delay (0-3600 s), Generate.ps1 (must exist - only needed for DeployR updates)
    $id = $textBootImage.Text.Trim()
    $idOk = $id -match '^\{?[0-9A-Fa-f]{8}-([0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}\}?$'
    $delay = 0
    $delayOk = [int]::TryParse($textDelay.Text.Trim(), [ref]$delay) -and $delay -ge 0 -and $delay -le 3600
    $gen = Get-CleanPath $textGenerate.Text
    $textGenerate.Text = $gen
    $genOk = $gen -and (Test-Path -LiteralPath $gen -PathType Leaf)

    $script:Valid.BootImageId = $idOk
    $script:Valid.RegenerateDelaySeconds = $delayOk
    $script:Valid.GenerateScriptPath = [bool]$genOk
    if ($idOk) { $script:Settings.BootImageId = $id }
    if ($delayOk) { $script:Settings.RegenerateDelaySeconds = [string]$delay }
    if ($genOk) { $script:Settings.GenerateScriptPath = $gen }
    if ($idOk -or $delayOk -or $genOk) { Save-Settings }

    Set-FieldState -Box $textBootImage -StatusLabel $null -Ok $idOk -Message ''
    Set-FieldState -Box $textDelay -StatusLabel $null -Ok $delayOk -Message ''
    $textGenerate.Tag.Tag.Error = $false; $textGenerate.Tag.Invalidate()
    if (-not $id) { Set-FieldState -Box $textBootImage -StatusLabel $labelBootStatus -Ok $true -Info -Message 'ID of the boot image in DeployR - needed to regenerate it after a DeployR update' }
    elseif (-not $idOk) { Set-FieldState -Box $null -StatusLabel $labelBootStatus -Ok $false -Message 'Boot image ID must be a GUID' }
    elseif (-not $delayOk) { Set-FieldState -Box $null -StatusLabel $labelBootStatus -Ok $false -Message 'Delay must be 0-3600 seconds' }
    elseif (-not $genOk -and $script:Settings.TargetMode -ne 'Remote') { Set-FieldState -Box $null -StatusLabel $labelBootStatus -Ok $true -Info -Message 'Generate.ps1 not found - boot image regeneration will fail' }
    else { Set-FieldState -Box $null -StatusLabel $labelBootStatus -Ok $true -Message 'OK' }
    $setupStrip.Invalidate($true)
    Update-SetupTips
    return (($idOk -or -not $id) -and $delayOk)
}

$checkForce = New-ThemedCheck -Text 'Force - install even when the MSI is not newer' -X 28 -Y 146 -W 380

# Admin + DeployR.Utility status (right side of the options row)
$adminText = if ($script:IsAdmin) { "$Dot  Administrator" } else { "$Dot  Not administrator - Check only" }
$labelAdmin = New-ThemedLabel -Text $adminText -X 830 -Y 149 -W 242 -H 18 -Font $FontSmall -Color $(if ($script:IsAdmin) { $Theme.Ok } else { $Theme.Warn })
$labelAdmin.TextAlign = 'MiddleRight'
$labelAdmin.Anchor = $anchorTR
$form.Controls.Add($labelAdmin)

# --- Slim scrollbar (same as AppFetchR) ---
function Get-ScrollMetrics {
    param([System.Windows.Forms.DataGridView]$Grid, [int]$TrackHeight)
    $total = $Grid.RowCount
    if ($total -eq 0 -or $TrackHeight -le 0) { return $null }
    $visible = [Math]::Max(1, $Grid.DisplayedRowCount($false))
    if ($total -le $visible) { return $null }
    $max = $total - $visible
    $first = [Math]::Min([Math]::Max(0, $Grid.FirstDisplayedScrollingRowIndex), $max)
    $thumbH = [Math]::Max(28, [int]($TrackHeight * $visible / $total))
    $thumbY = [int](($TrackHeight - $thumbH) * $first / $max)
    return @{ Max = $max; ThumbH = $thumbH; ThumbY = $thumbY; Track = $TrackHeight }
}

function Set-GridFirstRow {
    param([System.Windows.Forms.DataGridView]$Grid, [int]$Index)
    if ($Grid.RowCount -eq 0) { return }
    $m = Get-ScrollMetrics -Grid $Grid -TrackHeight $Grid.Tag.Bar.Height
    $max = if ($m) { $m.Max } else { 0 }
    $Index = [Math]::Min([Math]::Max(0, $Index), $max)
    try { $Grid.FirstDisplayedScrollingRowIndex = $Index } catch {}
    $Grid.Tag.Bar.Invalidate()
}

function Add-SlimScrollBar {
    param([System.Windows.Forms.DataGridView]$Grid)
    $Grid.ScrollBars = 'None'
    $bar = New-Object System.Windows.Forms.Panel
    $bar.Dock = 'Right'
    $bar.Width = 12
    $bar.BackColor = $Theme.Panel
    $bar.Tag = @{ Grid = $Grid; Drag = $false; Offset = 0; Hover = $false }
    $Grid.Tag = @{ Bar = $bar }
    $Grid.Parent.Controls.Add($bar)
    $Grid.BringToFront()

    $bar.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $g.Clear($Theme.Panel)
        $m = Get-ScrollMetrics -Grid $s.Tag.Grid -TrackHeight $s.Height
        if (-not $m) { return }
        $g.SmoothingMode = 'AntiAlias'
        $color = if ($s.Tag.Drag -or $s.Tag.Hover) { $Theme.Muted } else { $Theme.Border }
        $rect = New-Object System.Drawing.RectangleF(4, ($m.ThumbY + 1), 6, ($m.ThumbH - 2))
        $path = New-RoundedPath -Rect $rect -Radius 3
        $brush = New-Object System.Drawing.SolidBrush($color)
        $g.FillPath($brush, $path)
        $brush.Dispose(); $path.Dispose()
    })
    $bar.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
    $bar.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Invalidate() })
    $bar.Add_MouseDown({
        param($s, $e)
        $m = Get-ScrollMetrics -Grid $s.Tag.Grid -TrackHeight $s.Height
        if (-not $m) { return }
        if ($e.Y -ge $m.ThumbY -and $e.Y -le ($m.ThumbY + $m.ThumbH)) {
            $s.Tag.Offset = $e.Y - $m.ThumbY
        }
        else {
            # Click on the track: jump there and keep dragging from the thumb centre
            $s.Tag.Offset = [int]($m.ThumbH / 2)
            $ratio = ($e.Y - $s.Tag.Offset) / [Math]::Max(1, ($m.Track - $m.ThumbH))
            Set-GridFirstRow -Grid $s.Tag.Grid -Index ([int][Math]::Round($ratio * $m.Max))
        }
        $s.Tag.Drag = $true
        $s.Invalidate()
    })
    $bar.Add_MouseMove({
        param($s, $e)
        if (-not $s.Tag.Drag) { return }
        $m = Get-ScrollMetrics -Grid $s.Tag.Grid -TrackHeight $s.Height
        if (-not $m) { return }
        $ratio = ($e.Y - $s.Tag.Offset) / [Math]::Max(1, ($m.Track - $m.ThumbH))
        Set-GridFirstRow -Grid $s.Tag.Grid -Index ([int][Math]::Round($ratio * $m.Max))
    })
    $bar.Add_MouseUp({ $this.Tag.Drag = $false; $this.Invalidate() })

    $Grid.Add_MouseWheel({
        param($s, $e)
        if ($e -is [System.Windows.Forms.HandledMouseEventArgs]) { $e.Handled = $true }
        $step = if ($e.Delta -gt 0) { -3 } else { 3 }
        Set-GridFirstRow -Grid $s -Index ($s.FirstDisplayedScrollingRowIndex + $step)
    })
    foreach ($evt in 'Scroll', 'RowsAdded', 'RowsRemoved', 'Resize', 'SelectionChanged') {
        $Grid."Add_$evt"({ $this.Tag.Bar.Invalidate() })
    }
    $bar.Add_Resize({ $this.Invalidate() })
}

# --- Products grid ---
$labelProducts = New-ThemedLabel -Text 'PRODUCTS' -X 28 -Y 186 -W 400
$form.Controls.Add($labelProducts)
$gridProducts = New-Object System.Windows.Forms.DataGridView
Set-GridTheme $gridProducts
$gridProducts.MultiSelect = $false
foreach ($c in @(@('Server', 14, 'SERVER'), @('Product', 16, 'PRODUCT'), @('Installed', 12, 'INSTALLED'), @('Latest', 15, 'LATEST RELEASE'),
        @('Package', 13, 'PACKAGE VERSION'), @('File', 24, 'PACKAGE FILE'), @('Status', 15, 'STATUS'))) {
    $col = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $col.Name = $c[0]; $col.HeaderText = $c[2]; $col.FillWeight = $c[1]
    $col.SortMode = 'NotSortable'      # rows are kept sorted by name (2PXE first); a header click must not reorder them
    [void]$gridProducts.Columns.Add($col)
}
$labelTarget = New-ThemedLabel -Text '' -X 440 -Y 186 -W 632 -H 22 -Font $FontSmall
$labelTarget.TextAlign = 'MiddleRight'
$labelTarget.Anchor = $anchorTR
$labelTarget.AutoEllipsis = $true
$form.Controls.Add($labelTarget)
$productsBox = New-RoundedContainer -Child $gridProducts -X 28 -Y 208 -W 1044 -H 400 -Anchor $anchorTLR
$form.Controls.Add($productsBox)
Add-SlimScrollBar $gridProducts

# --- 2.5.0: SERVERS / CLIENTS view switch and the clients grid ---
$script:View = 'Servers'
$script:Clients = @()

# Segmented switch SERVERS | CLIENTS in the header, left of Settings (same look as the buttons)
$viewSwitch = New-Object System.Windows.Forms.Panel
$viewSwitch.Location = New-Object System.Drawing.Point(560, 36)
$viewSwitch.Size = New-Object System.Drawing.Size(220, 34)
$viewSwitch.Anchor = $anchorTR
$viewSwitch.BackColor = $Theme.Bg
$viewSwitch.Cursor = [System.Windows.Forms.Cursors]::Hand
$viewSwitch.Tag = @{ Hover = $null; Items = @(@{ View = 'Servers'; Text = 'Servers' }, @{ View = 'Clients'; Text = 'StifleR clients' }) }
$viewSwitch.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    Invoke-RoundedFill -G $g -Control $s -Fill $Theme.Header -Border $Theme.Border -Radius 8
    $half = ($s.Width - 6) / 2
    for ($i = 0; $i -lt 2; $i++) {
        $it = $s.Tag.Items[$i]
        $rect = New-Object System.Drawing.RectangleF((3 + $i * $half), 3, ($half), ($s.Height - 7))
        $sel = $script:View -eq $it.View
        if ($sel -or ($s.Tag.Hover -eq $i -and $s.Enabled)) {
            $fill = if (-not $s.Enabled) { $Theme.Border } elseif ($sel) { $Theme.Accent } else { $Theme.Border }
            $path = New-RoundedPath -Rect $rect -Radius 6
            $brush = New-Object System.Drawing.SolidBrush($fill)
            $g.FillPath($brush, $path); $brush.Dispose(); $path.Dispose()
        }
        $fore = if (-not $s.Enabled) { $Theme.Muted } elseif ($sel) { [System.Drawing.Color]::White } else { $Theme.Text }
        $font = $FontNormal        # same font for both halves; the selected one is shown by colour only
        [System.Windows.Forms.TextRenderer]::DrawText($g, $it.Text, $font,
            (New-Object System.Drawing.Rectangle([int]$rect.X, [int]$rect.Y, [int]$rect.Width, [int]$rect.Height)), $fore,
            [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, EndEllipsis')
    }
})
$viewSwitch.Add_MouseMove({ param($s, $e) $h = [int]($e.X -ge ($s.Width / 2)); if ($s.Tag.Hover -ne $h) { $s.Tag.Hover = $h; $s.Invalidate() } })
$viewSwitch.Add_MouseLeave({ $this.Tag.Hover = $null; $this.Invalidate() })
$viewSwitch.Add_EnabledChanged({ $this.Invalidate() })
$viewSwitch.Add_MouseClick({
    param($s, $e)
    if ($script:Busy) { return }
    $v = $s.Tag.Items[[int]($e.X -ge ($s.Width / 2))].View
    if ($v -ne $script:View) { Set-View $v }
})
$form.Controls.Add($viewSwitch)

$gridClients = New-Object System.Windows.Forms.DataGridView
Set-GridTheme $gridClients
$gridClients.ReadOnly = $false
$gridClients.MultiSelect = $false
$selCol = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$selCol.Name = 'Sel'; $selCol.HeaderText = ''; $selCol.FillWeight = 5; $selCol.SortMode = 'NotSortable'; $selCol.ReadOnly = $true
[void]$gridClients.Columns.Add($selCol)
foreach ($c in @(@('Client', 22, 'CLIENT'), @('Installed', 13, 'INSTALLED'), @('Latest', 13, 'LATEST RELEASE'), @('Online', 9, 'ONLINE'),
        @('Seen', 15, 'LAST CONNECTED'), @('Status', 23, 'STATUS'))) {
    $col = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $col.Name = $c[0]; $col.HeaderText = $c[2]; $col.FillWeight = $c[1]; $col.ReadOnly = $true
    $col.SortMode = 'NotSortable'
    [void]$gridClients.Columns.Add($col)
}
$clientsBox = New-RoundedContainer -Child $gridClients -X 28 -Y 208 -W 1044 -H 400 -Anchor $anchorTLR
$clientsBox.Visible = $false
$form.Controls.Add($clientsBox)
Add-SlimScrollBar $gridClients
$gridClients.ReadOnly = $true

function Invoke-TickBox {
    <# Same rounded tick box as New-ThemedCheck, drawn into a grid cell. State: 0 off, 1 on, 2 some (header). #>
    param([System.Drawing.Graphics]$G, [System.Drawing.Rectangle]$Cell, [int]$State, [bool]$Enabled = $true)
    $size = 18
    $x = $Cell.X + [int](($Cell.Width - $size) / 2); $y = $Cell.Y + [int](($Cell.Height - $size) / 2)
    $G.SmoothingMode = 'AntiAlias'
    $path = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF($x, $y, $size, $size)) -Radius 5
    if ($State -gt 0) {
        $brush = New-Object System.Drawing.SolidBrush($(if ($Enabled) { $Theme.Accent } else { $Theme.Border }))
        $G.FillPath($brush, $path); $brush.Dispose()
        $pen = New-Object System.Drawing.Pen([System.Drawing.Color]::White, 2)
        $pen.StartCap = 'Round'; $pen.EndCap = 'Round'; $pen.LineJoin = 'Round'
        if ($State -eq 1) {
            $G.DrawLines($pen, [System.Drawing.PointF[]]@(
                (New-Object System.Drawing.PointF(($x + 4.5), ($y + 9.5))),
                (New-Object System.Drawing.PointF(($x + 7.8), ($y + 12.8))),
                (New-Object System.Drawing.PointF(($x + 13.5), ($y + 5.8)))))
        }
        else { $G.DrawLine($pen, ($x + 5), ($y + 9), ($x + 13), ($y + 9)) }
        $pen.Dispose()
    }
    else {
        $brush = New-Object System.Drawing.SolidBrush($Theme.Panel)
        $G.FillPath($brush, $path); $brush.Dispose()
        $pen = New-Object System.Drawing.Pen($Theme.Border, 1.5)
        $G.DrawPath($pen, $path); $pen.Dispose()
    }
    $path.Dispose()
}

$gridClients.Add_CellPainting({
    param($s, $e)
    if ($e.ColumnIndex -ne 0) { return }
    $e.PaintBackground($e.CellBounds, ($e.RowIndex -ge 0))
    if ($e.RowIndex -lt 0) {
        if ($script:Clients.Count) {
            $n = @($script:Clients | Where-Object Selected).Count
            Invoke-TickBox -G $e.Graphics -Cell $e.CellBounds -State $(if ($n -eq 0) { 0 } elseif ($n -eq $script:Clients.Count) { 1 } else { 2 }) -Enabled (-not $script:Busy)
        }
    }
    else {
        $c = $script:ClientByRow[$e.RowIndex]
        if ($c) { Invoke-TickBox -G $e.Graphics -Cell $e.CellBounds -State ([int][bool]$c.Selected) -Enabled (-not $script:Busy) }
    }
    $e.Handled = $true
})
$gridClients.Add_CellMouseClick({
    param($s, $e)
    if ($script:Busy -or $e.ColumnIndex -ne 0) { return }
    if ($e.RowIndex -lt 0) {
        # header box: all on, or all off when everything is already on
        $all = @($script:Clients | Where-Object Selected).Count -eq $script:Clients.Count
        foreach ($c in $script:Clients) { $c.Selected = -not $all }
    }
    else {
        $c = $script:ClientByRow[$e.RowIndex]
        if ($c) { $c.Selected = -not $c.Selected }
    }
    $s.Invalidate()
    Update-Buttons
})
$script:ClientByRow = @{}

# Selection shortcuts (clients view only)
$linkSelOutdated = New-ThemedLabel -Text 'Select outdated + online' -X 720 -Y 188 -W 190 -H 18 -Font $FontSmall -Color $Theme.Accent
$linkSelOutdated.TextAlign = 'MiddleRight'; $linkSelOutdated.Anchor = $anchorTR; $linkSelOutdated.Cursor = [System.Windows.Forms.Cursors]::Hand
$linkSelNone = New-ThemedLabel -Text 'Clear selection' -X 922 -Y 188 -W 150 -H 18 -Font $FontSmall -Color $Theme.Accent
$linkSelNone.TextAlign = 'MiddleRight'; $linkSelNone.Anchor = $anchorTR; $linkSelNone.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.AddRange(@($linkSelOutdated, $linkSelNone))
$linkSelOutdated.Visible = $false; $linkSelNone.Visible = $false
$linkSelOutdated.Add_Click({ if (-not $script:Busy) { foreach ($c in $script:Clients) { $c.Selected = ($c.State -eq 'Outdated' -and $c.Online) }; Show-Clients } })
$linkSelNone.Add_Click({ if (-not $script:Busy) { foreach ($c in $script:Clients) { $c.Selected = $false }; Show-Clients } })

function Set-View {
    param([string]$View)
    $script:View = $View
    $isClients = $View -eq 'Clients'
    $productsBox.Visible = -not $isClients
    $clientsBox.Visible = $isClients
    $labelTarget.Visible = -not $isClients
    $linkSelOutdated.Visible = $isClients -and $script:Clients.Count -gt 0
    $linkSelNone.Visible = $linkSelOutdated.Visible
    $checkForce.Visible = $true
    $labelProducts.Text = if ($isClients) { 'STIFLER CLIENTS' } else { 'PRODUCTS' }
    $viewSwitch.Invalidate()
    if ($isClients -and -not $script:Clients.Count) { Set-Status 'Check for updates reads the StifleR clients from the StifleR API.' $Theme.Muted }
    Update-Buttons
}

function Get-StatusColor {
    param([string]$Status)
    switch ($Status) {
        'Update' { $Theme.Accent }
        'Installing' { $Theme.Accent }
        'Done' { $Theme.Ok }
        'Up to date' { $Theme.Ok }
        'Failed' { $Theme.Err }
        'Restart needed' { $Theme.Warn }
        'No package' { $Theme.Warn }
        'Older than 4.0' { $Theme.Warn }
        'Unknown version' { $Theme.Warn }
        'New release' { $Theme.Accent }
        'Downloading' { $Theme.Accent }
        'Downloaded' { $Theme.Ok }
        'In Downloads' { $Theme.Ok }
        'New channel' { $Theme.Warn }
        'No channel' { $Theme.Warn }
        'Check failed' { $Theme.Err }
        'Wrong package' { $Theme.Err }
        default { $Theme.Muted }      # Not installed / Skipped / Pending
    }
}
$gridProducts.Add_CellPainting({
    param($s, $e)
    if ($e.RowIndex -lt 0 -or $s.Columns[$e.ColumnIndex].Name -ne 'Status') { return }
    $e.PaintBackground($e.CellBounds, $true)
    $text = [string]$e.Value
    if ($text) {
        $g = $e.Graphics
        $g.SmoothingMode = 'AntiAlias'
        $color = Get-StatusColor $text
        $tw = [System.Windows.Forms.TextRenderer]::MeasureText($text, $FontSmall).Width + 16
        $h = 20
        $rect = New-Object System.Drawing.RectangleF(($e.CellBounds.X + 6), ($e.CellBounds.Y + ($e.CellBounds.Height - $h) / 2), $tw, $h)
        $path = New-RoundedPath -Rect $rect -Radius 10
        $b = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(45, $color))
        $g.FillPath($b, $path); $b.Dispose(); $path.Dispose()
        [System.Windows.Forms.TextRenderer]::DrawText($g, $text, $FontSmall, [System.Drawing.Rectangle]::Round($rect), $color,
            [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine')
    }
    $e.Handled = $true
})

# --- Action bar ---
$labelStatus = New-ThemedLabel -Text 'Check for updates compares the installed versions with releases.2pintsoftware.com.' -X 28 -Y 620 -W 862 -H 34 -Font $FontNormal -Color $Theme.Muted
$labelStatus.TextAlign = 'MiddleLeft'
$labelStatus.Anchor = $anchorTLR
$labelStatus.AutoEllipsis = $true
$form.Controls.Add($labelStatus)
$statusTip = New-Object System.Windows.Forms.ToolTip
# 2.3.0: one button - downloads what Check found, prepares the packages (extract / copy + MSI check) and installs
$buttonInstall = New-ThemedButton -Text 'Update' -X 902 -Y 620 -W 170 -Primary
$buttonInstall.Anchor = $anchorTR
$buttonInstall.Enabled = $false
$form.Controls.Add($buttonInstall)

# --- Activity log ---
$gridLog = New-Object System.Windows.Forms.DataGridView
Set-GridTheme $gridLog
$gridLog.ColumnHeadersVisible = $false
$gridLog.CellBorderStyle = 'None'
$gridLog.RowTemplate.Height = 20
$gridLog.DefaultCellStyle.WrapMode = [System.Windows.Forms.DataGridViewTriState]::True   # 1.3.1: long lines wrap instead of "..."
$gridLog.AutoSizeRowsMode = 'DisplayedCells'
$gridLog.ClipboardCopyMode = 'EnableWithoutHeaderText'
$gridLog.DefaultCellStyle.Font = New-Object System.Drawing.Font('Consolas', 9)
$gridLog.DefaultCellStyle.ForeColor = $Theme.Muted
$gridLog.AlternatingRowsDefaultCellStyle.BackColor = $Theme.Panel
$logCol = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$logCol.Name = 'Line'
[void]$gridLog.Columns.Add($logCol)
$form.Controls.Add((New-ThemedLabel -Text 'ACTIVITY LOG  (Ctrl+C copies selected lines)' -X 28 -Y 668 -W 500))
$form.Controls.Add((New-RoundedContainer -Child $gridLog -X 28 -Y 690 -W 1044 -H 192 -Anchor $anchorAll))
Add-SlimScrollBar $gridLog

function Invoke-NonBlocking {
    <#
      1.3.1: runs a network call (Test-WSMan, New-PSSession, Copy-Item -ToSession) in a thread job, so the window
      keeps responding, and gives up after $TimeoutSec. WinRM calls to a host that does not answer (e.g. a
      computer outside the domain without TrustedHosts) could otherwise freeze UpdateR for minutes.
    #>
    param([scriptblock]$ScriptBlock, [object[]]$ArgumentList = @(), [int]$TimeoutSec = 30, [string]$What = 'operation')
    $job = if ($script:HasThreadJob) { Start-ThreadJob -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList }
           else { Start-Job -ScriptBlock $ScriptBlock -ArgumentList $ArgumentList }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        while ($job.State -in 'NotStarted', 'Running') {
            if ($sw.Elapsed.TotalSeconds -gt $TimeoutSec) {
                Stop-Job -Job $job -ErrorAction SilentlyContinue
                throw "$What timed out after $TimeoutSec s (no answer)."
            }
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 100
        }
        if ($job.State -eq 'Failed') {
            $reason = $job.ChildJobs[0].JobStateInfo.Reason
            throw $(if ($reason) { $reason.Message } else { "$What failed." })
        }
        $out = Receive-Job -Job $job -ErrorAction SilentlyContinue -ErrorVariable jobErr
        if ($jobErr) { throw $jobErr[0].Exception.Message }
        return $out
    }
    finally { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue }
}

function Write-Log {
    <# Levels: Info (grey), Success (green), Warn (amber), Error (red). Also written to the console. #>
    param([string]$Message, [ValidateSet('Info', 'Success', 'Warn', 'Error')][string]$Level = 'Info')
    $i = $gridLog.Rows.Add("[$(Get-Date -Format 'HH:mm:ss')] $Message")
    $gridLog.Rows[$i].DefaultCellStyle.ForeColor = switch ($Level) {
        'Success' { $Theme.Ok } 'Warn' { $Theme.Warn } 'Error' { $Theme.Err } default { $Theme.Muted }
    }
    Set-GridFirstRow -Grid $gridLog -Index $gridLog.RowCount
    $consoleColor = switch ($Level) { 'Success' { 'Green' } 'Warn' { 'Yellow' } 'Error' { 'Red' } default { 'Gray' } }
    Write-Host $Message -ForegroundColor $consoleColor
    [System.Windows.Forms.Application]::DoEvents()
}

function Set-Status {
    param([string]$Text, $Color = $Theme.Muted)
    $labelStatus.Text = $Text
    $labelStatus.ForeColor = $Color
    $statusTip.SetToolTip($labelStatus, $Text)
    [System.Windows.Forms.Application]::DoEvents()
}

function Write-PendingErrors {
    # Non-terminating errors of the ported file operations (the original only showed them in the console)
    if ($Error.Count -gt 0) {
        foreach ($err in @($Error)[($Error.Count - 1)..0]) { Write-Log "  $($err.Exception.Message)" Warn }
        $Error.Clear()
    }
}

function Wait-ProcessWithUi {
    # Replaces Start-Process -Wait so the window keeps responding; returns the exit code
    param([System.Diagnostics.Process]$Process)
    while (-not $Process.HasExited) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
    }
    $Process.WaitForExit()
    return $Process.ExitCode
}

# ---------------------------------------------------------------------------
# Functions ported from Update-2PintStifleRFromZip.ps1 (logic unchanged, Write-Host -> Write-Log)
# ---------------------------------------------------------------------------

# Reads ProductVersion from the MSI Property table via the Windows Installer COM object.
function Get-MsiProductVersion
{
    param([string]$Path)
    $Installer = $null; $Database = $null; $View = $null; $Record = $null
    try {
        $Installer = New-Object -ComObject WindowsInstaller.Installer
        $Database = $Installer.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $Installer, @($Path, 0))
        $View = $Database.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $Database, @("SELECT Value FROM Property WHERE Property = 'ProductVersion'"))
        $View.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $View, $null) | Out-Null
        $Record = $View.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $View, $null)
        $Version = $Record.GetType().InvokeMember('StringData', 'GetProperty', $null, $Record, 1)
        $View.GetType().InvokeMember('Close', 'InvokeMethod', $null, $View, $null) | Out-Null
        return $Version
    }
    finally {
        foreach ($ComObject in @($Record, $View, $Database, $Installer)) {
            if ($null -ne $ComObject) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($ComObject) }
        }
        [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    }
}

# Parses a version string into a 4-part [version]. Returns $null if unparseable.
function ConvertTo-NormalizedVersion
{
    param([string]$Text)
    try {
        $v = [version]$Text
        return [version]::new($v.Major, $v.Minor, [Math]::Max($v.Build, 0), [Math]::Max($v.Revision, 0))
    }
    catch { return $null }
}

# Same lookup as Test-InstallNeeded, only for showing the installed version in the grid
function Get-InstalledVersionText
{
    param([string]$Title, $InstalledApps)
    $Matched = @($InstalledApps | Where-Object { $_.DisplayName -eq $Title })
    if ($Matched.Count -eq 0) { $Matched = @($InstalledApps | Where-Object { $_.DisplayName -like "*$Title*" }) }
    $v = $Matched | ForEach-Object { ConvertTo-NormalizedVersion $_.DisplayVersion } |
        Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1
    if ($v) { return [string]$v }
    $raw = $Matched | Select-Object -First 1
    if ($raw) { return [string]$raw.DisplayVersion }
    return '-'
}

# ---------------------------------------------------------------------------
# UpgradeCode check (0.4.0)
#   msiexec /i only upgrades a product in place when the new MSI has the same UpgradeCode as the
#   installed one. A different UpgradeCode means it is another product (wrong MSI picked by name,
#   or a product that needs a manual migration), so the update is blocked.
# ---------------------------------------------------------------------------
function Get-MsiProperty
{
    param([string]$Path, [string]$Name)
    $Installer = $null; $Database = $null; $View = $null; $Record = $null
    try {
        $Installer = New-Object -ComObject WindowsInstaller.Installer
        $Database = $Installer.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $Installer, @($Path, 0))
        $View = $Database.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $Database, @("SELECT Value FROM Property WHERE Property = '$Name'"))
        $View.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $View, $null) | Out-Null
        $Record = $View.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $View, $null)
        $Value = if ($Record) { $Record.GetType().InvokeMember('StringData', 'GetProperty', $null, $Record, 1) } else { $null }
        $View.GetType().InvokeMember('Close', 'InvokeMethod', $null, $View, $null) | Out-Null
        return $Value
    }
    finally {
        foreach ($ComObject in @($Record, $View, $Database, $Installer)) {
            if ($null -ne $ComObject) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($ComObject) }
        }
        [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    }
}

function ConvertTo-PackedGuid {
    # {12345678-ABCD-...} -> Windows Installer registry format (reversed parts)
    param([string]$Guid)
    $g = $Guid.Trim('{}').Replace('-', '').ToUpperInvariant()
    if ($g.Length -ne 32) { return $null }
    $rev = { param($t) -join ($t.ToCharArray()[($t.Length - 1)..0]) }
    $p = (& $rev $g.Substring(0, 8)) + (& $rev $g.Substring(8, 4)) + (& $rev $g.Substring(12, 4))
    for ($i = 16; $i -lt 32; $i += 2) { $p += $g[$i + 1]; $p += $g[$i] }
    return $p
}

function ConvertFrom-PackedGuid {
    param([string]$Packed)
    if ($Packed.Length -ne 32) { return $null }
    $rev = { param($t) -join ($t.ToCharArray()[($t.Length - 1)..0]) }
    $g = (& $rev $Packed.Substring(0, 8)) + (& $rev $Packed.Substring(8, 4)) + (& $rev $Packed.Substring(12, 4))
    for ($i = 16; $i -lt 32; $i += 2) { $g += $Packed[$i + 1]; $g += $Packed[$i] }
    return '{' + $g.Substring(0, 8) + '-' + $g.Substring(8, 4) + '-' + $g.Substring(12, 4) + '-' + $g.Substring(16, 4) + '-' + $g.Substring(20, 12) + '}'
}

function Get-UpgradeCodeMap {
    # Packed ProductCode -> UpgradeCode, from HKLM\SOFTWARE\Classes\Installer\UpgradeCodes (per-machine installs)
    $map = @{}
    $root = 'HKLM:\SOFTWARE\Classes\Installer\UpgradeCodes'
    if (Test-Path -Path $root) {
        foreach ($k in Get-ChildItem -Path $root -ErrorAction SilentlyContinue) {
            $uc = ConvertFrom-PackedGuid $k.PSChildName
            foreach ($valueName in $k.GetValueNames()) { if ($valueName) { $map[$valueName] = $uc } }
        }
    }
    return $map
}

function Test-ProductUpgradeCode {
    <#
      Compares the UpgradeCode of $Product.Msi with the UpgradeCode(s) of the installed product.
      Match      -> $true, status stays 'Update'
      Mismatch   -> $false, status 'Wrong package' (blocked, also with Force)
      Unknown    -> $null, status stays 'Update' with a warning (like the original: a check that can't
                    run does not block the update)
    #>
    param($Product)
    if (-not $Product.Msi) { return $null }
    if (-not $script:UpgradeCodeMap) { $script:UpgradeCodeMap = Get-UpgradeCodeMap }
    try { $msiUc = Get-MsiProperty -Path $Product.Msi.FullName -Name 'UpgradeCode' } catch { $msiUc = $null }

    $matched = @($Product.InstalledApps | Where-Object { $_.DisplayName -eq $Product.Title })
    if ($matched.Count -eq 0) { $matched = @($Product.InstalledApps | Where-Object { $_.DisplayName -like "*$($Product.Title)*" }) }
    if ($matched.Count -eq 0) { $matched = @($Product.InstalledApps) }
    $installedUc = @($matched | ForEach-Object {
        if ($_.ProductCode -match '^\{[0-9A-Fa-f\-]{36}\}$') { $script:UpgradeCodeMap[(ConvertTo-PackedGuid $_.ProductCode)] }
    } | Where-Object { $_ } | Select-Object -Unique)

    if (-not $msiUc -or $installedUc.Count -eq 0) {
        Write-Log "$($Product.Name): UpgradeCode could not be compared (MSI: '$msiUc', installed: '$($installedUc -join ', ')'). Not blocked." Warn
        return $null
    }
    if ($installedUc -contains $msiUc) {
        Write-Log "$($Product.Name): UpgradeCode $msiUc matches the installed product." Success
        return $true
    }
    $note = "MSI UpgradeCode $msiUc does not match the installed product ($($installedUc -join ', ')). Not an in-place upgrade - blocked."
    Write-Log "$($Product.Name): $note" Error
    Set-ProductStatus $Product 'Wrong package' $note
    return $false
}

# Returns $true when the MSI should be installed: its ProductVersion is newer than the installed DisplayVersion.
# If either version cannot be determined it returns $true, so a parsing problem never blocks an update.
function Test-InstallNeeded
{
    param(
        [string]$Title,
        $Msi,
        $InstalledApps
    )

    if (-not $Msi) {
        Write-Log "No $Title MSI found in the extracted files. Skipping update." Warn
        return $false
    }

    $Matched = @($InstalledApps | Where-Object { $_.DisplayName -eq $Title })
    if ($Matched.Count -eq 0) { $Matched = @($InstalledApps | Where-Object { $_.DisplayName -like "*$Title*" }) }
    $InstalledVersion = $Matched | ForEach-Object { ConvertTo-NormalizedVersion $_.DisplayVersion } |
        Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1

    try { $MsiVersion = ConvertTo-NormalizedVersion (Get-MsiProductVersion -Path $Msi.FullName) }
    catch { $MsiVersion = $null }

    if (-not $MsiVersion -or -not $InstalledVersion) {
        Write-Log "Could not compare versions for $Title (MSI: '$MsiVersion', installed: '$InstalledVersion'). Installing anyway." Warn
        return $true
    }
    if ($script:Force) {
        Write-Log "$Title installed $InstalledVersion, MSI $MsiVersion. -Force specified, installing."
        return $true
    }
    if ($MsiVersion -gt $InstalledVersion) {
        Write-Log "$Title installed $InstalledVersion, MSI $MsiVersion is newer. Updating."
        return $true
    }
    Write-Log "$Title installed $InstalledVersion, MSI $MsiVersion is not newer. Skipping update." Warn
    return $false
}

# ---------------------------------------------------------------------------
# DeployR.Utility runs only in a separate pwsh process (0.5.4)
#   The child imports the module, runs Connect-DeployR (token in $env:DeployRToken of the child) and then either
#   reads the content items (Connect test) or starts Generate.ps1 as its own child, which inherits the token -
#   the same chain as the original script. When the child exits, no DeployR file stays locked by UpdateR.
#   The passcode is handed over in an environment variable of the child only (not on the command line).
# ---------------------------------------------------------------------------
$DeployRChildScript = @'
$ErrorActionPreference = 'Stop'
$result = $env:UPDATER_RESULT
try {
    Import-Module -Name $env:UPDATER_MODULE -Force -DisableNameChecking
    Connect-DeployR -Passcode $env:UPDATER_PASSCODE | Out-Null
    $env:UPDATER_PASSCODE = $null
    if ($env:UPDATER_MODE -eq 'Test') {
        $n = @(Get-DeployRContentItem).Count
        Set-Content -LiteralPath $result -Value "OK|$n"
        exit 0
    }
    $gen = $env:UPDATER_GENERATE
    Set-Location -LiteralPath (Split-Path -Path $gen -Parent)
    & (Join-Path $PSHOME 'pwsh.exe') -NoProfile -File $gen -Id $env:UPDATER_BOOTIMAGE -Regenerate
    $code = $LASTEXITCODE
    Set-Content -LiteralPath $result -Value "EXIT|$code"
    exit $code
}
catch {
    Set-Content -LiteralPath $result -Value "ERROR|$($_.Exception.Message)"
    exit 1
}
'@

function Invoke-DeployRChild {
    <# Mode 'Test' (Connect check) or 'Regenerate'. Returns @{ Ok; Items; Message } #>
    param([ValidateSet('Test', 'Regenerate')][string]$Mode, [string]$Passcode, [string]$BootImageId, [string]$GenerateScriptPath)
    if (-not ($script:Valid.Module -and $script:DeployRModuleFile)) { throw 'DeployR.Utility module not set up (Settings).' }
    $resultFile = Join-Path $env:TEMP ("UpdateR-" + [guid]::NewGuid().ToString() + '.txt')
    $psi = [System.Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh.exe'))
    foreach ($a in @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand',
            [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($DeployRChildScript)))) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false          # shares this console: Generate.ps1 output is shown there, as before
    $psi.Environment['UPDATER_MODE'] = $Mode
    $psi.Environment['UPDATER_MODULE'] = $script:DeployRModuleFile
    $psi.Environment['UPDATER_PASSCODE'] = $Passcode
    $psi.Environment['UPDATER_RESULT'] = $resultFile
    $psi.Environment['UPDATER_GENERATE'] = $GenerateScriptPath
    $psi.Environment['UPDATER_BOOTIMAGE'] = $BootImageId
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $exitCode = Wait-ProcessWithUi $proc
        $line = if (Test-Path -LiteralPath $resultFile) { (Get-Content -LiteralPath $resultFile -Raw).Trim() } else { '' }
    }
    finally { Remove-Item -LiteralPath $resultFile -Force -ErrorAction SilentlyContinue }
    $kind, $value = $line -split '\|', 2
    switch ($kind) {
        'OK' { return @{ Ok = $true; Items = [int]$value; Message = '' } }
        'EXIT' { return @{ Ok = ([int]$value -eq 0); Items = 0; Message = "Generate.ps1 exited with code $value" } }
        'ERROR' { return @{ Ok = $false; Items = 0; Message = $value } }
        default { return @{ Ok = $false; Items = 0; Message = "DeployR helper process exited with code $exitCode and no result" } }
    }
}

# Where the passcode for boot image regeneration comes from:
#   1. the passcode typed in the Install dialog (kept in memory for that run only, never saved)
#   2. fallback from the original script: registry ClientPasscode, then D:\DeployRPasscode.txt
# Returns @{ Passcode; Source } - Passcode is $null when nothing was found.
function Get-DeployRPasscode
{
    param([string]$Override = $script:RunPasscode)    # typed in the Install dialog, only for that run
    if (-not [string]::IsNullOrWhiteSpace($Override)) {
        return @{ Passcode = $Override; Source = 'Install dialog' }
    }
    $RegPath = 'HKLM:\SOFTWARE\2Pint Software\DeployR\GeneralSettings'
    if (Test-Path -Path $RegPath) {
        $Passcode = (Get-Item -Path $RegPath).GetValue('ClientPasscode')
        if (-not [string]::IsNullOrWhiteSpace($Passcode)) { return @{ Passcode = $Passcode; Source = 'registry (ClientPasscode)' } }
    }
    elseif (Test-Path -Path 'D:\DeployRPasscode.txt') {
        $Passcode = (Get-Content -Path 'D:\DeployRPasscode.txt' -Raw).Trim()
        if (-not [string]::IsNullOrWhiteSpace($Passcode)) { return @{ Passcode = $Passcode; Source = 'D:\DeployRPasscode.txt' } }
    }
    return @{ Passcode = $null; Source = $null }
}

# Regenerates a DeployR boot image (Generate.ps1 -Id <id> -Regenerate) - in the separate DeployR process (0.5.4)
function Invoke-BootImageRegeneration
{
    param(
        [string]$BootImageId,
        [string]$GenerateScriptPath
    )
    try {
        if (-not (Test-Path -Path $GenerateScriptPath -PathType Leaf)) { throw "Generate.ps1 not found: $GenerateScriptPath" }
        $pass = Get-DeployRPasscode
        if (-not $pass.Passcode) {
            throw 'No DeployR passcode: enter it in the Install dialog (registry ClientPasscode and D:\DeployRPasscode.txt were not found either).'
        }
        Write-Log "Using the DeployR passcode from the $($pass.Source)."
        Write-Log "Connecting to DeployR and regenerating boot image $BootImageId... (Generate.ps1 output is shown in the console window)"
        Set-Status "Regenerating boot image $BootImageId..." $Theme.Accent
        $r = Invoke-DeployRChild -Mode Regenerate -Passcode $pass.Passcode -BootImageId $BootImageId -GenerateScriptPath $GenerateScriptPath
        if (-not $r.Ok) { throw $r.Message }
        Write-Log "Boot image $BootImageId regenerated." Success
        return $true
    }
    catch {
        Write-Log "Boot image regeneration failed: $($_.Exception.Message)" Error
        return $false
    }
}

function Get-InstalledApps
{
    if (![Environment]::Is64BitProcess) {
        $regpath = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    }
    else {
        $regpath = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKLM:\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
    }

    $allApps = Get-ItemProperty -Path $regpath -ErrorAction SilentlyContinue |
    Where-Object {
        $_.PSObject.Properties['DisplayName'] -and
        $_.PSObject.Properties['UninstallString'] -and
        $_.DisplayName -and
        $_.UninstallString
    } |
    Select-Object DisplayName, Publisher, InstallDate, DisplayVersion, UninstallString, InstallLocation, @{ Name = 'ProductCode'; Expression = { $_.PSChildName } }

    $filteredApps = $allApps | Where-Object { $_.InstallDate -and $_.InstallDate -ne '' } |
    Group-Object -Property DisplayName |
    ForEach-Object {
        $_.Group | Sort-Object -Property InstallDate -Descending | Select-Object -First 1
    }

    return $filteredApps | Sort-Object DisplayName
}

# ---------------------------------------------------------------------------
# State and grid helpers
# ---------------------------------------------------------------------------
$script:Busy = $false
$script:Force = $false
$script:Products = @()
$script:Mode = ''                 # 'Check' or 'Analyze' - what the products grid currently shows
$script:LatestText = @{}          # product name -> "version (channel)" from the last Check for updates
$script:DownloadTargets = @{}     # 'stifler' / '2pxe' / 'deployr' -> release entry to download

function Set-ProductStatus {
    param($Product, [string]$Status, [string]$Note = '')
    $Product.Status = $Status
    $Product.Note = $Note
    $row = $gridProducts.Rows[$Product.RowIndex]
    $row.Cells['Status'].Value = $Status
    $row.Cells['Status'].ToolTipText = $Note
    $gridProducts.InvalidateRow($Product.RowIndex)
    [System.Windows.Forms.Application]::DoEvents()
}

function Add-ProductRow {
    param($Product)
    $lk = "$($Product.Server)|$($Product.Name)"      # per server: servers can be on different channels
    $latest = if ($script:LatestText.ContainsKey($lk)) { $script:LatestText[$lk] } else { '-' }
    $server = if ($Product.Server) { $Product.Server } else { 'this computer' }
    $Product.RowIndex = $gridProducts.Rows.Add($server, $Product.Name, $Product.InstalledVersion, $latest, $Product.MsiVersion, $Product.FileName, $Product.Status)
    $script:Products += $Product
}

function Sort-ProductRows {
    <# Display order: by name, 2PXE first (digits before letters). Install order is separate (DeployR always last). #>
    # 1.2.0: products that are not installed on a computer are not listed (they stay in the log only)
    $sorted = @($script:Products | Where-Object { $_.Status -ne 'Not installed' } | Sort-Object { $_.Server }, { $_.Name })
    foreach ($srv in @($script:Products | ForEach-Object { $_.Server } | Select-Object -Unique)) {
        if (-not @($sorted | Where-Object { $_.Server -eq $srv }).Count) {
            Write-Log "$(if ($srv) { "[$srv] " } else { '' })No 2Pint product to update is installed here." Warn
        }
    }
    $gridProducts.Rows.Clear()
    $script:Products = @()
    foreach ($p in $sorted) {
        Add-ProductRow $p
        if ($p.Note) { $gridProducts.Rows[$p.RowIndex].Cells['Status'].ToolTipText = $p.Note }
    }
}

function New-Product {
    param([string]$Name, [string]$Kind, [string]$Title)
    return @{
        Name = $Name; Kind = $Kind; Title = $Title; Installed = $false; InstalledApps = @()
        InstalledVersion = '-'; Msi = $null; MsiVersion = '-'; FileName = '-'
        Status = 'Pending'; Service = $null; LogFile = $null; RowIndex = -1; Note = ''
        ZipPath = $null; ExtractFolder = $null      # what was used - removed after a successful install (0.6.0)
        Server = ''; Remote = $null                 # remote mode (1.0.0): server name and the engine's record
    }
}

function Set-ProductMsi {
    param($Product, $Msi)
    $Product.Msi = $Msi
    if ($Msi) {
        $Product.FileName = $Msi.Name
        try { $v = Get-MsiProductVersion -Path $Msi.FullName; $Product.MsiVersion = if ($v) { [string]$v } else { '?' } }
        catch { $Product.MsiVersion = '?' }
    }
}

function Update-Buttons {
    $buttonCheck.Enabled = -not $script:Busy
    if ($script:View -eq 'Clients') {
        $n = @($script:Clients | Where-Object Selected).Count
        $buttonInstall.Text = if (-not $script:Clients.Count) { 'Update clients' } elseif ($n) { "Update $n client$(if ($n -ne 1) { 's' })" } else { 'Nothing selected' }
        $buttonInstall.Enabled = (-not $script:Busy) -and $n -gt 0 -and $script:Valid.SourceFolder
        $gridClients.Invalidate()
        foreach ($c in @($checkForce, $buttonSetup, $setupStrip, $viewSwitch, $linkSelOutdated, $linkSelNone)) { $c.Enabled = -not $script:Busy }
        $buttonInstall.Invalidate()
        return
    }
    $canInstall = $script:IsAdmin -or $script:RemoteServers.Count
    $pending = @($script:Products | Where-Object { $_.Status -eq 'Update' }).Count
    $found = @($script:Products | Where-Object { $_.Status -in 'New release', 'Downloaded', 'In Downloads', 'Failed' }).Count
    $plural = { param($n) "$n update$(if ($n -ne 1) { 's' })" }
    switch ($script:Mode) {
        'Analyze' { $n = $pending; $buttonInstall.Text = if ($n) { "Install $(& $plural $n)" } else { 'Nothing to install' } }
        'Check' { $n = $found; $buttonInstall.Text = if ($n) { "Update $(& $plural $n)" } else { 'Up to date' } }
        default { $n = 1; $buttonInstall.Text = 'Install from folder' }    # no check yet: zips already in the download folder
    }
    $buttonInstall.Enabled = (-not $script:Busy) -and $canInstall -and $script:Valid.SourceFolder -and $n -gt 0
    foreach ($c in @($checkForce, $buttonSetup, $setupStrip, $textServers.Tag, $buttonDiscover, $buttonCredentials, $buttonTestAccess,
            $textApi.Tag, $checkAutoDiscover, $radioLocal, $radioRemote, $radioApi, $radioManual, $buttonSettingsDone, $textModule.Tag, $buttonModuleBrowse, $textSource.Tag, $buttonSourceBrowse, $textBootImage.Tag, $textDelay.Tag,
            $textGenerate.Tag, $buttonGenerateBrowse, $textClientSuffix.Tag, $textClientParallel.Tag, $viewSwitch)) { $c.Enabled = -not $script:Busy }
    $buttonInstall.Invalidate()
    $setupStrip.Invalidate($true)
    Update-SetupTips
}

function Test-DeployRPasscode {
    <#
      2.1.0: checks the passcode the way regeneration will use it (connect + read content items, in the separate
      DeployR process). Empty passcode = ClientPasscode from the registry of the DeployR server. Returns @{ Ok; Message }.
    #>
    param([string]$Passcode, [bool]$IsRemote)
    if ($IsRemote) {
        $ok = @(); $err = @()
        foreach ($server in $script:RemoteServers) {
            try {
                $r = Invoke-RemoteEngine -Server $server -Mode 'ConnectTest' -Data @{ Passcode = $Passcode; ChildScript = $DeployRChildScript }
                if ($null -eq $r.Ok) { continue }      # no DeployR on this server
                if ($r.Ok) { $ok += "$server ($($r.Items) items)" } else { $err += "${server}: $($r.Message)" }
            }
            catch { $err += "${server}: $($_.Exception.Message)" }
        }
        if ($err.Count) { return @{ Ok = $false; Message = ($err -join '; ') } }
        if (-not $ok.Count) { return @{ Ok = $false; Message = 'No DeployR found on the servers' } }
        return @{ Ok = $true; Message = "Passcode OK - $($ok -join ', ')" }
    }
    if (-not $script:Valid.Module) { return @{ Ok = $false; Message = 'DeployR.Utility not found on this computer - set it in Settings' } }
    $pass = Get-DeployRPasscode -Override $Passcode
    if (-not $pass.Passcode) { return @{ Ok = $false; Message = 'Enter the passcode (none found in the DeployR registry)' } }
    try {
        $r = Invoke-DeployRChild -Mode Test -Passcode $pass.Passcode
        if (-not $r.Ok) { return @{ Ok = $false; Message = [string]$r.Message } }
        return @{ Ok = $true; Message = "Passcode OK ($($pass.Source)) - $($r.Items) content item(s)" }
    }
    catch { return @{ Ok = $false; Message = $_.Exception.Message } }
}

function Show-InstallDialog {
    <#
      2.1.0: confirmation before Install. With a DeployR update in the list it also asks for what the boot image
      regeneration needs: regenerate yes/no, passcode (kept only for this run), boot image ID, delay.
      The passcode is checked before the install starts, so a wrong passcode does not surface only after the update.
      Returns $null (cancelled) or @{ SkipRegen; Passcode; BootImageId; Delay }.
    #>
    param($Todo, [bool]$IsRemote)
    $hasDeployR = @($Todo | Where-Object { $_.Kind -eq 'DeployR' }).Count -gt 0
    $W = 620
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = $AppTitle
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.ShowInTaskbar = $false
    $dlg.BackColor = $Theme.Bg
    $dlg.Font = $FontNormal
    Set-DarkTitleBar $dlg

    $bar = New-Object System.Windows.Forms.Panel
    $bar.BackColor = $Theme.Warn
    $bar.Location = New-Object System.Drawing.Point(24, 22); $bar.Size = New-Object System.Drawing.Size(4, 40)
    $dlg.Controls.Add($bar)
    $dlg.Controls.Add((New-ThemedLabel -Text "Install $($Todo.Count) update$(if ($Todo.Count -ne 1) { 's' })" -X 40 -Y 18 -W ($W - 64) -H 28 -Font $FontSection -Color $Theme.Text))
    $where = if ($IsRemote) { "On $(@($Todo | ForEach-Object Server | Select-Object -Unique) -join ', ') (remote, silent)" } else { "On this computer ($env:COMPUTERNAME)" }
    $dlg.Controls.Add((New-ThemedLabel -Text $where -X 42 -Y 46 -W ($W - 66) -H 20 -Font $FontSmall))

    # Update list
    $lines = @($Todo | ForEach-Object { "$(if ($_.Server) { "$($_.Server)   " })$($_.Name)   $($_.InstalledVersion)  ->  $($_.MsiVersion)" })
    $list = New-Object System.Windows.Forms.TextBox
    $list.Multiline = $true; $list.ReadOnly = $true; $list.BorderStyle = 'None'
    $list.BackColor = $Theme.Panel; $list.ForeColor = $Theme.Text; $list.Font = $FontNormal
    $list.ScrollBars = if ($lines.Count -gt 8) { 'Vertical' } else { 'None' }
    $list.Text = $lines -join "`r`n"
    $listH = [Math]::Min(8, $lines.Count) * 21 + 6
    $listHost = New-Object System.Windows.Forms.Panel
    $listHost.BackColor = $Theme.Panel
    $listHost.Location = New-Object System.Drawing.Point(24, 80); $listHost.Size = New-Object System.Drawing.Size(($W - 48), ($listH + 16))
    $list.Location = New-Object System.Drawing.Point(12, 8); $list.Size = New-Object System.Drawing.Size(($W - 72), $listH)
    $listHost.Controls.Add($list)
    $dlg.Controls.Add($listHost)
    $y = 80 + $listH + 16 + 12

    # What else happens
    $notes = @()
    if ($IsRemote) { $notes += 'Installers run silently (/qn /norestart). Event Viewer, Config Editor or Log Viewer open on a server are not closed by UpdateR.' }
    else { $notes += 'Event Viewer and 2Pint Config Editor are closed - unsaved work is lost.' }
    if (-not $IsRemote -and @($Todo | Where-Object { $_.Kind -eq 'StifleR' }).Count) { $notes += 'StifleR installers run without /norestart - Windows Installer may restart this server if needed.' }
    $notes += 'After a successful install the zip files and extracted files of these packages are deleted.'
    if (-not $hasDeployR) { $notes += 'No DeployR update in this run - the boot image is not regenerated.' }
    $noteLabel = New-ThemedLabel -Text (($notes | ForEach-Object { "$Dot  $_" }) -join "`r`n") -X 24 -Y $y -W ($W - 48) -H 20 -Font $FontSmall
    $noteLabel.Height = $noteLabel.GetPreferredSize((New-Object System.Drawing.Size(($W - 48), 0))).Height
    $dlg.Controls.Add($noteLabel)
    $y += $noteLabel.Height + 18

    $state = @{ Verified = $null }
    $controls = @{}
    if ($hasDeployR) {
        $dlg.Controls.Add((New-ThemedLabel -Text 'DEPLOYR BOOT IMAGE' -X 24 -Y $y -W 300 -H 26 -Font $FontSection -Color $Theme.Text))
        $y += 32
        $checkRegen = New-ThemedCheck -Text 'Regenerate the boot image after the DeployR update' -X 24 -Y $y -W ($W - 48) -Parent $dlg
        $checkRegen.Tag.Checked = $true
        $y += 36
        $regenTop = $y
        $lp = New-ThemedLabel -Text 'PASSCODE' -X 24 -Y $y -W 200; $dlg.Controls.Add($lp)
        $textPc = New-ThemedTextBox -X 24 -Y ($y + 22) -W 440 -Parent $dlg
        $textPc.UseSystemPasswordChar = $true
        $textPc.Width -= 30
        $textPc.PlaceholderText = 'Empty = ClientPasscode from the DeployR server registry'
        $eyeI = New-Object System.Windows.Forms.Label
        $eyeI.Text = [string][char]0xE890
        $eyeI.Font = New-Object System.Drawing.Font('Segoe MDL2 Assets', 11)
        $eyeI.ForeColor = $Theme.Muted; $eyeI.BackColor = $Theme.Panel
        $eyeI.TextAlign = 'MiddleCenter'
        $eyeI.Size = New-Object System.Drawing.Size(26, 22)
        $eyeI.Location = New-Object System.Drawing.Point(408, 6)
        $eyeI.Cursor = [System.Windows.Forms.Cursors]::Hand
        $textPc.Tag.Controls.Add($eyeI)
        $eyeI.Add_Click({
            $textPc.UseSystemPasswordChar = -not $textPc.UseSystemPasswordChar
            $eyeI.ForeColor = if ($textPc.UseSystemPasswordChar) { $Theme.Muted } else { $Theme.Accent }
            $textPc.Focus()
        })
        $buttonVerify = New-ThemedButton -Text 'Check' -X 476 -Y ($y + 22) -W 120
        $dlg.Controls.Add($buttonVerify)
        $labelPc = New-ThemedLabel -Text "$Dot  Checked automatically when you click Install" -X 24 -Y ($y + 60) -W ($W - 48) -H 18 -Font $FontSmall
        $labelPc.AutoEllipsis = $true
        $dlg.Controls.Add($labelPc)
        $y += 92
        $lb = New-ThemedLabel -Text 'BOOT IMAGE ID' -X 24 -Y $y -W 300; $dlg.Controls.Add($lb)
        $ld = New-ThemedLabel -Text 'DELAY (S)' -X 476 -Y $y -W 120; $dlg.Controls.Add($ld)
        $textId = New-ThemedTextBox -X 24 -Y ($y + 22) -W 440 -Parent $dlg
        $textId.Text = $script:Settings.BootImageId
        $textDl = New-ThemedTextBox -X 476 -Y ($y + 22) -W 120 -Parent $dlg
        $textDl.Text = [string]$script:Settings.RegenerateDelaySeconds
        $labelId = New-ThemedLabel -Text "$Dot  Regenerated after the DeployR service has run for the delay; values are saved as the new defaults" -X 24 -Y ($y + 60) -W ($W - 48) -H 18 -Font $FontSmall
        $labelId.AutoEllipsis = $true
        $dlg.Controls.Add($labelId)
        $y += 92
        if (-not $IsRemote -and -not ($script:Valid.Module -and $script:Valid.GenerateScriptPath)) {
            $labelId.Text = "$Dot  DeployR.Utility or Generate.ps1 not found on this computer (Settings) - regeneration would fail"
            $labelId.ForeColor = $Theme.Err
        }
        $regenControls = @($lp, $textPc.Tag, $buttonVerify, $labelPc, $lb, $ld, $textId.Tag, $textDl.Tag, $labelId)
        $checkRegen.Tag.OnChange = { foreach ($c in $regenControls) { $c.Enabled = $checkRegen.Tag.Checked; $c.Invalidate() } }
        $textPc.Add_TextChanged({ $state.Verified = $null; $labelPc.Text = "$Dot  Checked automatically when you click Install"; $labelPc.ForeColor = $Theme.Muted })
        $verify = {
            $labelPc.Text = "$Dot  Checking the passcode..."; $labelPc.ForeColor = $Theme.Accent
            $dlg.UseWaitCursor = $true
            [System.Windows.Forms.Application]::DoEvents()
            try { $r = Test-DeployRPasscode -Passcode $textPc.Text -IsRemote $IsRemote }
            finally { $dlg.UseWaitCursor = $false }
            $state.Verified = [bool]$r.Ok
            $labelPc.Text = "$Dot  $($r.Message)"
            $labelPc.ForeColor = if ($r.Ok) { $Theme.Ok } else { $Theme.Err }
            Write-Log "DeployR passcode check: $($r.Message)" $(if ($r.Ok) { 'Success' } else { 'Error' })
            return [bool]$r.Ok
        }
        $buttonVerify.Add_Click({ [void](& $verify) })
        $controls = @{ Regen = $checkRegen; Pass = $textPc; Id = $textId; Delay = $textDl; LabelId = $labelId }
    }

    $cancel = New-ThemedButton -Text 'Cancel' -X ($W - 280) -Y $y -W 120
    $cancel.DialogResult = 'Cancel'
    $ok = New-ThemedButton -Text 'Install' -X ($W - 144) -Y $y -W 120 -Primary
    $dlg.Controls.AddRange(@($cancel, $ok))
    $dlg.CancelButton = $cancel
    $dlg.ClientSize = New-Object System.Drawing.Size($W, ($y + 58))

    $result = @{ SkipRegen = $true; Passcode = ''; BootImageId = $script:Settings.BootImageId; Delay = [int]$script:Settings.RegenerateDelaySeconds }
    $ok.Add_Click({
        if ($hasDeployR -and $controls.Regen.Tag.Checked) {
            $guid = [guid]::Empty
            $id = $controls.Id.Text.Trim()
            $d = 0
            if (-not [guid]::TryParse($id, [ref]$guid)) { $controls.LabelId.Text = "$Dot  Boot image ID must be a GUID"; $controls.LabelId.ForeColor = $Theme.Err; return }
            if (-not ([int]::TryParse($controls.Delay.Text.Trim(), [ref]$d) -and $d -ge 0 -and $d -le 3600)) { $controls.LabelId.Text = "$Dot  Delay must be 0-3600 seconds"; $controls.LabelId.ForeColor = $Theme.Err; return }
            if (-not $IsRemote -and -not ($script:Valid.Module -and $script:Valid.GenerateScriptPath)) { return }
            if ($state.Verified -ne $true -and -not (& $verify)) { return }
            # New defaults (same validation as in Settings)
            $textBootImage.Text = $id; $textDelay.Text = [string]$d
            [void](Update-BootFields)
            $result.SkipRegen = $false
            $result.Passcode = $controls.Pass.Text
            $result.BootImageId = $id
            $result.Delay = $d
        }
        $dlg.DialogResult = 'OK'
        $dlg.Close()
    })
    $owner = $form
    $answer = $dlg.ShowDialog($owner)
    if ($hasDeployR) { $controls.Pass.Text = '' }
    $dlg.Dispose()
    if ($answer -ne 'OK') { return $null }
    return $result
}

function Update-Decisions {
    # Re-runs Test-InstallNeeded for every installed product with a package (used when Force changes)
    if ($script:Mode -ne 'Analyze') { return }
    if ($script:RemoteServers.Count) { Write-Log 'Force changed - click Update again to re-check the servers.' Warn; return }
    foreach ($p in $script:Products) {
        if ($p.Status -notin 'Update', 'Up to date') { continue }
        $needed = Test-InstallNeeded -Title $p.Title -Msi $p.Msi -InstalledApps $p.InstalledApps
        Set-ProductStatus $p $(if ($needed) { 'Update' } else { 'Up to date' })
        if ($needed) { [void](Test-ProductUpgradeCode $p) }
    }
    Update-Buttons
}

# ---------------------------------------------------------------------------
# Online: releases.2pintsoftware.com (0.3.0)
#   <product>/release.json lists the channels (e.g. 3.0, 3.1) with version, zip path and SHA256SUMS path.
#   Check for updates only reads these JSON files and the registry - nothing is downloaded or extracted.
# ---------------------------------------------------------------------------
$ReleasesBase = 'https://releases.2pintsoftware.com'

function Get-ReleaseInfo {
    <# Reads <product>/release.json. Returns the parsed object, or $null (and logs) on failure. #>
    param([string]$Product)
    $url = "$ReleasesBase/$Product/release.json"
    try {
        $json = Invoke-RestMethod -Uri $url -TimeoutSec 30 -ErrorAction Stop
        if (-not $json.channels) { throw 'No channels in release.json.' }
        return $json
    }
    catch {
        Write-Log "Could not read $url : $($_.Exception.Message)" Error
        return $null
    }
}

function Select-ReleaseChannel {
    <#
      Picks the release to compare with / download:
        - default: the channel of the installed version (installed 1.3.x -> channel 1.3)
        - -AllowNewChannel: the newest channel - used only to show the newest release for products that are not installed
      Returns @{ Channel; Version; ZipName; ZipPath; SumsPath; NewestChannel; NewestVersion } or $null for Channel when
      the installed channel is not on the site.
    #>
    param($Release, [string]$InstalledVersion, [bool]$AllowNewChannel)
    $channels = @($Release.channels.PSObject.Properties | ForEach-Object {
        $key = ConvertTo-NormalizedVersion $_.Name
        if ($key) { [pscustomobject]@{ Name = $_.Name; Key = $key; Data = $_.Value } }
    } | Sort-Object Key)
    if ($channels.Count -eq 0) { return $null }
    $newest = $channels[-1]
    $iv = ConvertTo-NormalizedVersion $InstalledVersion
    $same = if ($iv) { $channels | Where-Object { $_.Key.Major -eq $iv.Major -and $_.Key.Minor -eq $iv.Minor } | Select-Object -First 1 }
    $target = if ($AllowNewChannel) { $newest } else { $same }
    $result = @{ Channel = $null; Version = $null; ZipName = $null; ZipPath = $null; SumsPath = $null
                 NewestChannel = $newest.Name; NewestVersion = [string]$newest.Data.version }
    if ($target) {
        $artifact = $target.Data.artifacts.PSObject.Properties | Select-Object -First 1
        $result.Channel = $target.Name
        $result.Version = [string]$target.Data.version
        $result.ZipName = if ($artifact) { [string]$artifact.Name } else { $null }
        $result.ZipPath = if ($artifact) { [string]$artifact.Value } else { $null }
        $result.SumsPath = [string]$target.Data.checksums
    }
    return $result
}

function Compare-ReleaseVersion {
    <#
      1 = release is newer, 0 = same, -1 = installed is newer, $null = can't compare.
      When the installed version has no 4th part (e.g. 3.1.2650 / 3.1.2650.0), only the first three parts are
      compared, because the release has a 4th part (e.g. 3.1.2650.1333) that the MSI version may not carry.
    #>
    param([string]$Installed, [string]$Release)
    $i = ConvertTo-NormalizedVersion $Installed
    $r = ConvertTo-NormalizedVersion $Release
    if (-not $i -or -not $r) { return $null }
    if ($i.Revision -eq 0) { $r = [version]::new($r.Major, $r.Minor, $r.Build, 0) }
    return [Math]::Sign($r.CompareTo($i))
}

function Get-CheckStatus {
    <# Status + note for one installed product compared with its selected release. #>
    param($Sel, [string]$InstalledVersion, [bool]$AllowNewChannel)
    if (-not $Sel) { return @{ Status = 'Check failed'; Note = 'release.json could not be read' } }
    if (-not $Sel.Channel) {
        return @{ Status = 'No channel'; Note = "The installed channel is not on the releases site (newest channel: $($Sel.NewestChannel) $($Sel.NewestVersion)). Moving to another channel is a manual upgrade - check its prerequisites and release notes." }
    }
    $channelNote = if (-not $AllowNewChannel -and $Sel.NewestChannel -ne $Sel.Channel) { "Newer channel $($Sel.NewestChannel) ($($Sel.NewestVersion)) is available." } else { '' }
    $cmp = Compare-ReleaseVersion -Installed $InstalledVersion -Release $Sel.Version
    if ($null -eq $cmp) { return @{ Status = 'Unknown version'; Note = "Installed '$InstalledVersion' / release '$($Sel.Version)' could not be compared." } }
    if ($cmp -gt 0) { return @{ Status = 'New release'; Note = $channelNote } }
    if ($channelNote) { return @{ Status = 'New channel'; Note = "$channelNote Not downloaded: moving to another channel is a manual upgrade - check its prerequisites and release notes." } }
    return @{ Status = 'Up to date'; Note = '' }
}

function Add-CheckRows {
    <# Check-for-updates rows for one computer (local: Server = ''; remote: the server name) #>
    param($InstalledApps, [string]$Server, $Releases)
    $installedApps = $InstalledApps
    $releases = $Releases
    $allow = $false
    function Test-Installed([string]$Title) {
        [bool]($installedApps | Where-Object { $_.DisplayName -match [regex]::Escape($Title) -or $_.DisplayName -like "*$Title*" })
    }

    $rows = @()
    foreach ($s in @(
            @{ Name = 'StifleR Server'; Title = '2Pint Software StifleR Server' }
            @{ Name = 'StifleR Dashboards'; Title = '2Pint Software StifleR Dashboards' }
            @{ Name = 'StifleR WMI Agent'; Title = '2Pint Software StifleR WmiAgent' }
            @{ Name = 'StifleR ActionHub'; Title = '2Pint Software StifleR ActionHub' }
            @{ Name = 'StifleR Beacon'; Title = '2Pint Software StifleR Beacon' })) {
        $p = New-Product -Name $s.Name -Kind 'StifleR' -Title $s.Title
        $p.Server = $Server
        $p.Installed = Test-Installed $s.Title
        if ($p.Installed) { $p.InstalledVersion = Get-InstalledVersionText -Title $s.Title -InstalledApps $installedApps }
        $rows += @{ P = $p; Key = 'stifler' }
    }

    $p = New-Product -Name '2PXE' -Kind '2PXE' -Title '2Pint Software iPXE Anywhere 2PXE'
    $p.Server = $Server
    $twoPxe = @($installedApps | Where-Object {
        $_.DisplayName -like '2Pint Software iPXE Anywhere 2PXE*' -or $_.DisplayName -like '2Pint Software PXE Server*'   # 4.0.2650: "2PXE Server", before: "2PXE Service"
    }) | Sort-Object -Property @{ Expression = { ConvertTo-NormalizedVersion $_.DisplayVersion }; Descending = $true } | Select-Object -First 1
    if ($twoPxe) { $p.Installed = $true; $p.InstalledVersion = [string]$twoPxe.DisplayVersion }
    $rows += @{ P = $p; Key = '2pxe' }

    $p = New-Product -Name 'iPXE WS' -Kind 'iPXEWS' -Title '2Pint Software iPXE Anywhere Web Service'
    $p.Server = $Server
    $ws = @($installedApps | Where-Object { $_.DisplayName -like '2Pint Software iPXE Anywhere Web Service*' }) |
        Sort-Object -Property @{ Expression = { ConvertTo-NormalizedVersion $_.DisplayVersion }; Descending = $true } | Select-Object -First 1
    if ($ws) { $p.Installed = $true; $p.InstalledVersion = [string]$ws.DisplayVersion }
    $rows += @{ P = $p; Key = 'ipxews' }

    $p = New-Product -Name 'DeployR' -Kind 'DeployR' -Title '2Pint Software DeployR'
    $p.Server = $Server
    $p.Installed = Test-Installed '2Pint Software DeployR'
    if ($p.Installed) { $p.InstalledVersion = Get-InstalledVersionText -Title $p.Title -InstalledApps $installedApps }
    $rows += @{ P = $p; Key = 'deployr' }

    foreach ($r in $rows) {
        $p = $r.P
        $note = ''
        $release = $releases[$r.Key]
        $sel = $null
        if ($release) {
            # Not installed: show the newest release for information only
            $sel = Select-ReleaseChannel -Release $release -InstalledVersion $p.InstalledVersion -AllowNewChannel ($allow -or -not $p.Installed)
            $script:LatestText["$($p.Server)|$($p.Name)"] = if ($sel.Channel) { "$($sel.Version) ($($sel.Channel))" } else { "- (newest $($sel.NewestChannel))" }
        }
        else { $script:LatestText["$($p.Server)|$($p.Name)"] = '?' }

        if (-not $p.Installed) {
            $p.Status = 'Not installed'
        }
        elseif ($p.Kind -eq '2PXE' -and (ConvertTo-NormalizedVersion $p.InstalledVersion) -and
                (ConvertTo-NormalizedVersion $p.InstalledVersion) -lt [version]'4.0.0.0') {
            $p.Status = 'Older than 4.0'; $note = 'Only 2PXE 4.0 and later is updated (same as the original script).'
        }
        else {
            $st = Get-CheckStatus -Sel $(if ($release) { $sel } else { $null }) -InstalledVersion $p.InstalledVersion -AllowNewChannel $allow
            $p.Status = $st.Status; $note = $st.Note
            if ($p.Status -eq 'New release' -and $sel.ZipName) {
                $script:DownloadTargets[$r.Key] = @{ Key = $r.Key; Version = $sel.Version; Channel = $sel.Channel
                    ZipName = $sel.ZipName; ZipPath = $sel.ZipPath; SumsPath = $sel.SumsPath }
            }
        }
        Add-ProductRow $p
        if ($note) { Set-ProductStatus $p $p.Status $note }
        $lvl = switch ($p.Status) { 'New release' { 'Info' } 'Up to date' { 'Success' } 'Not installed' { 'Info' } default { 'Warn' } }
        if ($p.Status -ne 'Not installed') { Write-Log "$(if ($Server) { "[$Server] " })$($p.Name): installed $($p.InstalledVersion), latest $($script:LatestText["$($p.Server)|$($p.Name)"]) -> $($p.Status)$(if ($note) { ". $note" })" $lvl }
    }

}

function Invoke-CheckForUpdates {
    $gridProducts.Rows.Clear()
    $script:Products = @()
    $script:Mode = 'Check'
    $script:LastCheckTime = Get-Date
    $script:LatestText = @{}
    $script:DownloadTargets = @{}
    $allow = $false     # never move to another channel (e.g. 1.3 -> 1.4): new channels can bring new prerequisites
    Write-Log '--- Check for updates (installed channel only) ---'
    Set-Status 'Reading releases.2pintsoftware.com...' $Theme.Accent

    $releases = @{}
    foreach ($key in 'stifler', '2pxe', 'ipxews', 'deployr') { $releases[$key] = Get-ReleaseInfo $key }
    Write-ApiOverview -Releases $releases      # 1.4.0: quick overview from the StifleR API, when its URL is set

    if ($script:RemoteServers.Count) {
        foreach ($server in $script:RemoteServers) {
            try {
                Set-Status "Reading installed products on $server..." $Theme.Accent
                $inv = Invoke-RemoteEngine -Server $server -Mode 'Inventory'
                $script:RemoteInventory[$server] = $inv
                Add-CheckRows -InstalledApps @($inv.Apps) -Server $server -Releases $releases
            }
            catch { Write-Log "[$server] $($_.Exception.Message)" Error }
        }
    }
    else {
        # Installed products - same registry read and filters as the original script
        $installedApps = Get-InstalledApps | Where-Object { $_.DisplayName -notmatch " - Shared framework" }
        $installedApps = $installedApps | Where-Object { $_.DisplayName -notmatch "SDK" }
        $installedApps = $installedApps | Where-Object { $_.DisplayName -notmatch "AppHost" }
        Add-CheckRows -InstalledApps $installedApps -Server '' -Releases $releases
    }

    Sort-ProductRows
    $n = $script:DownloadTargets.Count
    if ($n -gt 0) {
        $names = ($script:DownloadTargets.Values | ForEach-Object { $_.ZipName }) -join ', '
        Set-Status "New release(s) found: $names. Click Update to download, check and install." $Theme.Accent
    }
    elseif (@($script:Products | Where-Object { $_.Status -in 'Check failed', 'Unknown version', 'No channel' }).Count) {
        Set-Status 'Check finished with warnings - see the activity log.' $Theme.Warn
    }
    else {
        Set-Status 'Everything installed is on the latest release of its channel.' $Theme.Ok
    }
}

function Get-ExpectedHash {
    <# Reads SHA256SUMS ("<hash>  <file name>" per line) and returns the hash for $FileName. #>
    param([string]$SumsPath, [string]$FileName)
    $content = (Invoke-WebRequest -Uri "$ReleasesBase/$SumsPath" -TimeoutSec 30 -ErrorAction Stop).Content
    if ($content -is [byte[]]) { $content = [System.Text.Encoding]::UTF8.GetString($content) }
    # SHA256SUMS on releases.2pintsoftware.com starts with a UTF-8 BOM (EF BB BF) - GetString keeps it as U+FEFF,
    # which made the "^hash" match fail on the first line. Strip it from every line.
    foreach ($line in ($content -split "`r?`n")) {
        $line = $line.Trim([char]0xFEFF, ' ', "`t")
        if ($line -match '^([0-9a-fA-F]{64})\s+\*?(.+?)$' -and $Matches[2].Trim() -eq $FileName) { return $Matches[1].ToUpperInvariant() }
    }
    throw "No checksum for $FileName in $SumsPath."
}

function Save-ReleaseZip {
    <#
      Downloads one release zip to the source folder (Downloads) and verifies it against SHA256SUMS.
      Already there with the right hash = not downloaded again. Downloads to <name>.partial first;
      a file with the wrong hash is deleted and never used. Returns 'Downloaded' or 'In Downloads'.
    #>
    param($Target)
    $dest = Join-Path $sourceFolder $Target.ZipName
    $expected = Get-ExpectedHash -SumsPath $Target.SumsPath -FileName $Target.ZipName

    if (Test-Path -LiteralPath $dest) {
        $have = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash
        if ($have -eq $expected) {
            # Newest LastWriteTime, so Analyze (newest zip wins) picks this file
            (Get-Item -LiteralPath $dest).LastWriteTime = Get-Date
            Write-Log "$($Target.ZipName) is already in Downloads (SHA256 OK)." Success
            return 'In Downloads'
        }
        Write-Log "$($Target.ZipName) in Downloads has a different SHA256 - downloading it again (the file is replaced)." Warn
    }

    $url = "$ReleasesBase/$($Target.ZipPath)"
    $partial = "$dest.partial"
    $client = $null; $resp = $null; $in = $null; $out = $null
    try {
        $client = [System.Net.Http.HttpClient]::new()
        $client.Timeout = [TimeSpan]::FromMinutes(30)
        $resp = $client.GetAsync($url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
        [void]$resp.EnsureSuccessStatusCode()
        $total = $resp.Content.Headers.ContentLength
        $in = $resp.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
        $out = [System.IO.File]::Create($partial)
        $buffer = New-Object byte[] 262144
        $done = 0L
        $lastUpdate = [DateTime]::MinValue
        while (($read = $in.Read($buffer, 0, $buffer.Length)) -gt 0) {
            $out.Write($buffer, 0, $read)
            $done += $read
            if (((Get-Date) - $lastUpdate).TotalMilliseconds -gt 250) {
                $mb = '{0:N1}' -f ($done / 1MB)
                $text = if ($total) { "Downloading $($Target.ZipName): $mb / $('{0:N1}' -f ($total / 1MB)) MB ($([int]($done * 100 / $total))%)" }
                        else { "Downloading $($Target.ZipName): $mb MB" }
                Set-Status $text $Theme.Accent
                $lastUpdate = Get-Date
            }
        }
    }
    finally {
        if ($out) { $out.Dispose() }
        if ($in) { $in.Dispose() }
        if ($resp) { $resp.Dispose() }
        if ($client) { $client.Dispose() }
    }

    $have = (Get-FileHash -LiteralPath $partial -Algorithm SHA256).Hash
    if ($have -ne $expected) {
        Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
        throw "SHA256 mismatch for $($Target.ZipName) (expected $expected, got $have). The file was deleted."
    }
    Move-Item -LiteralPath $partial -Destination $dest -Force
    Write-Log "Downloaded $($Target.ZipName) ($('{0:N1}' -f ((Get-Item -LiteralPath $dest).Length / 1MB)) MB, SHA256 OK)." Success
    return 'Downloaded'
}

function Invoke-Download {
    $targets = @($script:DownloadTargets.Values)
    if ($targets.Count -eq 0) { return 0 }
    Write-Log '--- Download ---'
    $failed = 0
    foreach ($t in $targets) {
        $rows = @($script:Products | Where-Object { $_.Status -in 'New release', 'Failed' -and $(switch ($_.Kind) { 'StifleR' { 'stifler' } '2PXE' { '2pxe' } 'iPXEWS' { 'ipxews' } 'DeployR' { 'deployr' } }) -eq $t.Key })
        foreach ($p in $rows) { Set-ProductStatus $p 'Downloading' }
        try {
            $result = Save-ReleaseZip $t
            foreach ($p in $rows) { Set-ProductStatus $p $result $t.ZipName }
            $script:DownloadTargets.Remove($t.Key)
        }
        catch {
            $failed++
            Write-Log "Download of $($t.ZipName) failed: $($_.Exception.Message)" Error
            foreach ($p in $rows) { Set-ProductStatus $p 'Failed' $_.Exception.Message }
        }
    }
    if ($failed) { Set-Status "$failed download(s) failed - see the activity log." $Theme.Err }
    else { Set-Status 'Download finished.' $Theme.Ok }
    return $failed
}

function Invoke-UpdateFlow {
    <#
      2.3.0: the Update button. Check for updates already compared the installed versions with the releases site;
      this runs the rest in one go:
        1. download the packages Check found (SHA256 checked)
        2. prepare them: extract (this computer) or copy to the servers, read the MSI inside (ProductVersion,
           UpgradeCode) and compare with what is installed right now - the safety check before msiexec
        3. Install dialog (list, DeployR boot image / passcode) -> install
      Cancel in the Install dialog leaves the packages downloaded and prepared; the button then installs directly.
    #>
    if ($script:Mode -eq 'Analyze' -and @($script:Products | Where-Object { $_.Status -eq 'Update' }).Count) {
        if (Confirm-RemoteReady) { Invoke-Install }
        return
    }
    $expected = @()
    if ($script:Mode -eq 'Check') {
        $expected = @($script:Products | Where-Object { $_.Status -in 'New release', 'Downloaded', 'In Downloads', 'Failed' } |
            ForEach-Object { @{ Server = $_.Server; Name = $_.Name; Version = $script:LatestText["$($_.Server)|$($_.Name)"] } })
        if ([int](Invoke-Download) -gt 0) { return }      # failed download: stop, status + log already say why
    }
    if (-not (Confirm-RemoteReady)) { return }
    Set-Status 'Preparing the packages (extract and check the MSIs)...' $Theme.Accent
    if ($script:RemoteServers.Count) { Invoke-RemoteAnalysis } else { Invoke-Analysis }

    $pending = @($script:Products | Where-Object { $_.Status -eq 'Update' })
    foreach ($e in $expected) {
        if (-not ($pending | Where-Object { $_.Name -eq $e.Name -and $_.Server -eq $e.Server })) {
            $row = $script:Products | Where-Object { $_.Name -eq $e.Name -and $_.Server -eq $e.Server } | Select-Object -First 1
            Write-Log "$(if ($e.Server) { "[$($e.Server)] " })$($e.Name): the releases site has $($e.Version), but the package check says '$(if ($row) { $row.Status } else { 'not found' })' - not installed. See the Status column." Warn
        }
    }
    if (-not $pending.Count) {
        Set-Status 'Packages checked - nothing to install. See the Status column and the activity log.' $Theme.Warn
        return
    }
    Update-Buttons
    Invoke-Install
}

# ---------------------------------------------------------------------------
# Analyze: extract + compare (original script up to the install part)
# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# Clean-up (0.6.0)
#   Only UpdateR's own folders are touched: <source>\StifleR\Extracted, <source>\2PXE\Extracted,
#   <source>\iPXEWS\Extracted, <source>\DeployR\Extracted - and, after a successful install, the zip that was used.
# ---------------------------------------------------------------------------
function Get-ExtractRoots {
    foreach ($sub in 'StifleR', '2PXE', 'iPXEWS', 'DeployR') { Join-Path (Join-Path $sourceFolder $sub) 'Extracted' }
}

function Test-OwnedPath {
    # $true only for a path inside one of the Extracted roots, or a zip directly in the source folder
    param([string]$Path)
    if (-not $Path) { return $false }
    $full = [System.IO.Path]::GetFullPath($Path)
    foreach ($root in Get-ExtractRoots) {
        $r = [System.IO.Path]::GetFullPath($root).TrimEnd('\') + '\'
        if ($full.StartsWith($r, [StringComparison]::OrdinalIgnoreCase) -or $full.TrimEnd('\') -ieq $r.TrimEnd('\')) { return $true }
    }
    $src = [System.IO.Path]::GetFullPath($sourceFolder).TrimEnd('\')
    return ($full -like '*.zip' -and ([System.IO.Path]::GetDirectoryName($full).TrimEnd('\') -ieq $src))
}

function Remove-OwnedItem {
    param([string]$Path, [string]$What)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    if (-not (Test-OwnedPath $Path)) { Write-Log "Clean-up skipped (outside UpdateR folders): $Path" Warn; return }
    try {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
        Write-Log "Removed $What`: $Path"
    }
    catch { Write-Log "Could not remove $Path`: $($_.Exception.Message)" Warn }
}

function Clear-ExtractRoots {
    # Before Analyze: old extracted files would otherwise be picked again (the original picked MSIs by name from a
    # folder that was never emptied, so a leftover older MSI could win)
    $n = 0
    foreach ($root in Get-ExtractRoots) {
        if (Test-Path -LiteralPath $root) {
            foreach ($child in @(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $child.FullName -Recurse -Force -ErrorAction SilentlyContinue
                $n++
            }
        }
    }
    if ($n) { Write-Log "Removed $n item(s) left over from earlier runs in the Extracted folders." }
}

function Invoke-PostInstallCleanup {
    <# After Install: zip + extracted files of a package are removed only when every product installed from it is Done. #>
    param($Products)
    $groups = @($Products | Where-Object { $_.ZipPath } | Group-Object { $_.ZipPath })
    if (-not $groups.Count) { return }
    Write-Log '--- Clean-up ---'
    foreach ($g in $groups) {
        $zipName = Split-Path $g.Name -Leaf
        $notDone = @($g.Group | Where-Object { $_.Status -ne 'Done' })
        if ($notDone.Count) {
            Write-Log "$zipName kept: $(($notDone | ForEach-Object { "$($_.Name) = $($_.Status)" }) -join ', ')." Warn
            continue
        }
        foreach ($folder in @($g.Group | ForEach-Object { $_.ExtractFolder } | Where-Object { $_ } | Select-Object -Unique)) {
            Remove-OwnedItem -Path $folder -What 'extracted files'
        }
        Remove-OwnedItem -Path $g.Name -What 'package'
    }
    # Empty UpdateR folders (e.g. <source>\2PXE\Extracted and <source>\2PXE) are removed too
    foreach ($root in Get-ExtractRoots) {
        foreach ($dir in @($root, (Split-Path $root -Parent))) {
            if ((Test-Path -LiteralPath $dir) -and -not (Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

function Invoke-Analysis {
    $gridProducts.Rows.Clear()
    $script:Products = @()
    $script:Mode = 'Analyze'
    $script:DownloadTargets = @{}
    $script:Force = $checkForce.Tag.Checked
    Write-Log '--- Analyze ---'
    Set-Status 'Analyzing...' $Theme.Accent

    if (!(Test-Path -Path $sourceFolder)) {
        Write-Log "Source folder does not exist: $sourceFolder" Error
        Set-Status 'Source folder does not exist.' $Theme.Err
        return
    }
    if (!(Test-Path -Path $targetFolder)) {
        New-Item -ItemType Directory -Path $targetFolder | Out-Null
    }

    $Error.Clear()
    #Unblock any Zip files in the source folder
    Get-ChildItem -Path $sourceFolder -Filter *.zip | Unblock-File
    Clear-ExtractRoots
    if (!(Test-Path -Path $targetFolder)) { New-Item -ItemType Directory -Path $targetFolder | Out-Null }
    $latestZip = $null

    #Test if Applications are installed
    Set-Status 'Reading installed products...' $Theme.Accent
    $PreReqTitles = @(
        '2Pint Software DeployR'
        '2Pint Software StifleR Server'
        '2Pint Software StifleR Dashboards'
        '2Pint Software StifleR Beacon'
        '2Pint Software StifleR WmiAgent'
        '2Pint Software StifleR ActionHub'
        '2Pint Software iPXE Anywhere Web Service'
        '2Pint Software PXE Server'
        '2Pint Software iPXE Anywhere 2PXE'
    )
    $installedApps = Get-InstalledApps | Where-Object { $_.DisplayName -notmatch " - Shared framework" }
    $installedApps = $installedApps | Where-Object { $_.DisplayName -notmatch "SDK" }
    $installedApps = $installedApps | Where-Object { $_.DisplayName -notmatch "AppHost" }
    $script:InstalledApps = $installedApps
    $InstalledFlags = @{}
    foreach ($title in $PreReqTitles) {
        $found = $installedApps | Where-Object {
            $_.DisplayName -match [regex]::Escape($title) -or
            $_.DisplayName -like "*$title*"
        }
        $InstalledFlags[$title] = [bool]$found
        New-Variable -Name "Installed_$($title.Replace(' ', '_'))" -Value ([bool]$found) -Scope Global -Force
        Write-Log "$title : $(if ($found) { 'installed' } else { 'not installed' })"
    }

    # StifleR part (0.4.0): only when a StifleR component is installed AND a StifleR zip is in Downloads.
    # The original script stopped completely without a StifleR zip, so 2PXE / DeployR were never updated on servers without StifleR.
    $Dashboard = $null; $StiflerRServer = $null; $WMIAgent = $null; $ActionHub = $null; $Beacon = $null
    $anyStifleR = [bool](@($PreReqTitles | Where-Object { $_ -like '2Pint Software StifleR*' -and $InstalledFlags[$_] }).Count)
    $StifleRZipFiles = @(Get-ChildItem -Path $sourceFolder -Filter StifleR*.zip)
    if (-not $anyStifleR) {
        Write-Log 'StifleR is not installed on this server - StifleR part skipped.'
    }
    elseif ($StifleRZipFiles.Count -eq 0) {
        Write-Log "No StifleR zip files found in source folder: $sourceFolder. StifleR part skipped." Warn
    }
    else {
        if ($StifleRZipFiles.Count -gt 1) {
            Write-Log "Multiple StifleR zip files found in source folder: $sourceFolder. Lets look for the latest one."
            $latestZip = $StifleRZipFiles | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            Write-Log "Latest StifleR zip file found: $($latestZip.Name)"
        }
        else {
            $latestZip = $StifleRZipFiles
            Write-Log "Single StifleR zip file found: $($latestZip.Name)"
        }
        Set-Status "Extracting $($latestZip.Name)..." $Theme.Accent
        $latestZip | ForEach-Object {
            $zipFile = $_.FullName
            $fileName = $_.Name
            $destination = Join-Path -Path $targetFolder -ChildPath $_.BaseName
            Expand-Archive -Path $zipFile -DestinationPath $destination -Force
            Write-Log "Extracted: $fileName to $destination"
            if (Test-Path -Path $destination) {
                Write-Log "Successfully extracted: $fileName" Success
            } else {
                Write-Log "Failed to extract: $fileName" Error
            }
        }

        #Extract the nested zip files found in the StifleR folder
        $stifleRFolder = (Get-ChildItem -Path $targetFolder -Directory | Where-Object { $_.Name -like "StifleR*" } | Select-Object -First 1).FullName
        if ($stifleRFolder -and (Test-Path -Path $stifleRFolder)) {
            Get-ChildItem -Path $stifleRFolder -Filter *.zip | ForEach-Object {
                $zipFile = $_.FullName
                $destination = Join-Path -Path $targetFolder -ChildPath $_.BaseName
                Expand-Archive -Path $zipFile -DestinationPath $destination -Force
                Write-Log "Extracted: $zipFile to $destination"
            }
        } else {
            Write-Log "StifleR folder not found: $stifleRFolder" Warn
        }
        #Move the contents of the extracted folders to the target folder, then remove the subfolders
        Get-ChildItem -Path $targetFolder -Directory | ForEach-Object {
            $subFolder = $_.FullName
            Get-ChildItem -Path $subFolder -Recurse | Move-Item -Destination $targetFolder -Force
            Remove-Item -Path $subFolder -Recurse -Force
            Write-Log "Moved contents of: $subFolder to $targetFolder and removed $subFolder"
        }
        #Delete all .wixpdb files from the target folder
        Get-ChildItem -Path $targetFolder -Filter *.wixpdb | Remove-Item
        #Cleanup all empty folders from the target folder
        Get-ChildItem -Path $targetFolder -Directory -Recurse | Where-Object { $_.GetFileSystemInfos().Count -eq 0 } | Remove-Item -Force
        #Cleanup all .zip files from the target folder
        Get-ChildItem -Path $targetFolder -Filter *.zip | Remove-Item -Force
        #Move any installers from subfolders to the target folder and remove the subfolders
        Get-ChildItem -Path $targetFolder -Directory | ForEach-Object {
            $subFolder = $_.FullName
            Get-ChildItem -Path $subFolder -Filter *.exe -Recurse | Move-Item -Destination $targetFolder -Force
            Get-ChildItem -Path $subFolder -Filter *.msi -Recurse | Move-Item -Destination $targetFolder -Force
            Remove-Item -Path $subFolder -Recurse -Force
            Write-Log "Moved installers from: $subFolder to $targetFolder and removed $subFolder"
        }
        Write-PendingErrors

        $MSIFiles = Get-ChildItem -Path $targetFolder -Filter *.msi
        $Dashboard = $MSIFiles | Where-Object { $_.Name -like "*Dashboard*.msi" } | Select-Object -First 1
        $StiflerRServer = $MSIFiles | Where-Object { $_.Name -like "*Server*.msi" } | Select-Object -First 1
        $WMIAgent = $MSIFiles | Where-Object { $_.Name -like "*WMI*.msi" } | Select-Object -First 1
        $ActionHub = $MSIFiles | Where-Object { $_.Name -like "*ActionHub*.msi" } | Select-Object -First 1
        $Beacon = $MSIFiles | Where-Object { $_.Name -like "*Beacon*.msi" } | Select-Object -First 1
    }


    # --- StifleR components (same order as the original) ---
    $stifleRList = @(
        @{ Name = 'StifleR Server'; Title = '2Pint Software StifleR Server'; Msi = $StiflerRServer; Service = 'StifleRServer'; Log = 'StifleRServerInstall.log' }
        @{ Name = 'StifleR Dashboards'; Title = '2Pint Software StifleR Dashboards'; Msi = $Dashboard; Service = $null; Log = 'StifleRDashboardInstall.log' }
        @{ Name = 'StifleR WMI Agent'; Title = '2Pint Software StifleR WmiAgent'; Msi = $WMIAgent; Service = 'StifleRWmiAgent'; Log = 'WMIAgentInstall.log' }
        @{ Name = 'StifleR ActionHub'; Title = '2Pint Software StifleR ActionHub'; Msi = $ActionHub; Service = 'StifleRActionHub'; Log = 'StifleRActionHubInstall.log' }
        @{ Name = 'StifleR Beacon'; Title = '2Pint Software StifleR Beacon'; Msi = $Beacon; Service = 'StifleRBeacon'; Log = 'StifleRBeaconInstall.log' }
    )
    foreach ($s in $stifleRList) {
        $p = New-Product -Name $s.Name -Kind 'StifleR' -Title $s.Title
        $p.Service = $s.Service; $p.LogFile = $s.Log
        if ($latestZip) { $p.ZipPath = @($latestZip)[0].FullName; $p.ExtractFolder = $targetFolder }
        $p.Installed = $InstalledFlags[$s.Title]
        $p.InstalledApps = $installedApps
        Set-ProductMsi $p $s.Msi
        if (-not $p.Installed) {
            $p.Status = 'Not installed'
        }
        else {
            $p.InstalledVersion = Get-InstalledVersionText -Title $s.Title -InstalledApps $installedApps
            if (-not $p.Msi) { [void](Test-InstallNeeded -Title $s.Title -Msi $null -InstalledApps $installedApps); $p.Status = 'No package' }
            elseif (Test-InstallNeeded -Title $s.Title -Msi $p.Msi -InstalledApps $installedApps) { $p.Status = 'Update' }
            else { $p.Status = 'Up to date' }
        }
        Add-ProductRow $p
    }

    # --- 2PXE 4.0+ from the separate 2PXE archive ---
    $p = New-Product -Name '2PXE' -Kind '2PXE' -Title '2Pint Software iPXE Anywhere 2PXE'
    $TwoPxeApps = @($installedApps | Where-Object {
        $_.DisplayName -like '2Pint Software iPXE Anywhere 2PXE*' -or        # 4.0.2650: "2PXE Server", before: "2PXE Service"
        $_.DisplayName -like '2Pint Software PXE Server*'
    })
    $TwoPxeInstalled = $TwoPxeApps |
        Where-Object { ConvertTo-NormalizedVersion $_.DisplayVersion } |
        Sort-Object -Property @{ Expression = { ConvertTo-NormalizedVersion $_.DisplayVersion }; Descending = $true } |
        Select-Object -First 1
    $p.InstalledApps = $TwoPxeApps
    $note = ''
    if ($TwoPxeApps.Count -eq 0) {
        Write-Log '2PXE is not installed. Skipping update.'
        $p.Status = 'Not installed'
    }
    elseif (-not $TwoPxeInstalled) {
        Write-Log 'Could not determine the installed 2PXE version. Skipping update.' Warn
        $p.Installed = $true
        $p.Status = 'Unknown version'
    }
    else {
        $p.Installed = $true
        $p.Title = $TwoPxeInstalled.DisplayName
        $p.InstalledVersion = [string](ConvertTo-NormalizedVersion $TwoPxeInstalled.DisplayVersion)
        if ((ConvertTo-NormalizedVersion $TwoPxeInstalled.DisplayVersion) -lt [version]'4.0.0.0') {
            Write-Log "Installed 2PXE version $($TwoPxeInstalled.DisplayVersion) is older than 4.0. Skipping update." Warn
            $p.Status = 'Older than 4.0'
        }
        else {
            $TwoPxeZip = Get-ChildItem -Path $sourceFolder -Filter '2PXE-*.zip' -File |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if (-not $TwoPxeZip) {
                Write-Log "No 2PXE zip files found in source folder: $sourceFolder. Skipping update." Warn
                $p.Status = 'No package'
            }
            else {
                try {
                    Write-Log "Latest 2PXE zip file found: $($TwoPxeZip.Name)"
                    Set-Status "Extracting $($TwoPxeZip.Name)..." $Theme.Accent
                    $TwoPxeTargetFolder = Join-Path -Path (Join-Path $sourceFolder '2PXE\Extracted') -ChildPath ([guid]::NewGuid().ToString())
                    $p.ZipPath = $TwoPxeZip.FullName; $p.ExtractFolder = $TwoPxeTargetFolder
                    Expand-Archive -Path $TwoPxeZip.FullName -DestinationPath $TwoPxeTargetFolder -Force -ErrorAction Stop
                    $TwoPxeInstallers = @(Get-ChildItem -Path $TwoPxeTargetFolder -Filter 'TwoPint.TwoPxe.Installer.msi' -File -Recurse)
                    if ($TwoPxeInstallers.Count -ne 1) {
                        throw "Expected one 2PXE MSI in the selected archive; found $($TwoPxeInstallers.Count)."
                    }
                    $TwoPxeInstaller = $TwoPxeInstallers[0]
                    Unblock-File -Path $TwoPxeInstaller.FullName -ErrorAction Stop
                    Set-ProductMsi $p $TwoPxeInstaller
                    $TwoPxeMsiVersion = ConvertTo-NormalizedVersion (Get-MsiProductVersion -Path $TwoPxeInstaller.FullName)
                    if (-not $TwoPxeMsiVersion -or $TwoPxeMsiVersion -lt [version]'4.0.0.0') {
                        throw "The 2PXE MSI version '$TwoPxeMsiVersion' is not a valid version 4.0 or later."
                    }
                    if (Test-InstallNeeded -Title $p.Title -Msi $TwoPxeInstaller -InstalledApps $TwoPxeApps) { $p.Status = 'Update' }
                    else { $p.Status = 'Up to date' }
                }
                catch {
                    Write-Log "2PXE update failed: $($_.Exception.Message)" Error
                    $p.Status = 'Failed'; $note = $_.Exception.Message
                }
            }
        }
    }
    Add-ProductRow $p
    if ($note) { Set-ProductStatus $p $p.Status $note }

    # --- iPXE Anywhere Web Service (0.4.0) from the separate iPXEAnywhereWS archive ---
    $p = New-Product -Name 'iPXE WS' -Kind 'iPXEWS' -Title '2Pint Software iPXE Anywhere Web Service'
    $p.Service = 'iPXEWS'; $p.LogFile = 'iPXEWSInstall.log'
    $WsApps = @($installedApps | Where-Object { $_.DisplayName -like '2Pint Software iPXE Anywhere Web Service*' })
    $WsInstalled = $WsApps |
        Where-Object { ConvertTo-NormalizedVersion $_.DisplayVersion } |
        Sort-Object -Property @{ Expression = { ConvertTo-NormalizedVersion $_.DisplayVersion }; Descending = $true } |
        Select-Object -First 1
    $p.InstalledApps = $WsApps
    $note = ''
    if ($WsApps.Count -eq 0) {
        Write-Log 'iPXE Anywhere Web Service is not installed. Skipping update.'
        $p.Status = 'Not installed'
    }
    elseif (-not $WsInstalled) {
        Write-Log 'Could not determine the installed iPXE Anywhere Web Service version. Skipping update.' Warn
        $p.Installed = $true
        $p.Status = 'Unknown version'
    }
    else {
        $p.Installed = $true
        $p.Title = $WsInstalled.DisplayName
        $p.InstalledVersion = [string](ConvertTo-NormalizedVersion $WsInstalled.DisplayVersion)
        $WsZip = Get-ChildItem -Path $sourceFolder -Filter 'iPXEAnywhereWS-*.zip' -File |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $WsZip) {
            Write-Log "No iPXEAnywhereWS zip files found in source folder: $sourceFolder. Skipping update." Warn
            $p.Status = 'No package'
        }
        else {
            try {
                Write-Log "Latest iPXE Anywhere Web Service zip file found: $($WsZip.Name)"
                Set-Status "Extracting $($WsZip.Name)..." $Theme.Accent
                $WsTargetFolder = Join-Path -Path (Join-Path $sourceFolder 'iPXEWS\Extracted') -ChildPath ([guid]::NewGuid().ToString())
                $p.ZipPath = $WsZip.FullName; $p.ExtractFolder = $WsTargetFolder
                Expand-Archive -Path $WsZip.FullName -DestinationPath $WsTargetFolder -Force -ErrorAction Stop
                $WsInstallers = @(Get-ChildItem -Path $WsTargetFolder -Filter 'TwoPint.iPXEAnywhere.WebService.Installer*.msi' -File -Recurse)
                if ($WsInstallers.Count -ne 1) {
                    throw "Expected one iPXE Anywhere Web Service MSI in the selected archive; found $($WsInstallers.Count)."
                }
                $WsInstaller = $WsInstallers[0]
                Unblock-File -Path $WsInstaller.FullName -ErrorAction Stop
                Set-ProductMsi $p $WsInstaller
                if (Test-InstallNeeded -Title $p.Title -Msi $WsInstaller -InstalledApps $WsApps) { $p.Status = 'Update' }
                else { $p.Status = 'Up to date' }
            }
            catch {
                Write-Log "iPXE Anywhere Web Service update failed: $($_.Exception.Message)" Error
                $p.Status = 'Failed'; $note = $_.Exception.Message
            }
        }
    }
    Add-ProductRow $p
    if ($note) { Set-ProductStatus $p $p.Status $note }

    # --- DeployR (processed last) ---
    $p = New-Product -Name 'DeployR' -Kind 'DeployR' -Title '2Pint Software DeployR'
    $p.Installed = $InstalledFlags['2Pint Software DeployR']
    $p.InstalledApps = $installedApps
    $note = ''
    if (-not $p.Installed) {
        Write-Log 'DeployR is not installed. Skipping update.'
        $p.Status = 'Not installed'
    }
    else {
        $p.InstalledVersion = Get-InstalledVersionText -Title $p.Title -InstalledApps $installedApps
        Write-Log 'DeployR is installed. Looking for the latest DeployR update...'
        $DeployRZip = Get-ChildItem -Path $sourceFolder -Filter 'DeployR-*.zip' -File |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($DeployRZip) {
            try {
                Write-Log "Latest DeployR zip file found: $($DeployRZip.Name)"
                Set-Status "Extracting $($DeployRZip.Name)..." $Theme.Accent
                $DeployRTargetFolder = Join-Path -Path (Join-Path $sourceFolder 'DeployR\Extracted') -ChildPath ([guid]::NewGuid().ToString())
                $p.ZipPath = $DeployRZip.FullName; $p.ExtractFolder = $DeployRTargetFolder
                Expand-Archive -Path $DeployRZip.FullName -DestinationPath $DeployRTargetFolder -Force -ErrorAction Stop
                $DeployRNestedZips = @(Get-ChildItem -Path $DeployRTargetFolder -Filter '*.zip' -File -Recurse)
                foreach ($DeployRNestedZip in $DeployRNestedZips) {
                    $DeployRNestedDestination = Join-Path -Path $DeployRNestedZip.DirectoryName -ChildPath $DeployRNestedZip.BaseName
                    Expand-Archive -Path $DeployRNestedZip.FullName -DestinationPath $DeployRNestedDestination -Force -ErrorAction Stop
                }
                $DeployRInstallers = @(Get-ChildItem -Path $DeployRTargetFolder -Filter '*DeployR*.msi' -File -Recurse |
                    Where-Object { $_.Name -notmatch 'Community|Client' })
                if ($DeployRInstallers.Count -ne 1) {
                    throw "Expected one DeployR server MSI in the selected archive; found $($DeployRInstallers.Count)."
                }
                $DeployRInstaller = $DeployRInstallers[0]
                Unblock-File -Path $DeployRInstaller.FullName -ErrorAction Stop
                Set-ProductMsi $p $DeployRInstaller
                if (Test-InstallNeeded -Title $p.Title -Msi $DeployRInstaller -InstalledApps $installedApps) { $p.Status = 'Update' }
                else { $p.Status = 'Up to date' }
            }
            catch {
                Write-Log "DeployR update failed: $($_.Exception.Message)" Error
                $p.Status = 'Failed'; $note = $_.Exception.Message
            }
        }
        else {
            Write-Log "No DeployR zip files found in source folder: $sourceFolder. Skipping update." Warn
            $p.Status = 'No package'
        }
    }
    Add-ProductRow $p
    if ($note) { Set-ProductStatus $p $p.Status $note }

    Sort-ProductRows

    # UpgradeCode check (0.4.0): the MSI must belong to the installed product
    $script:UpgradeCodeMap = Get-UpgradeCodeMap
    foreach ($p in @($script:Products | Where-Object { $_.Status -eq 'Update' })) { [void](Test-ProductUpgradeCode $p) }

    $pending = @($script:Products | Where-Object { $_.Status -eq 'Update' }).Count
    if ($pending -gt 0) {
        $tail = if ($script:IsAdmin) { '' } else { 'Restart as administrator to install.' }
        Set-Status "$pending update$(if ($pending -ne 1) { 's' }) available. $tail" $Theme.Accent
        Write-Log "Analyze finished: $pending update(s) available." Success
    }
    else {
        Set-Status 'Nothing to update.' $Theme.Ok
        Write-Log 'Analyze finished: nothing to update.' Success
    }
}

# ---------------------------------------------------------------------------
# Install (original script from "Close Event Viewer" to the end)
# ---------------------------------------------------------------------------
function Install-StifleRComponent {
    param($Product)
    # Same check as the original, right before installing
    if (-not (Test-InstallNeeded -Title $Product.Title -Msi $Product.Msi -InstalledApps $Product.InstalledApps)) {
        Set-ProductStatus $Product 'Skipped'
        return
    }
    Set-ProductStatus $Product 'Installing'
    Set-Status "Installing $($Product.Name)..." $Theme.Accent
    Write-Log "$($Product.Name) is installed. Installing $($Product.Name) update..."
    $Install = Start-Process -FilePath "msiexec.exe" -ArgumentList "/i `"$($Product.Msi.FullName)`" /qb! /l*v C:\Windows\Temp\$($Product.LogFile)" -NoNewWindow -PassThru
    $null = $Install.Handle
    $ExitCode = Wait-ProcessWithUi $Install
    if ($ExitCode -eq 0) {
        if ($Product.Service) {
            Write-Log "$($Product.Name) update installed successfully. Starting Service" Success
            try {
                Set-Service -Name $Product.Service -StartupType Automatic -ErrorAction Stop
                Start-Service -Name $Product.Service -ErrorAction Stop
                Write-Log "Service $($Product.Service) started." Success
            }
            catch { Write-Log "Service $($Product.Service): $($_.Exception.Message)" Error }
        }
        else {
            Write-Log "$($Product.Name) update installed successfully." Success
        }
        Set-ProductStatus $Product 'Done'
    }
    else {
        Write-Log "$($Product.Name) update installation failed with exit code: $ExitCode. See C:\Windows\Temp\$($Product.LogFile)" Error
        Set-ProductStatus $Product 'Failed' "Exit code $ExitCode"
    }
}

function Get-ServiceStartMode {
    # 'Automatic', 'AutomaticDelayedStart', 'Manual', 'Disabled' or $null (service missing)
    param([string]$Name)
    $svc = Get-CimInstance -ClassName Win32_Service -Filter "Name='$Name'" -ErrorAction SilentlyContinue
    if (-not $svc) { return $null }
    switch ($svc.StartMode) {
        'Auto' { if ($svc.DelayedAutoStart) { 'AutomaticDelayedStart' } else { 'Automatic' } }
        'Manual' { 'Manual' }
        'Disabled' { 'Disabled' }
        default { [string]$svc.StartMode }
    }
}

function Restore-ServiceStartMode {
    # The installer may reset the start type; put back what the admin had before the update
    param([string]$Name, [string]$Before, [string]$Product)
    if (-not $Before) { return }
    $after = Get-ServiceStartMode $Name
    if ($after -and $after -ne $Before) {
        try {
            Set-Service -Name $Name -StartupType $Before -ErrorAction Stop
            Write-Log "$Product`: the installer changed the $Name start type ($Before -> $after) - restored to $Before." Warn
        }
        catch { Write-Log "$Product`: could not restore the $Name start type to $Before`: $($_.Exception.Message)" Error }
    }
}

function Install-TwoPxe {
    param($Product)
    try {
        if (-not (Test-InstallNeeded -Title $Product.Title -Msi $Product.Msi -InstalledApps $Product.InstalledApps)) {
            Set-ProductStatus $Product 'Skipped'
            return
        }
        Set-ProductStatus $Product 'Installing'
        Set-Status 'Installing 2PXE...' $Theme.Accent
        $startModeBefore = Get-ServiceStartMode '2PXE'
        Write-Log "Installing 2PXE update: $($Product.Msi.Name)"
        $TwoPxeInstall = Start-Process -FilePath 'msiexec.exe' -ArgumentList "/i `"$($Product.Msi.FullName)`" /qb! /norestart /l*v C:\Windows\Temp\2PXEInstall.log" -NoNewWindow -PassThru -ErrorAction Stop
        $null = $TwoPxeInstall.Handle
        $ExitCode = Wait-ProcessWithUi $TwoPxeInstall
        if ($ExitCode -in @(0, 3010, 1641)) { Restore-ServiceStartMode -Name '2PXE' -Before $startModeBefore -Product '2PXE' }
        if ($ExitCode -in @(0, 3010, 1641)) {
            if ($ExitCode -ne 0) {
                Write-Log '2PXE update installed successfully.' Success
                Write-Log 'A restart is required to complete the 2PXE update.' Warn
                Set-ProductStatus $Product 'Restart needed'
            }
            else {
                try {
                    Start-Service -Name '2PXE' -ErrorAction Stop
                    Write-Log '2PXE update installed successfully and the 2PXE service started.' Success
                    Set-ProductStatus $Product 'Done'
                }
                catch {
                    Write-Log "2PXE update installed, but the 2PXE service failed to start: $($_.Exception.Message)" Error
                    Set-ProductStatus $Product 'Done' 'Service failed to start'
                }
            }
        }
        else {
            Write-Log "2PXE update installation failed with exit code: $ExitCode. See C:\Windows\Temp\2PXEInstall.log" Error
            Set-ProductStatus $Product 'Failed' "Exit code $ExitCode"
        }
    }
    catch {
        Write-Log "2PXE update failed: $($_.Exception.Message)" Error
        Set-ProductStatus $Product 'Failed' $_.Exception.Message
    }
}

function Install-IpxeWs {
    # Same pattern as 2PXE: /norestart, 0/3010/1641 = success, then start the iPXEWS service
    param($Product)
    try {
        if (-not (Test-InstallNeeded -Title $Product.Title -Msi $Product.Msi -InstalledApps $Product.InstalledApps)) {
            Set-ProductStatus $Product 'Skipped'
            return
        }
        Set-ProductStatus $Product 'Installing'
        Set-Status 'Installing iPXE Anywhere Web Service...' $Theme.Accent
        $startModeBefore = Get-ServiceStartMode $Product.Service
        Write-Log "Installing iPXE Anywhere Web Service update: $($Product.Msi.Name)"
        $WsInstall = Start-Process -FilePath 'msiexec.exe' -ArgumentList "/i `"$($Product.Msi.FullName)`" /qb! /norestart /l*v C:\Windows\Temp\$($Product.LogFile)" -NoNewWindow -PassThru -ErrorAction Stop
        $null = $WsInstall.Handle
        $ExitCode = Wait-ProcessWithUi $WsInstall
        if ($ExitCode -in @(0, 3010, 1641)) { Restore-ServiceStartMode -Name $Product.Service -Before $startModeBefore -Product 'iPXE WS' }
        if ($ExitCode -in @(0, 3010, 1641)) {
            if ($ExitCode -ne 0) {
                Write-Log 'iPXE Anywhere Web Service update installed successfully.' Success
                Write-Log 'A restart is required to complete the iPXE Anywhere Web Service update.' Warn
                Set-ProductStatus $Product 'Restart needed'
            }
            else {
                try {
                    Start-Service -Name $Product.Service -ErrorAction Stop
                    Write-Log "iPXE Anywhere Web Service update installed successfully and the $($Product.Service) service started." Success
                    Set-ProductStatus $Product 'Done'
                }
                catch {
                    Write-Log "iPXE Anywhere Web Service update installed, but the $($Product.Service) service failed to start: $($_.Exception.Message)" Error
                    Set-ProductStatus $Product 'Done' 'Service failed to start'
                }
            }
        }
        else {
            Write-Log "iPXE Anywhere Web Service update installation failed with exit code: $ExitCode. See C:\Windows\Temp\$($Product.LogFile)" Error
            Set-ProductStatus $Product 'Failed' "Exit code $ExitCode"
        }
    }
    catch {
        Write-Log "iPXE Anywhere Web Service update failed: $($_.Exception.Message)" Error
        Set-ProductStatus $Product 'Failed' $_.Exception.Message
    }
}

function Get-DeployRFileHolders {
    <# PowerShell processes (pwsh, powershell, ISE) with files loaded from the DeployR install folder. #>
    param($Product)
    $loc = ($Product.InstalledApps | Where-Object { $_.DisplayName -eq $Product.Title -and $_.InstallLocation } | Select-Object -First 1).InstallLocation
    if (-not $loc) { $loc = 'C:\Program Files\2Pint Software\DeployR\' }
    $loc = $loc.TrimEnd('\') + '\'
    foreach ($proc in @(Get-Process -Name pwsh, powershell, powershell_ise -ErrorAction SilentlyContinue)) {
        try { $files = @($proc.Modules | Where-Object { $_.FileName -and $_.FileName.StartsWith($loc, [StringComparison]::OrdinalIgnoreCase) }) }
        catch { $files = @() }
        if ($files.Count) {
            $started = try { $proc.StartTime.ToString('yyyy-MM-dd HH:mm') } catch { '?' }
            [pscustomobject]@{ Id = $proc.Id; Name = $proc.ProcessName; Start = $started; Self = ($proc.Id -eq $PID) }
        }
    }
}

function Install-DeployR {
    param($Product, [string]$BootImageId, [string]$GenerateScriptPath, [int]$RegenerateDelaySeconds, [bool]$SkipRegenerate)
    try {
        if (-not (Test-InstallNeeded -Title $Product.Title -Msi $Product.Msi -InstalledApps $Product.InstalledApps)) {
            Set-ProductStatus $Product 'Skipped'
            return
        }
        # 0.5.5: a PowerShell process that loaded DeployR.Utility keeps DeployR files locked; the installer then
        # asks to close "PowerShell 7" - which can be the window UpdateR runs in. Check first instead of starting msiexec.
        $holders = @(Get-DeployRFileHolders $Product)
        if ($holders.Count) {
            $self = $holders | Where-Object { $_.Self }
            $list = ($holders | ForEach-Object { "  - $($_.Name) PID $($_.Id), started $($_.Start)$(if ($_.Self) { '  <- this UpdateR window' })" }) -join "`r`n"
            $how = if ($self) {
                "UpdateR itself runs in a PowerShell process that loaded DeployR.Utility earlier (e.g. a console started with .\2Pint-UpdateR.ps1 in a session that used DeployR before). " +
                "Close that PowerShell window completely and start UpdateR in a new process:`r`n`r`n  pwsh -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
            } else { 'Close these PowerShell windows, then click Update again.' }
            Write-Log "DeployR not installed: PowerShell process(es) have DeployR files loaded: $(($holders | ForEach-Object { "PID $($_.Id)" }) -join ', ')." Error
            [void](Show-UpdateRDialog -Title 'DeployR files are in use' -Kind Warning -Message "These processes have DeployR files loaded, so the DeployR installer would have to close them:`r`n$list`r`n`r`n$how")
            Set-ProductStatus $Product 'Skipped' 'DeployR files in use by a PowerShell process - see the activity log'
            return
        }
        $DeployRLogViewerProcesses = @(Get-Process -Name 'TwoPint.DeployR.LogViewer' -ErrorAction SilentlyContinue)
        foreach ($DeployRLogViewerProcess in $DeployRLogViewerProcesses) {
            Write-Log "Closing DeployR Log Viewer (PID $($DeployRLogViewerProcess.Id))"
            Stop-Process -Id $DeployRLogViewerProcess.Id -Force -ErrorAction Stop
        }
        Set-ProductStatus $Product 'Installing'
        Set-Status 'Installing DeployR...' $Theme.Accent
        Write-Log "Installing DeployR update: $($Product.Msi.Name)"
        $DeployRInstall = Start-Process -FilePath 'msiexec.exe' -ArgumentList "/i `"$($Product.Msi.FullName)`" /qb! /norestart MSIRESTARTMANAGERCONTROL=0 MSIRMSHUTDOWN=1 /l*v C:\Windows\Temp\DeployRInstall.log" -NoNewWindow -PassThru -ErrorAction Stop
        $null = $DeployRInstall.Handle
        $ExitCode = Wait-ProcessWithUi $DeployRInstall
        if ($ExitCode -in @(0, 3010, 1641)) {
            Write-Log 'DeployR update installed successfully.' Success
            if ($ExitCode -ne 0) {
                Write-Log "A restart is required to complete the DeployR update. Restart, then regenerate boot image $BootImageId (Generate.ps1 -Id $BootImageId -Regenerate)." Warn
                Set-ProductStatus $Product 'Restart needed'
            }
            else {
                Set-Service -Name DeployRService -StartupType Automatic -ErrorAction Stop
                Start-Service -Name DeployRService -ErrorAction Stop
                Set-ProductStatus $Product 'Done'

                if ($SkipRegenerate) {
                    Write-Log 'SkipRegenerate specified, not regenerating the boot image.' Warn
                }
                else {
                    Write-Log "Waiting $RegenerateDelaySeconds seconds for DeployR to settle before regenerating the boot image..."
                    for ($i = $RegenerateDelaySeconds; $i -gt 0; $i--) {
                        Set-Status "Waiting for DeployR to settle: $i s before boot image regeneration..." $Theme.Accent
                        for ($t = 0; $t -lt 10; $t++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
                    }
                    [void](Invoke-BootImageRegeneration -BootImageId $BootImageId -GenerateScriptPath $GenerateScriptPath)
                }
            }
        }
        else {
            Write-Log "DeployR update installation failed with exit code: $ExitCode. See C:\Windows\Temp\DeployRInstall.log" Error
            Set-ProductStatus $Product 'Failed' "Exit code $ExitCode"
        }
    }
    catch {
        Write-Log "DeployR update failed: $($_.Exception.Message)" Error
        if ($Product.Status -eq 'Installing') { Set-ProductStatus $Product 'Failed' $_.Exception.Message }
    }
}

# ---------------------------------------------------------------------------
# Remote mode (1.0.0)
#   With servers listed in the setup, every step runs on those servers over PowerShell Remoting (WinRM,
#   default Windows PowerShell 5.1 endpoint, current account / Kerberos). Zips are downloaded once on this
#   computer and copied into the session. The engine below runs ON THE SERVER and is Windows PowerShell 5.1
#   compatible. It reports progress through the Information stream ("LEVEL|message") and returns its result
#   objects (T = 'Result') at the end.
#   Differences to local mode: msiexec /qn /norestart for every product (no one sees a UI in a remote session,
#   and a reboot would cut the session); Event Viewer / Config Editor / DeployR Log Viewer on the server are
#   NOT closed by UpdateR (they may belong to another user's RDP session) - they are listed as a warning.
# ---------------------------------------------------------------------------
$RemoteStaging = 'C:\ProgramData\2Pint-UpdateR\Staging'

$RemoteEngine = {
    param([string]$Mode, $Data)
    $ErrorActionPreference = 'Continue'
    $ProgressPreference = 'SilentlyContinue'

    function Log([string]$Message, [string]$Level = 'Info') { Write-Information -MessageData "$Level|$Message" -InformationAction Continue }

    function Norm([string]$Text) {
        try { $v = [version]$Text; return New-Object System.Version($v.Major, $v.Minor, [Math]::Max($v.Build, 0), [Math]::Max($v.Revision, 0)) }
        catch { return $null }
    }

    function Get-MsiProp([string]$Path, [string]$Name) {
        $i = $null; $d = $null; $v = $null; $r = $null
        try {
            $i = New-Object -ComObject WindowsInstaller.Installer
            $d = $i.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $i, @($Path, 0))
            $v = $d.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $d, @("SELECT Value FROM Property WHERE Property = '$Name'"))
            [void]$v.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $v, $null)
            $r = $v.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $v, $null)
            $val = if ($r) { $r.GetType().InvokeMember('StringData', 'GetProperty', $null, $r, 1) } else { $null }
            [void]$v.GetType().InvokeMember('Close', 'InvokeMethod', $null, $v, $null)
            return $val
        }
        catch { return $null }
        finally {
            foreach ($o in @($r, $v, $d, $i)) { if ($null -ne $o) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($o) } }
            [GC]::Collect(); [GC]::WaitForPendingFinalizers()
        }
    }

    function Get-Apps {
        # Same registry read and filters as Get-InstalledApps in the original script
        $paths = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        $all = Get-ItemProperty -Path $paths -ErrorAction SilentlyContinue | Where-Object {
            $_.PSObject.Properties['DisplayName'] -and $_.PSObject.Properties['UninstallString'] -and $_.DisplayName -and $_.UninstallString
        } | Select-Object DisplayName, DisplayVersion, InstallDate, InstallLocation, @{ Name = 'ProductCode'; Expression = { $_.PSChildName } }
        $all | Where-Object { $_.InstallDate } | Group-Object DisplayName | ForEach-Object { $_.Group | Sort-Object InstallDate -Descending | Select-Object -First 1 } |
            Where-Object { $_.DisplayName -notmatch ' - Shared framework' -and $_.DisplayName -notmatch 'SDK' -and $_.DisplayName -notmatch 'AppHost' }
    }

    function Test-Inst($Apps, [string]$Title) { [bool]($Apps | Where-Object { $_.DisplayName -match [regex]::Escape($Title) -or $_.DisplayName -like "*$Title*" }) }

    function Get-Matched($Apps, [string]$Title) {
        $m = @($Apps | Where-Object { $_.DisplayName -eq $Title })
        if ($m.Count -eq 0) { $m = @($Apps | Where-Object { $_.DisplayName -like "*$Title*" }) }
        return , $m
    }

    function Get-InstVer($Apps, [string]$Title) {
        $v = Get-Matched $Apps $Title | ForEach-Object { Norm $_.DisplayVersion } | Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1
        if ($v) { return [string]$v } else { return '-' }
    }

    function Test-Need($Apps, [string]$Title, [string]$Msi, [bool]$Force) {
        # Test-InstallNeeded of the original script
        if (-not $Msi) { Log "No $Title MSI found in the extracted files. Skipping update." 'Warn'; return $false }
        $iv = Get-Matched $Apps $Title | ForEach-Object { Norm $_.DisplayVersion } | Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1
        $mv = Norm (Get-MsiProp $Msi 'ProductVersion')
        if (-not $mv -or -not $iv) { Log "Could not compare versions for $Title (MSI: '$mv', installed: '$iv'). Installing anyway." 'Warn'; return $true }
        if ($Force) { Log "$Title installed $iv, MSI $mv. -Force specified, installing."; return $true }
        if ($mv -gt $iv) { Log "$Title installed $iv, MSI $mv is newer. Updating."; return $true }
        Log "$Title installed $iv, MSI $mv is not newer. Skipping update." 'Warn'
        return $false
    }

    function ConvertTo-Packed([string]$Guid) {
        $g = $Guid.Trim('{}').Replace('-', '').ToUpperInvariant()
        if ($g.Length -ne 32) { return $null }
        $rev = { param($t) -join ($t.ToCharArray()[($t.Length - 1)..0]) }
        $p = (& $rev $g.Substring(0, 8)) + (& $rev $g.Substring(8, 4)) + (& $rev $g.Substring(12, 4))
        for ($i = 16; $i -lt 32; $i += 2) { $p += $g[$i + 1]; $p += $g[$i] }
        return $p
    }
    function ConvertFrom-Packed([string]$Packed) {
        if ($Packed.Length -ne 32) { return $null }
        $rev = { param($t) -join ($t.ToCharArray()[($t.Length - 1)..0]) }
        $g = (& $rev $Packed.Substring(0, 8)) + (& $rev $Packed.Substring(8, 4)) + (& $rev $Packed.Substring(12, 4))
        for ($i = 16; $i -lt 32; $i += 2) { $g += $Packed[$i + 1]; $g += $Packed[$i] }
        return '{' + $g.Substring(0, 8) + '-' + $g.Substring(8, 4) + '-' + $g.Substring(12, 4) + '-' + $g.Substring(16, 4) + '-' + $g.Substring(20, 12) + '}'
    }
    function Test-UpgradeCode($Apps, $Rec) {
        $map = @{}
        $root = 'HKLM:\SOFTWARE\Classes\Installer\UpgradeCodes'
        if (Test-Path $root) {
            foreach ($k in Get-ChildItem $root -ErrorAction SilentlyContinue) {
                $uc = ConvertFrom-Packed $k.PSChildName
                foreach ($vn in $k.GetValueNames()) { if ($vn) { $map[$vn] = $uc } }
            }
        }
        $msiUc = Get-MsiProp $Rec.MsiPath 'UpgradeCode'
        $m = Get-Matched $Apps $Rec.Title
        if ($m.Count -eq 0) { $m = @($Apps | Where-Object { $_.DisplayName -like "*$($Rec.Title)*" }) }
        $inst = @($m | ForEach-Object { if ($_.ProductCode -match '^\{[0-9A-Fa-f\-]{36}\}$') { $map[(ConvertTo-Packed $_.ProductCode)] } } | Where-Object { $_ } | Select-Object -Unique)
        if (-not $msiUc -or $inst.Count -eq 0) { Log "$($Rec.Name): UpgradeCode could not be compared (MSI: '$msiUc', installed: '$($inst -join ', ')'). Not blocked." 'Warn'; return }
        if ($inst -contains $msiUc) { Log "$($Rec.Name): UpgradeCode $msiUc matches the installed product." 'Success'; return }
        $Rec.Status = 'Wrong package'
        $Rec.Note = "MSI UpgradeCode $msiUc does not match the installed product ($($inst -join ', ')). Not an in-place upgrade - blocked."
        Log "$($Rec.Name): $($Rec.Note)" 'Error'
    }

    function Expand-WithNested([string]$Zip, [string]$Dest) {
        Expand-Archive -Path $Zip -DestinationPath $Dest -Force -ErrorAction Stop
        foreach ($nz in @(Get-ChildItem -Path $Dest -Filter '*.zip' -File -Recurse)) {
            Expand-Archive -Path $nz.FullName -DestinationPath (Join-Path $nz.DirectoryName $nz.BaseName) -Force -ErrorAction Stop
        }
    }

    function New-Rec([string]$Name, [string]$Kind, [string]$Title) {
        @{ Name = $Name; Kind = $Kind; Title = $Title; Installed = $false; InstalledVersion = '-'; MsiPath = $null; MsiVersion = '-'
           FileName = '-'; Status = 'Not installed'; Note = ''; Service = $null; LogFile = $null; ZipPath = $null; ExtractFolder = $null }
    }
    function Set-RecMsi($Rec, [string]$Msi) {
        if (-not $Msi) { return }
        $Rec.MsiPath = $Msi; $Rec.FileName = Split-Path $Msi -Leaf
        $v = Get-MsiProp $Msi 'ProductVersion'; $Rec.MsiVersion = if ($v) { [string]$v } else { '?' }
    }

    function Get-StartMode([string]$Name) {
        $s = Get-CimInstance Win32_Service -Filter "Name='$Name'" -ErrorAction SilentlyContinue
        if (-not $s) { return $null }
        switch ($s.StartMode) { 'Auto' { if ($s.DelayedAutoStart) { 'AutomaticDelayedStart' } else { 'Automatic' } } default { [string]$s.StartMode } }
    }
    function Restore-StartMode([string]$Name, [string]$Before, [string]$Product) {
        if (-not $Before) { return }
        $after = Get-StartMode $Name
        if ($after -and $after -ne $Before) {
            try {
                if ($Before -eq 'AutomaticDelayedStart') { & sc.exe config $Name start= delayed-auto | Out-Null }
                else { Set-Service -Name $Name -StartupType $Before -ErrorAction Stop }
                Log "${Product}: the installer changed the $Name start type ($Before -> $after) - restored to $Before." 'Warn'
            }
            catch { Log "${Product}: could not restore the $Name start type: $($_.Exception.Message)" 'Error' }
        }
    }

    function Invoke-Msi([string]$Msi, [string]$LogFile, [string]$Extra = '') {
        $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList "/i `"$Msi`" /qn /norestart $Extra /l*v C:\Windows\Temp\$LogFile" -Wait -PassThru
        return $p.ExitCode
    }

    function Find-Pwsh {
        $c = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
        if (Test-Path $c) { return $c }
        $g = Get-Command pwsh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($g) { return $g.Source }
        return $null
    }
    function Find-Module {
        $c = 'C:\Program Files\2Pint Software\DeployR\Client\PSModules\DeployR.Utility\DeployR.Utility.psd1'
        if (Test-Path $c) { return $c }
        $root = Join-Path $env:ProgramFiles '2Pint Software'
        if (Test-Path $root) { $h = Get-ChildItem $root -Recurse -Depth 6 -File -Filter 'DeployR.Utility.psd1' -ErrorAction SilentlyContinue | Select-Object -First 1; if ($h) { return $h.FullName } }
        return $null
    }
    function Get-ServerPasscode([string]$Passcode) {
        if ($Passcode) { return @{ P = $Passcode; S = 'Install dialog in UpdateR' } }
        $reg = 'HKLM:\SOFTWARE\2Pint Software\DeployR\GeneralSettings'
        if (Test-Path $reg) { $v = (Get-Item $reg).GetValue('ClientPasscode'); if ($v) { return @{ P = $v; S = 'registry on the server (ClientPasscode)' } } }
        elseif (Test-Path 'D:\DeployRPasscode.txt') { $v = (Get-Content 'D:\DeployRPasscode.txt' -Raw).Trim(); if ($v) { return @{ P = $v; S = 'D:\DeployRPasscode.txt on the server' } } }
        return @{ P = $null; S = $null }
    }

    function Invoke-Child([string]$ChildMode, [string]$Passcode, [string]$ChildScript, [string]$Generate, [string]$BootImageId) {
        # Same helper process as in local mode (pwsh imports DeployR.Utility, Connect-DeployR, then test or Generate.ps1)
        $pwsh = Find-Pwsh
        if (-not $pwsh) { return @{ Ok = $false; Message = 'PowerShell 7 (pwsh.exe) not found on the server' } }
        $module = Find-Module
        if (-not $module) { return @{ Ok = $false; Message = 'DeployR.Utility module not found on the server' } }
        $result = Join-Path $env:TEMP ('UpdateR-' + [guid]::NewGuid().ToString() + '.txt')
        $psi = New-Object System.Diagnostics.ProcessStartInfo($pwsh)
        $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ' + [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($ChildScript))
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.EnvironmentVariables['UPDATER_MODE'] = $ChildMode
        $psi.EnvironmentVariables['UPDATER_MODULE'] = $module
        $psi.EnvironmentVariables['UPDATER_PASSCODE'] = $Passcode
        $psi.EnvironmentVariables['UPDATER_RESULT'] = $result
        $psi.EnvironmentVariables['UPDATER_GENERATE'] = [string]$Generate
        $psi.EnvironmentVariables['UPDATER_BOOTIMAGE'] = [string]$BootImageId
        try {
            $proc = [System.Diagnostics.Process]::Start($psi)
            $outTask = $proc.StandardOutput.ReadToEndAsync(); $errTask = $proc.StandardError.ReadToEndAsync()
            $proc.WaitForExit()
            $out = ($outTask.Result + "`n" + $errTask.Result) -split "`r?`n" | Where-Object { $_.Trim() }
            if ($ChildMode -eq 'Regenerate' -and $out) { foreach ($l in @($out | Select-Object -Last 25)) { Log "  Generate.ps1: $l" } }
            $line = if (Test-Path $result) { (Get-Content $result -Raw).Trim() } else { '' }
        }
        finally { Remove-Item $result -Force -ErrorAction SilentlyContinue }
        $parts = $line -split '\|', 2
        switch ($parts[0]) {
            'OK' { return @{ Ok = $true; Items = [int]$parts[1]; Message = '' } }
            'EXIT' { return @{ Ok = ([int]$parts[1] -eq 0); Message = "Generate.ps1 exited with code $($parts[1])" } }
            'ERROR' { return @{ Ok = $false; Message = $parts[1] } }
            default { return @{ Ok = $false; Message = "helper process exited with code $($proc.ExitCode) and no result" } }
        }
    }

    function Get-UiProcessesWarning {
        $list = @(Get-CimInstance Win32_Process -Filter "Name = 'mmc.exe' OR Name = 'eventvwr.exe' OR Name = 'TwoPint.ConfigEditor.Wpf.exe' OR Name = 'TwoPint.DeployR.LogViewer.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'mmc.exe' -or $_.CommandLine -match '(?i)\beventvwr\.msc\b' })
        foreach ($p in $list) {
            $owner = try { $o = Invoke-CimMethod -InputObject $p -MethodName GetOwner -ErrorAction Stop; "$($o.Domain)\$($o.User)" } catch { '?' }
            Log "Open on the server (not closed by UpdateR): $($p.Name) PID $($p.ProcessId), user $owner - the installer may close it or ask for a restart." 'Warn'
        }
    }

    switch ($Mode) {
        'Inventory' {
            $apps = @(Get-Apps)
            [pscustomobject]@{ T = 'Result'; Apps = $apps; Pwsh = (Find-Pwsh); Module = (Find-Module); Computer = $env:COMPUTERNAME }
        }

        'Prepare' {
            # Staging folder; old extracted files from earlier runs are removed (zips are kept)
            New-Item -ItemType Directory -Path $Data.Staging -Force | Out-Null
            foreach ($sub in 'StifleR', '2PXE', 'iPXEWS', 'DeployR') {
                $x = Join-Path (Join-Path $Data.Staging $sub) 'Extracted'
                if (Test-Path $x) { Remove-Item $x -Recurse -Force -ErrorAction SilentlyContinue }
            }
            $files = @{}
            foreach ($f in @(Get-ChildItem $Data.Staging -Filter '*.zip' -File -ErrorAction SilentlyContinue)) { $files[$f.Name] = $f.Length }
            [pscustomobject]@{ T = 'Result'; Files = $files }
        }

        'Analyze' {
            $apps = @(Get-Apps)
            $force = [bool]$Data.Force
            $recs = New-Object System.Collections.Generic.List[object]

            # StifleR (masks of the original script)
            $sList = @(
                @{ Name = 'StifleR Server'; Title = '2Pint Software StifleR Server'; Mask = '*Server*.msi'; Service = 'StifleRServer'; Log = 'StifleRServerInstall.log' }
                @{ Name = 'StifleR Dashboards'; Title = '2Pint Software StifleR Dashboards'; Mask = '*Dashboard*.msi'; Service = $null; Log = 'StifleRDashboardInstall.log' }
                @{ Name = 'StifleR WMI Agent'; Title = '2Pint Software StifleR WmiAgent'; Mask = '*WMI*.msi'; Service = 'StifleRWmiAgent'; Log = 'WMIAgentInstall.log' }
                @{ Name = 'StifleR ActionHub'; Title = '2Pint Software StifleR ActionHub'; Mask = '*ActionHub*.msi'; Service = 'StifleRActionHub'; Log = 'StifleRActionHubInstall.log' }
                @{ Name = 'StifleR Beacon'; Title = '2Pint Software StifleR Beacon'; Mask = '*Beacon*.msi'; Service = 'StifleRBeacon'; Log = 'StifleRBeaconInstall.log' })
            $anyS = @($sList | Where-Object { Test-Inst $apps $_.Title }).Count -gt 0
            $sMsis = @(); $sEx = $null
            if ($anyS -and $Data.Zips.stifler) {
                $sEx = Join-Path $Data.Staging 'StifleR\Extracted'
                try {
                    Log "Extracting $(Split-Path $Data.Zips.stifler -Leaf)..."
                    Expand-WithNested $Data.Zips.stifler $sEx
                    $sMsis = @(Get-ChildItem $sEx -Filter '*.msi' -File -Recurse | Sort-Object Name)
                }
                catch { Log "StifleR zip could not be extracted: $($_.Exception.Message)" 'Error' }
            }
            elseif ($anyS) { Log 'No StifleR zip for this server - StifleR part skipped.' 'Warn' }
            foreach ($s in $sList) {
                $r = New-Rec $s.Name 'StifleR' $s.Title
                $r.Service = $s.Service; $r.LogFile = $s.Log
                if (Test-Inst $apps $s.Title) {
                    $r.Installed = $true
                    $r.InstalledVersion = Get-InstVer $apps $s.Title
                    $msi = $sMsis | Where-Object { $_.Name -like $s.Mask } | Select-Object -First 1
                    if ($msi) { Set-RecMsi $r $msi.FullName; $r.ZipPath = $Data.Zips.stifler; $r.ExtractFolder = $sEx }
                    if (-not $r.MsiPath) { [void](Test-Need $apps $s.Title $null $force); $r.Status = 'No package' }
                    elseif (Test-Need $apps $s.Title $r.MsiPath $force) { $r.Status = 'Update' }
                    else { $r.Status = 'Up to date' }
                }
                $recs.Add($r)
            }

            # 2PXE 4.0+, iPXE WS, DeployR: separate archives
            $specs = @(
                @{ Name = '2PXE'; Kind = '2PXE'; Key = '2pxe'; Sub = '2PXE'; Like = @('2Pint Software iPXE Anywhere 2PXE*', '2Pint Software PXE Server*'); Msi = 'TwoPint.TwoPxe.Installer.msi'; Service = '2PXE'; Log = '2PXEInstall.log'; Min4 = $true }
                @{ Name = 'iPXE WS'; Kind = 'iPXEWS'; Key = 'ipxews'; Sub = 'iPXEWS'; Like = @('2Pint Software iPXE Anywhere Web Service*'); Msi = 'TwoPint.iPXEAnywhere.WebService.Installer*.msi'; Service = 'iPXEWS'; Log = 'iPXEWSInstall.log'; Min4 = $false }
                @{ Name = 'DeployR'; Kind = 'DeployR'; Key = 'deployr'; Sub = 'DeployR'; Like = @(); Msi = '*DeployR*.msi'; Service = 'DeployRService'; Log = 'DeployRInstall.log'; Min4 = $false })
            foreach ($sp in $specs) {
                $r = New-Rec $sp.Name $sp.Kind $(if ($sp.Kind -eq 'DeployR') { '2Pint Software DeployR' } else { '' })
                $r.Service = $sp.Service; $r.LogFile = $sp.Log
                if ($sp.Kind -eq 'DeployR') {
                    $own = @(); if (Test-Inst $apps '2Pint Software DeployR') { $own = @(Get-Matched $apps '2Pint Software DeployR') }
                }
                else {
                    $own = @($apps | Where-Object { $a = $_; @($sp.Like | Where-Object { $a.DisplayName -like $_ }).Count -gt 0 })
                }
                $newest = $own | Where-Object { Norm $_.DisplayVersion } | Sort-Object @{ Expression = { Norm $_.DisplayVersion }; Descending = $true } | Select-Object -First 1
                if ($own.Count -eq 0) { $recs.Add($r); continue }
                $r.Installed = $true
                if (-not $newest) { $r.Status = 'Unknown version'; Log "Could not determine the installed $($sp.Name) version. Skipping update." 'Warn'; $recs.Add($r); continue }
                if ($sp.Kind -ne 'DeployR') { $r.Title = $newest.DisplayName }
                $r.InstalledVersion = [string](Norm $newest.DisplayVersion)
                if ($sp.Min4 -and (Norm $newest.DisplayVersion) -lt [version]'4.0.0.0') { $r.Status = 'Older than 4.0'; $recs.Add($r); continue }
                $zip = $Data.Zips[$sp.Key]
                if (-not $zip) { $r.Status = 'No package'; Log "No $($sp.Name) zip for this server. Skipping update." 'Warn'; $recs.Add($r); continue }
                try {
                    $ex = Join-Path (Join-Path $Data.Staging $sp.Sub) 'Extracted'
                    Log "Extracting $(Split-Path $zip -Leaf)..."
                    Expand-WithNested $zip $ex
                    $found = @(Get-ChildItem $ex -Filter $sp.Msi -File -Recurse | Where-Object { $sp.Kind -ne 'DeployR' -or $_.Name -notmatch 'Community|Client' })
                    if ($found.Count -ne 1) { throw "Expected one $($sp.Name) MSI in the selected archive; found $($found.Count)." }
                    Set-RecMsi $r $found[0].FullName
                    $r.ZipPath = $zip; $r.ExtractFolder = $ex
                    if ($sp.Min4 -and ((Norm $r.MsiVersion) -lt [version]'4.0.0.0')) { throw "The 2PXE MSI version '$($r.MsiVersion)' is not a valid version 4.0 or later." }
                    $title = if ($sp.Kind -eq 'DeployR') { '2Pint Software DeployR' } else { $r.Title }
                    $r.Status = if (Test-Need $own $title $r.MsiPath $force) { 'Update' } else { 'Up to date' }
                }
                catch { $r.Status = 'Failed'; $r.Note = $_.Exception.Message; Log "$($sp.Name) update failed: $($_.Exception.Message)" 'Error' }
                $recs.Add($r)
            }

            foreach ($r in $recs) { if ($r.Status -eq 'Update') { Test-UpgradeCode $apps $r } }
            [pscustomobject]@{ T = 'Result'; Recs = $recs.ToArray() }
        }

        'Install' {
            $apps = @(Get-Apps)
            $force = [bool]$Data.Force
            $recs = @($Data.Recs)
            Get-UiProcessesWarning
            $order = @{ 'StifleR Server' = 1; 'StifleR Dashboards' = 2; 'StifleR WMI Agent' = 3; 'StifleR ActionHub' = 4; 'StifleR Beacon' = 5; '2PXE' = 6; 'iPXE WS' = 7; 'DeployR' = 8 }
            foreach ($r in @($recs | Sort-Object { $order[$_.Name] })) {
                $title = if ($r.Kind -eq 'DeployR') { '2Pint Software DeployR' } else { $r.Title }
                $scope = if ($r.Kind -in '2PXE', 'iPXEWS') { @($apps | Where-Object { $_.DisplayName -eq $r.Title }) } else { $apps }
                if (-not (Test-Need $scope $title $r.MsiPath $force)) { $r.Status = 'Skipped'; continue }
                try {
                    if ($r.Kind -eq 'DeployR') {
                        $loc = (Get-Matched $apps '2Pint Software DeployR' | Where-Object { $_.InstallLocation } | Select-Object -First 1).InstallLocation
                        if (-not $loc) { $loc = 'C:\Program Files\2Pint Software\DeployR\' }
                        $loc = $loc.TrimEnd('\') + '\'
                        $holders = @(Get-Process -Name pwsh, powershell, powershell_ise -ErrorAction SilentlyContinue | Where-Object {
                            $pp = $_; try { @($pp.Modules | Where-Object { $_.FileName -and $_.FileName.StartsWith($loc, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0 } catch { $false } })
                        if ($holders.Count) {
                            $r.Status = 'Skipped'
                            $r.Note = "DeployR files in use by PowerShell on the server: PID $(($holders | ForEach-Object Id) -join ', '). Close them and install again."
                            Log "DeployR not installed: $($r.Note)" 'Error'
                            continue
                        }
                    }
                    $before = if ($r.Service) { Get-StartMode $r.Service } else { $null }
                    Log "Installing $($r.Name): $($r.FileName) ..."
                    $extra = if ($r.Kind -eq 'DeployR') { 'MSIRESTARTMANAGERCONTROL=0 MSIRMSHUTDOWN=1' } else { '' }
                    $code = Invoke-Msi $r.MsiPath $r.LogFile $extra
                    if ($code -notin 0, 3010, 1641) {
                        $r.Status = 'Failed'; $r.Note = "Exit code $code"
                        Log "$($r.Name) update installation failed with exit code: $code. See C:\Windows\Temp\$($r.LogFile) on the server" 'Error'
                        continue
                    }
                    if ($r.Kind -in '2PXE', 'iPXEWS') { Restore-StartMode $r.Service $before $r.Name }
                    if ($code -ne 0) {
                        $r.Status = 'Restart needed'
                        Log "$($r.Name) update installed; a restart of the server is required to complete it." 'Warn'
                        if ($r.Kind -eq 'DeployR') { Log "After the restart, regenerate boot image $($Data.BootImageId) (Generate.ps1 -Id $($Data.BootImageId) -Regenerate)." 'Warn' }
                        continue
                    }
                    if ($r.Service) {
                        try {
                            if ($r.Kind -in 'StifleR', 'DeployR') { Set-Service -Name $r.Service -StartupType Automatic -ErrorAction Stop }   # as the original script
                            Start-Service -Name $r.Service -ErrorAction Stop
                            Log "$($r.Name) update installed successfully and the $($r.Service) service started." 'Success'
                        }
                        catch { Log "$($r.Name) update installed, but the $($r.Service) service failed to start: $($_.Exception.Message)" 'Error'; $r.Note = 'Service failed to start' }
                    }
                    else { Log "$($r.Name) update installed successfully." 'Success' }
                    $r.Status = 'Done'

                    if ($r.Kind -eq 'DeployR') {
                        if ($Data.SkipRegen) { Log 'SkipRegenerate specified, not regenerating the boot image.' 'Warn'; continue }
                        $pass = Get-ServerPasscode $Data.Passcode
                        if (-not $pass.P) { Log 'Boot image regeneration failed: no DeployR passcode (none typed, none in the server registry).' 'Error'; continue }
                        $gen = $Data.Generate
                        if (-not ($gen -and (Test-Path $gen))) { $gen = Join-Path $loc 'WebServer\Scripts\Generate.ps1' }
                        if (-not (Test-Path $gen)) { Log "Boot image regeneration failed: Generate.ps1 not found on the server ($gen)." 'Error'; continue }
                        Log "Waiting $($Data.Delay) seconds for DeployR to settle before regenerating the boot image..."
                        for ($left = [int]$Data.Delay; $left -gt 0; $left -= 30) {
                            Start-Sleep -Seconds ([Math]::Min(30, $left))
                            if ($left -gt 30) { Log "  ... $($left - 30) s left" }
                        }
                        Log "Using the DeployR passcode from the $($pass.S). Regenerating boot image $($Data.BootImageId)..."
                        $c = Invoke-Child 'Regenerate' $pass.P $Data.ChildScript $gen $Data.BootImageId
                        if ($c.Ok) { Log "Boot image $($Data.BootImageId) regenerated." 'Success' } else { Log "Boot image regeneration failed: $($c.Message)" 'Error' }
                    }
                }
                catch { $r.Status = 'Failed'; $r.Note = $_.Exception.Message; Log "$($r.Name) update failed: $($_.Exception.Message)" 'Error' }
            }

            # Clean-up on the server: a staged package and its extracted files go when all its products are Done
            foreach ($g in @($recs | Where-Object { $_.ZipPath } | Group-Object { $_.ZipPath })) {
                if (@($g.Group | Where-Object { $_.Status -ne 'Done' }).Count) { Log "$(Split-Path $g.Name -Leaf) kept on the server for a retry." 'Warn'; continue }
                foreach ($f in @($g.Group | ForEach-Object { $_.ExtractFolder } | Where-Object { $_ } | Select-Object -Unique)) {
                    if ($f.StartsWith($Data.Staging, [StringComparison]::OrdinalIgnoreCase)) { Remove-Item $f -Recurse -Force -ErrorAction SilentlyContinue }
                }
                if ($g.Name.StartsWith($Data.Staging, [StringComparison]::OrdinalIgnoreCase)) { Remove-Item $g.Name -Force -ErrorAction SilentlyContinue; Log "Removed $(Split-Path $g.Name -Leaf) and its extracted files from the server." }
            }
            [pscustomobject]@{ T = 'Result'; Recs = $recs }
        }

        'Access' {
            # Same checks as Test-2PintRemoteAccess.ps1, inside the session
            $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
            $pw = Find-Pwsh
            $pwVer = if ($pw) { (Get-Item $pw).VersionInfo.ProductVersion } else { $null }
            if ($pw -and -not $pwVer -and $pw -like '*\WindowsApps\*') { $pwVer = 'MSIX' }
            $drive = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'"
            $net = try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                $null = Invoke-RestMethod -Uri 'https://releases.2pintsoftware.com/ipxews/release.json' -TimeoutSec 20 -UseBasicParsing -ErrorAction Stop
                'yes'
            } catch { 'no' }
            $appsAll = @(Get-Apps)
            $prods = @($appsAll | Where-Object { $_.DisplayName -like '2Pint Software*' } | ForEach-Object { "$($_.DisplayName) [$($_.DisplayVersion)]" })
            $gen = $null
            $dr = Get-Matched $appsAll '2Pint Software DeployR' | Where-Object { $_.InstallLocation } | Select-Object -First 1
            if ($Data.Generate -and (Test-Path $Data.Generate)) { $gen = $Data.Generate }
            elseif ($dr -and (Test-Path (Join-Path $dr.InstallLocation 'WebServer\Scripts\Generate.ps1'))) { $gen = Join-Path $dr.InstallLocation 'WebServer\Scripts\Generate.ps1' }
            [pscustomobject]@{ T = 'Result'; User = [Security.Principal.WindowsIdentity]::GetCurrent().Name
                Admin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
                WinPS = $PSVersionTable.PSVersion.ToString(); Pwsh = $pwVer; Module = (Find-Module)
                FreeGB = $(if ($drive) { [math]::Round($drive.FreeSpace / 1GB, 1) } else { $null })
                Internet = $net; Products = $prods; OS = (Get-CimInstance Win32_OperatingSystem).Caption; Generate = $gen }
        }

        'ConnectTest' {
            $pass = Get-ServerPasscode $Data.Passcode
            if (-not (Find-Module)) { [pscustomobject]@{ T = 'Result'; Ok = $null; Message = 'no DeployR.Utility on this server' }; return }
            $c = Invoke-Child 'Test' $pass.P $Data.ChildScript $null $null
            [pscustomobject]@{ T = 'Result'; Ok = $c.Ok; Items = $c.Items; Message = $c.Message }
        }
    }
}

# --- Local side: sessions, running the engine as a job with live log lines ---
$script:Sessions = @{}
# ---------------------------------------------------------------------------
# Credentials for remote servers (1.3.0)
#   Needed when UpdateR runs on a computer outside the domain (e.g. a lab machine) or with another account.
#   One credential for all servers ('*') and optional per-server overrides.
#   Kept in memory for this run; "Remember on this computer" saves them DPAPI-encrypted (ConvertFrom-SecureString)
#   in %APPDATA%\2Pint-UpdateR\credentials.json - readable only by this Windows user on this computer.
#   Never in the shared 2Pint-UpdateR.json. No credential = the current account (Kerberos, as before).
# ---------------------------------------------------------------------------
$CredentialPath = Join-Path $env:APPDATA '2Pint-UpdateR\credentials.json'
$script:Creds = @{}            # target ('*' or server) -> PSCredential
$script:CredRemember = @{}     # target -> $true when saved with DPAPI
$script:CredLoadNote = ''
$script:IsDomainJoined = try { [bool](Get-CimInstance Win32_ComputerSystem -ErrorAction Stop).PartOfDomain } catch { $true }

if (Test-Path -LiteralPath $CredentialPath) {
    try {
        $stored = Get-Content -LiteralPath $CredentialPath -Raw | ConvertFrom-Json -AsHashtable
        foreach ($target in @($stored.Keys)) {
            try {
                $sec = ConvertTo-SecureString -String $stored[$target].Password -ErrorAction Stop   # DPAPI, this user + computer
                $script:Creds[$target] = [pscredential]::new($stored[$target].User, $sec)
                $script:CredRemember[$target] = $true
            }
            catch { $script:CredLoadNote = 'A saved credential could not be decrypted (saved by another user or on another computer) - set it again.' }
        }
    }
    catch { $script:CredLoadNote = 'credentials.json is unreadable - set the credentials again.' }
}

function Save-Credentials {
    $out = @{}
    foreach ($target in @($script:Creds.Keys)) {
        if ($script:CredRemember[$target]) {
            $out[$target] = @{ User = $script:Creds[$target].UserName; Password = ($script:Creds[$target].Password | ConvertFrom-SecureString) }
        }
    }
    try {
        if ($out.Count) {
            New-Item -ItemType Directory -Path (Split-Path $CredentialPath) -Force | Out-Null
            $out | ConvertTo-Json | Set-Content -LiteralPath $CredentialPath -Encoding UTF8
        }
        elseif (Test-Path -LiteralPath $CredentialPath) { Remove-Item -LiteralPath $CredentialPath -Force }
    }
    catch { Write-Host "Could not save credentials: $($_.Exception.Message)" -ForegroundColor Yellow }
}

function Get-CredentialFor {
    <# Override for the server, else the one for all servers, else $null (= current account) #>
    param([string]$Server)
    if ($script:Creds.ContainsKey($Server)) { return $script:Creds[$Server] }
    if ($script:Creds.ContainsKey('*')) { return $script:Creds['*'] }
    return $null
}

function Get-CredentialSummary {
    if (-not $script:Creds.Count) {
        $who = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        return "Account: current ($who)$(if (-not $script:IsDomainJoined) { ' - this computer is not in a domain, set credentials' })"
    }
    $parts = foreach ($t in @($script:Creds.Keys | Sort-Object { $_ -ne '*' }, { $_ })) {
        "$(if ($t -eq '*') { 'all' } else { $t }): $($script:Creds[$t].UserName)$(if ($script:CredRemember[$t]) { ' (remembered)' } else { ' (this run)' })"
    }
    return "Account: $($parts -join '; ')"
}

function Show-CredentialDialog {
    <# Dark dialog: target (all servers / one server), user, password, remember. Get-Credential in PowerShell 7 prompts in the console, not in a window. #>
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = $AppTitle
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = 'CenterParent'
    $dlg.BackColor = $Theme.Bg
    $dlg.Font = $FontNormal
    $dlg.ClientSize = New-Object System.Drawing.Size(540, 392)
    Set-DarkTitleBar $dlg

    $bar = New-Object System.Windows.Forms.Panel
    $bar.BackColor = $Theme.Accent
    $bar.Location = New-Object System.Drawing.Point(24, 22); $bar.Size = New-Object System.Drawing.Size(4, 40)
    $dlg.Controls.Add($bar)
    $dlg.Controls.Add((New-ThemedLabel -Text 'Credentials for remote servers' -X 40 -Y 18 -W 470 -H 28 -Font $FontSection -Color $Theme.Text))
    $dlg.Controls.Add((New-ThemedLabel -Text 'Used for PowerShell Remoting instead of the current account, e.g. DOMAIN\admin.' -X 42 -Y 46 -W 480 -H 20 -Font $FontSmall))

    $dlg.Controls.Add((New-ThemedLabel -Text 'FOR' -X 24 -Y 82 -W 200))
    $combo = New-Object System.Windows.Forms.ComboBox
    $combo.DropDownStyle = 'DropDownList'
    $combo.FlatStyle = 'Flat'
    $combo.BackColor = $Theme.Panel; $combo.ForeColor = $Theme.Text
    $combo.Location = New-Object System.Drawing.Point(24, 104); $combo.Size = New-Object System.Drawing.Size(492, 30)
    [void]$combo.Items.Add('All servers')
    foreach ($srv in $script:RemoteServers) { [void]$combo.Items.Add($srv) }
    $combo.SelectedIndex = 0
    $dlg.Controls.Add($combo)

    $dlg.Controls.Add((New-ThemedLabel -Text 'USER NAME' -X 24 -Y 144 -W 200))
    $textUser = New-ThemedTextBox -X 24 -Y 166 -W 492 -Parent $dlg
    $textUser.PlaceholderText = 'DOMAIN\user  or  user@domain'
    $dlg.Controls.Add((New-ThemedLabel -Text 'PASSWORD' -X 24 -Y 210 -W 200))
    $textPw = New-ThemedTextBox -X 24 -Y 232 -W 492 -Parent $dlg
    $textPw.UseSystemPasswordChar = $true
    $checkRemember = New-ThemedCheck -Text 'Remember on this computer (encrypted for this Windows user only)' -X 24 -Y 278 -W 492 -Parent $dlg
    $labelState = New-ThemedLabel -Text '' -X 24 -Y 306 -W 492 -H 20 -Font $FontSmall
    $dlg.Controls.Add($labelState)

    $fill = {
        $t = if ($combo.SelectedIndex -le 0) { '*' } else { [string]$combo.SelectedItem }
        $c = $script:Creds[$t]
        $textUser.Text = if ($c) { $c.UserName } else { '' }
        $textPw.Text = ''
        $checkRemember.Tag.Checked = [bool]$script:CredRemember[$t]; $checkRemember.Invalidate()
        $labelState.Text = if ($c) { "$Dot  Set: $($c.UserName) - leave the password empty to keep it" } else { "$Dot  Not set - $(if ($t -eq '*') { 'the current account is used' } else { 'the credential for all servers is used' })" }
        $labelState.ForeColor = if ($c) { $Theme.Ok } else { $Theme.Muted }
    }
    $combo.Add_SelectedIndexChanged($fill)
    & $fill

    $forget = New-ThemedButton -Text 'Forget' -X 24 -Y 340 -W 120 -H 34
    $cancel = New-ThemedButton -Text 'Cancel' -X 266 -Y 340 -W 120 -H 34
    $cancel.DialogResult = 'Cancel'
    $save = New-ThemedButton -Text 'Save' -X 396 -Y 340 -W 120 -H 34 -Primary
    $dlg.Controls.AddRange(@($forget, $cancel, $save))
    $dlg.CancelButton = $cancel

    $forget.Add_Click({
        $t = if ($combo.SelectedIndex -le 0) { '*' } else { [string]$combo.SelectedItem }
        $script:Creds.Remove($t); $script:CredRemember.Remove($t)
        Save-Credentials
        Write-Log "Credential for $(if ($t -eq '*') { 'all servers' } else { $t }) removed."
        & $fill
    })
    $save.Add_Click({
        $t = if ($combo.SelectedIndex -le 0) { '*' } else { [string]$combo.SelectedItem }
        $user = $textUser.Text.Trim()
        if (-not $user) { $labelState.Text = "$Dot  Enter a user name"; $labelState.ForeColor = $Theme.Err; return }
        if ($textPw.Text.Length) {
            $sec = New-Object System.Security.SecureString
            foreach ($ch in $textPw.Text.ToCharArray()) { $sec.AppendChar($ch) }
            $sec.MakeReadOnly()
            $textPw.Text = ''
        }
        elseif ($script:Creds[$t] -and $script:Creds[$t].UserName -eq $user) { $sec = $script:Creds[$t].Password }
        else { $labelState.Text = "$Dot  Enter the password"; $labelState.ForeColor = $Theme.Err; return }
        $script:Creds[$t] = [pscredential]::new($user, $sec)
        $script:CredRemember[$t] = [bool]$checkRemember.Tag.Checked
        Save-Credentials
        Write-Log "Credential for $(if ($t -eq '*') { 'all servers' } else { $t }) set: $user$(if ($script:CredRemember[$t]) { ' (remembered, DPAPI)' } else { ' (this run only)' })."
        $dlg.DialogResult = 'OK'
        $dlg.Close()
    })
    [void]$dlg.ShowDialog($(if ($settingsForm.Visible) { $settingsForm } else { $form }))
    $dlg.Dispose()
}

function Get-TrustedHostsHint {
    <#
      Outside a domain (or when a server is given by IP) WinRM over HTTP needs the server in TrustedHosts on THIS
      computer. UpdateR does not change it (security setting of this computer) - it returns the command to run.
    #>
    param([string]$Server)
    $isIp = $Server -match '^\d{1,3}(\.\d{1,3}){3}$' -or $Server -match ':'
    if ($script:IsDomainJoined -and -not $isIp) { return $null }
    $current = try { (Get-Item -Path WSMan:\localhost\Client\TrustedHosts -ErrorAction Stop).Value } catch { $null }
    if ($current -and (($current -split ',') | ForEach-Object { $_.Trim() }) -contains $Server) { return $null }
    if ($current -eq '*') { return $null }
    return "On THIS computer, in an elevated PowerShell (needs the WinRM service running): Set-Item WSMan:\localhost\Client\TrustedHosts -Value '$Server' -Concatenate -Force   - adds only this server, existing entries are kept."
}

$script:RemoteInventory = @{}

function Get-RemoteSession {
    param([string]$Server)
    $s = $script:Sessions[$Server]
    if ($s -and $s.State -eq 'Opened') { return $s }
    if ($s) { Remove-PSSession $s -ErrorAction SilentlyContinue }
    Write-Log "[$Server] Opening PowerShell Remoting session..."
    $cred = Get-CredentialFor $Server
    try {
        # Opened in a thread job (same process, the session object is usable here); 30 s open timeout
        $s = Invoke-NonBlocking -What "Opening the session to $Server" -TimeoutSec 45 -ArgumentList $Server, $cred -ScriptBlock {
            param($Server, $Cred)
            $opt = New-PSSessionOption -OpenTimeout 30000
            if ($Cred) { New-PSSession -ComputerName $Server -Credential $Cred -Authentication Negotiate -SessionOption $opt -ErrorAction Stop }
            else { New-PSSession -ComputerName $Server -SessionOption $opt -ErrorAction Stop }
        }
        $s = @($s | Where-Object { $_ -is [System.Management.Automation.Runspaces.PSSession] }) | Select-Object -First 1
        if (-not $s -or $s.State -ne 'Opened') {
            # Fallback: the connection works (it just opened), but the session did not survive the thread job -
            # open it here; it answers quickly now that authentication is known to work.
            $opt = New-PSSessionOption -OpenTimeout 30000
            $s = if ($cred) { New-PSSession -ComputerName $Server -Credential $cred -Authentication Negotiate -SessionOption $opt -ErrorAction Stop }
                 else { New-PSSession -ComputerName $Server -SessionOption $opt -ErrorAction Stop }
        }
    }
    catch {
        $hint = Get-TrustedHostsHint $Server
        throw "Cannot open a remote session to ${Server}$(if ($cred) { " as $($cred.UserName)" }): $($_.Exception.Message)$(if ($hint) { " - $hint" } else { " - click 'Test now' in Settings to see what is missing." })"
    }
    $script:Sessions[$Server] = $s
    return $s
}

function Invoke-RemoteEngine {
    <# Runs the engine on $Server as a job; log lines appear while it runs. Returns the result object. #>
    param([string]$Server, [string]$Mode, $Data = @{})
    $session = Get-RemoteSession $Server
    $job = Invoke-Command -Session $session -ScriptBlock $RemoteEngine -ArgumentList $Mode, $Data -AsJob
    $child = $job.ChildJobs[0]
    $seen = 0
    $flush = {
        while ($seen -lt $child.Information.Count) {
            $msg = [string]$child.Information[$seen].MessageData
            $seen++
            $lvl, $text = $msg -split '\|', 2
            if (-not $text) { $text = $msg; $lvl = 'Info' }
            if ($lvl -notin 'Info', 'Success', 'Warn', 'Error') { $lvl = 'Info' }
            Write-Log "[$Server] $text" $lvl
        }
    }
    while ($job.State -in 'NotStarted', 'Running') {
        . $flush
        for ($t = 0; $t -lt 3; $t++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
    }
    . $flush
    $out = @(Receive-Job -Job $job -ErrorAction SilentlyContinue -ErrorVariable jobErrors 6>$null)
    $state = $job.State
    $reason = $child.JobStateInfo.Reason
    Remove-Job -Job $job -Force -ErrorAction SilentlyContinue
    foreach ($e in @($jobErrors)) { Write-Log "[$Server] $($e.Exception.Message)" Warn }
    if ($state -eq 'Failed') { throw "Remote step '$Mode' failed on ${Server}: $(if ($reason) { $reason.Message } else { 'unknown error' })" }
    $result = $out | Where-Object { $_.T -eq 'Result' } | Select-Object -Last 1
    if (-not $result) { throw "Remote step '$Mode' on $Server returned no result." }
    return $result
}

$script:RemoteDeployR = @{}     # server -> @{ Module; Pwsh; Generate } from Test access (DeployR servers only)

function Test-RemoteAccess {
    <#
      Built-in version of Test-2PintRemoteAccess.ps1 (1.0.1): DNS, TCP 5985, WinRM, session with the current
      account, then admin rights / PowerShell 7 / DeployR.Utility / free space / internet on each server.
      Read-only. Returns $true when every server can be updated remotely.
    #>
    if (-not $script:RemoteServers.Count) { Write-Log 'No remote servers in the setup - nothing to test.' Warn; return $false }
    Write-Log "--- Test access ($($script:RemoteServers -join ', ')) ---"
    Write-Log "$(Get-CredentialSummary). This computer: $env:COMPUTERNAME, $(if ($script:IsDomainJoined) { 'domain member' } else { 'NOT in a domain - credentials and TrustedHosts are needed' })."
    if (-not $script:IsDomainJoined -and -not $script:Creds.Count) { Write-Log 'No credentials set - click Account... in Settings (the current local account cannot log on to domain servers).' Warn }
    $allOk = $true; $summary = @()
    foreach ($server in $script:RemoteServers) {
        Set-Status "Testing access to $server..." $Theme.Accent
        $problem = $null
        try { $ips = @([System.Net.Dns]::GetHostAddresses($server) | ForEach-Object IPAddressToString); Write-Log "[$server] DNS: $($ips -join ', ')" }
        catch { $problem = 'name does not resolve - check the name / use the FQDN' }
        if (-not $problem) {
            $client = New-Object System.Net.Sockets.TcpClient
            try { $open = $client.ConnectAsync($server, 5985).Wait(3000) -and $client.Connected } catch { $open = $false } finally { $client.Dispose() }
            if (-not $open) { $problem = "TCP 5985 closed - WinRM not enabled or blocked by a firewall (on the server: Enable-PSRemoting, firewall rule 'Windows Remote Management (HTTP-In)')" }
            else { Write-Log "[$server] TCP 5985: open" }
        }
        if (-not $problem) {
            $cred = Get-CredentialFor $server
            try {
                Set-Status "Testing WinRM on $server$(if ($cred) { " as $($cred.UserName)" })..." $Theme.Accent
                [void](Invoke-NonBlocking -What "WinRM test of $server" -TimeoutSec 30 -ArgumentList $server, $cred -ScriptBlock {
                    param($Server, $Cred)
                    if ($Cred) { Test-WSMan -ComputerName $Server -Credential $Cred -Authentication Negotiate -ErrorAction Stop }
                    else { Test-WSMan -ComputerName $Server -ErrorAction Stop }
                })
                Write-Log "[$server] WinRM: answers$(if ($cred) { " (as $($cred.UserName))" })"
            }
            catch {
                $hint = Get-TrustedHostsHint $server
                $problem = "WinRM does not accept the connection: $($_.Exception.Message)$(if ($hint) { " - $hint" })"
            }
        }
        if (-not $problem) {
            try {
                $a = Invoke-RemoteEngine -Server $server -Mode 'Access' -Data @{ Generate = $script:Settings.GenerateScriptPath }
                Write-Log "[$server] Session OK as $($a.User) - $($a.OS), Windows PowerShell $($a.WinPS), free $($a.FreeGB) GB, internet: $($a.Internet)" Success
                foreach ($pr in @($a.Products)) { Write-Log "[$server]   $pr" }
                if (-not @($a.Products).Count) { Write-Log "[$server] No 2Pint products installed." Warn }
                if (-not $a.Admin) { $problem = "$($a.User) is not an administrator on the server - installing needs admin rights" }
                $hasDeployR = @($a.Products | Where-Object { $_ -like '2Pint Software DeployR*' }).Count -gt 0
                $script:RemoteDeployR[$server] = if ($hasDeployR) { @{ Module = [bool]$a.Module; Pwsh = [bool]($a.Pwsh -and $a.Pwsh -ne 'MSIX'); Generate = [string]$a.Generate } } else { $null }
                if ($hasDeployR) {
                    if ($a.Generate) { Write-Log "[$server] Generate.ps1: $($a.Generate)" } else { Write-Log "[$server] Generate.ps1 not found - boot image regeneration will fail." Warn }
                    if (-not $a.Pwsh) { Write-Log "[$server] DeployR is installed but PowerShell 7 is not - boot image regeneration will fail." Warn }
                    elseif ($a.Pwsh -eq 'MSIX') { Write-Log "[$server] PowerShell 7 is the per-user MSIX package - boot image regeneration may not find it. Install the MSI: winget install --id Microsoft.PowerShell --source winget --installer-type wix" Warn }
                    else { Write-Log "[$server] PowerShell $($a.Pwsh) present." }
                    if (-not $a.Module) { Write-Log "[$server] DeployR.Utility not found - Connect and boot image regeneration will fail." Warn }
                }
                if ($a.FreeGB -and $a.FreeGB -lt 2) { Write-Log "[$server] Less than 2 GB free on the system drive - staging and extracting may fail." Warn }
            }
            catch { $problem = "remote session failed: $($_.Exception.Message)" }
        }
        if ($problem) { $allOk = $false; $summary += "${server}: FAIL"; Write-Log "[$server] $problem" Error }
        else { $summary += "${server}: OK" }
    }
    $text = $summary -join '   '
    $script:AccessOk = $allOk
    $setupStrip.Invalidate($true)
    Update-SetupTips
    if ($allOk) {
        Set-FieldState -Box $null -StatusLabel $labelServersStatus -Ok $true -Message "Access OK - $text"
        Set-Status 'Remote access OK on all servers.' $Theme.Ok
    }
    else {
        Set-FieldState -Box $null -StatusLabel $labelServersStatus -Ok $false -Message "Access problem - $text (see the activity log)"
        Set-Status 'Remote access problem - see the activity log.' $Theme.Err
    }
    return $allOk
}

# ---------------------------------------------------------------------------
# StifleR API: discovery, version overview, post-install check (1.4.0)
#   GET  /api/infrastructureService   registered services (hostname + domain, type, version, online, heartbeat)
#   Type numbers, confirmed in the lab by comparing with the installed products (Test-StifleRApi.ps1):
#     1 = StifleR Beacon, 2 = StifleR ActionHub, 8 = iPXE WS, 9 = 2PXE, 11 = DeployR
#     (1 and 2 share the version of all StifleR parts; they were told apart by the friendly name - good enough
#      here, since the products on a host are always read from its registry over WinRM, not from the API).
#   StifleR Server and Dashboards are not registered as services: the API host itself is always added.
#   Read-only. Uses the credential for the API host (or for all servers), else the current account.
# ---------------------------------------------------------------------------
$ApiTypeNames = @{ 1 = 'StifleR Beacon'; 2 = 'StifleR ActionHub'; 8 = 'iPXE WS'; 9 = '2PXE'; 11 = 'DeployR' }
$ApiTypeKeys = @{ 1 = 'stifler'; 2 = 'stifler'; 8 = 'ipxews'; 9 = '2pxe'; 11 = 'deployr' }
$script:ApiServices = @()

function Invoke-StifleRApi {
    param([string]$Path, [string]$Method = 'Get', [string]$Body, [int]$TimeoutSec = 30)
    $base = ([string]$script:Settings.StifleRApiUrl).TrimEnd('/')
    if (-not $base) { throw 'No StifleR URL in the settings.' }
    $apiHost = ([Uri]$base).Host
    $cred = Get-CredentialFor $apiHost
    $out = Invoke-NonBlocking -What "StifleR API $Path" -TimeoutSec $TimeoutSec -ArgumentList "$base$Path", $Method, $Body, $cred -ScriptBlock {
        param($Uri, $Method, $Body, $Cred)
        $p = @{ Uri = $Uri; Method = $Method; ErrorAction = 'Stop' }
        if ($Body) { $p.Body = $Body; $p.ContentType = 'application/json' }
        if ($Cred) { $p.Credential = $Cred } else { $p.UseDefaultCredentials = $true }
        Invoke-RestMethod @p
    }
    # The JSON array can arrive as one object - unroll it into its items
    return @($out | ForEach-Object { $_ })
}

function Get-ApiServices {
    $list = @(Invoke-StifleRApi -Path '/api/infrastructureService')
    $now = [DateTime]::UtcNow
    $script:ApiServices = @(foreach ($s in $list) {
        $hb = try { ([DateTime]$s.heartbeatDate).ToUniversalTime() } catch { $null }
        [pscustomobject]@{
            Type = [int]$s.type
            Product = if ($ApiTypeNames.ContainsKey([int]$s.type)) { $ApiTypeNames[[int]$s.type] } else { "type $($s.type)" }
            Key = $ApiTypeKeys[[int]$s.type]
            FriendlyName = [string]$s.friendlyName
            Host = [string]$s.hostname
            Fqdn = ("$($s.hostname).$($s.domain)").ToLowerInvariant()
            Version = [string]$s.version
            Online = [bool]$s.online
            HeartbeatMin = if ($hb) { [int]($now - $hb).TotalMinutes } else { $null }
        }
    })
    return $script:ApiServices
}

function Get-LatestNoteFor {
    # "latest of 1.4" / "OUTDATED - latest 1.4 is x" from a release.json already read by Check for updates
    param($Release, [string]$Version)
    if (-not $Release -or -not $Version) { return '' }
    $v = ConvertTo-NormalizedVersion $Version
    if (-not $v) { return '' }
    $sel = Select-ReleaseChannel -Release $Release -InstalledVersion $Version -AllowNewChannel $false
    if (-not $sel.Channel) { return "channel $($v.Major).$($v.Minor) not on the release site" }
    $cmp = Compare-ReleaseVersion -Installed $Version -Release $sel.Version
    if ($cmp -gt 0) { return "OUTDATED - latest $($sel.Channel) is $($sel.Version)" }
    return "latest of $($sel.Channel)"
}

function Invoke-Discover {
    <# Reads the registered services and adds their hosts + the API host to the server list (kept: entries typed in). #>
    $url = $script:Settings.StifleRApiUrl
    if (-not $url) { Write-Log 'No StifleR URL in the settings.' Error; Set-FieldState -Box $textApi -StatusLabel $labelApiStatus -Ok $false -Message 'Enter the StifleR URL'; return $false }
    Set-FieldState -Box $null -StatusLabel $labelApiStatus -Ok $true -Info -Message 'Reading the registered services...'
    Write-Log "--- Discover (StifleR API $url) ---"
    Set-Status 'Reading the registered services from StifleR...' $Theme.Accent
    try { $services = @(Get-ApiServices) }
    catch {
        Write-Log "Discover failed: $($_.Exception.Message)" Error
        if ($_.Exception.Message -match '(?i)SSL|certificate|trust') { Write-Log 'The StifleR certificate is not trusted on this computer - import its CA certificate, then try again.' Warn }
        Set-Status 'Discover failed - see the activity log.' $Theme.Err
        Set-FieldState -Box $null -StatusLabel $labelApiStatus -Ok $false -Message "Discover failed: $($_.Exception.Message)"
        return $false
    }
    Write-Log "$($services.Count) registered service(s):"
    foreach ($s in ($services | Sort-Object Fqdn, Type)) {
        $lvl = if ($s.Online) { 'Info' } else { 'Warn' }
        Write-Log ("  {0}  {1} {2}  '{3}'  {4}{5}" -f $s.Fqdn, $s.Product, $s.Version, $s.FriendlyName,
            $(if ($s.Online) { 'online' } else { 'OFFLINE' }), $(if ($null -ne $s.HeartbeatMin) { ", heartbeat $($s.HeartbeatMin) min ago" })) $lvl
    }
    $unknown = @($services | Where-Object { -not $ApiTypeNames.ContainsKey($_.Type) } | ForEach-Object Type | Select-Object -Unique)
    if ($unknown.Count) { Write-Log "Service type(s) not known to UpdateR: $($unknown -join ', ') - their hosts are added anyway; the products are read on the host." Warn }

    # Hosts = registered hosts + the API host (StifleR Server / Dashboards are not registered as services)
    $apiHost = ([Uri]$url).Host.ToLowerInvariant()
    $found = @($services | ForEach-Object Fqdn) + @($apiHost) | Select-Object -Unique
    $current = @(([string]$script:Settings.RemoteServers) -split '[,;\s]+' | Where-Object { $_ })
    $added = @($found | Where-Object { $f = $_; -not ($current | Where-Object { $_ -ieq $f }) })
    $merged = @($current) + $added
    $textServers.Text = $merged -join ', '
    [void](Update-ServersField $textServers.Text)
    if ($added.Count) { Write-Log "Added to the server list: $($added -join ', '). Servers typed in by hand are kept." Success }
    else { Write-Log 'All discovered servers were already in the list.' Success }
    Set-FieldState -Box $null -StatusLabel $labelApiStatus -Ok $true -Message "$($services.Count) service(s) on $($found.Count) server(s)$(if ($added.Count) { " - added: $($added -join ', ')" } else { ' - list unchanged' })"
    Set-Status "Discover: $($found.Count) server(s) from StifleR." $Theme.Ok
    return $true
}

# ---------------------------------------------------------------------------
# 2.5.0: StifleR clients
#   Check   - clients from the StifleR API (POST /api/search/client-extended): version, connected / disconnected,
#             compared with the newest StifleR release in the client's own channel (no channel upgrades).
#   Update  - the client MSI (StifleR-ClientApp-x64.msi) comes from the same StifleR zip as the servers
#             (StifleR-<ver>.zip > StifleR-ClientApp-<ver>.zip). It is copied to each selected client over WinRM
#             and installed silently (msiexec /i /qn /norestart); the client keeps its settings (registry).
#             Up to N clients at the same time (Settings). The installed client is found by its UpgradeCode.
# ---------------------------------------------------------------------------
$ClientUpgradeCode = '{C6AB9B62-4991-41F3-9D70-B3C8875E4FCF}'
$ClientStaging = 'C:\ProgramData\2Pint-UpdateR\Staging'

function Show-Clients {
    <# Fills the clients grid from $script:Clients (kept sorted by name). #>
    $gridClients.SuspendLayout()
    $gridClients.Rows.Clear()
    $script:ClientByRow = @{}
    foreach ($c in $script:Clients) {
        $seen = if ($c.LastSeen) { $c.LastSeen.ToLocalTime().ToString('yyyy-MM-dd HH:mm') } else { '' }
        $i = $gridClients.Rows.Add('', $c.Name, $c.Version, $c.Latest, $(if ($c.Online) { 'yes' } else { 'no' }), $seen, $c.Status)
        $c.RowIndex = $i
        $script:ClientByRow[$i] = $c
        $row = $gridClients.Rows[$i]
        $row.Cells['Status'].Style.ForeColor = switch -Wildcard ($c.State) {
            'Outdated' { $Theme.Accent } 'Installing' { $Theme.Accent } 'Done' { $Theme.Ok } 'Up to date' { $Theme.Ok }
            'Restart needed' { $Theme.Warn } 'Failed' { $Theme.Err } 'Unreachable' { $Theme.Err } default { $Theme.Warn }
        }
        $row.Cells['Online'].Style.ForeColor = if ($c.Online) { $Theme.Ok } else { $Theme.Muted }
        if ($c.ToolTip) { $row.Cells['Status'].ToolTipText = $c.ToolTip }
    }
    $gridClients.ResumeLayout()
    $gridClients.Invalidate()
    $linkSelOutdated.Visible = $script:View -eq 'Clients' -and $script:Clients.Count -gt 0
    $linkSelNone.Visible = $linkSelOutdated.Visible
    Update-Buttons
}

function Set-ClientRow {
    <# Updates one client's row in place (during the update run). #>
    param($Client, [string]$State, [string]$Status, [string]$ToolTip)
    $Client.State = $State; $Client.Status = $Status
    if ($ToolTip) { $Client.ToolTip = $ToolTip }
    if ($null -ne $Client.RowIndex -and $Client.RowIndex -lt $gridClients.Rows.Count) {
        $cell = $gridClients.Rows[$Client.RowIndex].Cells['Status']
        $cell.Value = $Status
        $cell.Style.ForeColor = switch ($State) { 'Installing' { $Theme.Accent } 'Outdated' { $Theme.Accent } 'Done' { $Theme.Ok } 'Up to date' { $Theme.Ok } 'Restart needed' { $Theme.Warn } default { $Theme.Err } }
        if ($ToolTip) { $cell.ToolTipText = $ToolTip }
        $gridClients.Rows[$Client.RowIndex].Cells['Installed'].Value = $Client.Version
    }
    [System.Windows.Forms.Application]::DoEvents()
}

function Invoke-ClientCheck {
    if (-not $script:Settings.StifleRApiUrl) {
        Show-Settings -Focus 'Target' -Hint 'The StifleR clients are read from the StifleR API - enter the StifleR URL (TARGET > Remote servers > From StifleR)'
        if (-not $script:Settings.StifleRApiUrl) { Set-Status 'No StifleR URL - see Settings.' $Theme.Warn; return }
    }
    Set-Status 'Reading the StifleR clients from the StifleR API...' $Theme.Accent
    Write-Log "Clients: reading from $($script:Settings.StifleRApiUrl)"
    $limit = 10000
    $body = @{ Properties = @('ComputerName', 'DomainName', 'ClientVersion', 'DateConnected', 'DateDisconnected'); Rules = $null; OrderBy = 'ComputerName'; Limit = $limit } | ConvertTo-Json
    $list = @(Invoke-StifleRApi -Path '/api/search/client-extended' -Method Post -Body $body -TimeoutSec 90)
    if ($list.Count -ge $limit) { Write-Log "Clients: the API returned $limit clients (the limit) - there may be more." Warn }
    $rel = Get-ReleaseInfo 'stifler'
    if (-not $rel) { Set-Status 'Could not read the StifleR releases - see the activity log.' $Theme.Err; return }
    $suffix = Get-ClientDnsSuffix
    $old = @{}; foreach ($c in $script:Clients) { $old[$c.Name] = $c.Selected }
    $script:Clients = @(foreach ($c in ($list | Sort-Object ComputerName)) {
        $name = [string]$c.ComputerName
        if (-not $name) { continue }
        $con = try { ([DateTime]$c.DateConnected).ToUniversalTime() } catch { $null }
        $dis = try { ([DateTime]$c.DateDisconnected).ToUniversalTime() } catch { $null }
        $online = [bool]($con -and (-not $dis -or $con -gt $dis))
        $ver = [string]$c.ClientVersion
        $t = Select-ReleaseChannel -Release $rel -InstalledVersion $ver -AllowNewChannel $false
        $cmp = if ($t.Version) { Compare-ReleaseVersion -Installed $ver -Release $t.Version } else { $null }
        $state = if (-not $ver) { 'Unknown version' } elseif (-not $t.Channel) { 'No channel' } elseif ($cmp -eq 1) { 'Outdated' } elseif ($cmp -eq 0) { 'Up to date' } elseif ($cmp -eq -1) { 'Newer' } else { 'Unknown version' }
        $status = switch ($state) {
            'Outdated' { "Update to $($t.Version)" }
            'No channel' { "Channel not on the site (newest: $($t.NewestChannel))" }
            'Newer' { 'Newer than the release' }
            default { $state }
        }
        [pscustomobject]@{
            Name = $name; Domain = [string]$c.DomainName; Fqdn = $(if ($suffix) { "$name.$suffix".ToLowerInvariant() } else { $name })
            Version = $ver; Latest = [string]$t.Version; Target = $t; Online = $online; LastSeen = $con
            State = $state; Status = $status; ToolTip = ''
            Selected = $(if ($old.ContainsKey($name)) { $old[$name] -and $state -eq 'Outdated' } else { $state -eq 'Outdated' -and $online })
            RowIndex = $null
        }
    })
    $script:ClientsCheckTime = Get-Date
    Show-Clients
    $out = @($script:Clients | Where-Object State -eq 'Outdated')
    $on = @($out | Where-Object Online)
    Write-Log "Clients: $($script:Clients.Count) in StifleR, $($out.Count) outdated ($($on.Count) online)." $(if ($out.Count) { 'Warn' } else { 'Success' })
    Set-Status $(if ($out.Count) { "$($out.Count) of $($script:Clients.Count) clients outdated, $($on.Count) online and selected." } else { "All $($script:Clients.Count) clients up to date." }) $(if ($out.Count) { $Theme.Accent } else { $Theme.Ok })
}

function Get-ClientMsi {
    <#
      Downloads the StifleR zip for the release (SHA256 checked, reused when already there), takes
      StifleR-ClientApp-<ver>.zip out of it and StifleR-ClientApp-x64.msi out of that, into
      <download folder>\StifleRClient\<version>. Checks the MSI UpgradeCode. Returns @{ Path; Version } or throws.
    #>
    param($Target)
    $Target = @($Target)[0]   # always one release
    $zip = Join-Path $sourceFolder $Target.ZipName
    $dir = Join-Path $sourceFolder "StifleRClient\$($Target.Version)"
    $msi = Join-Path $dir 'StifleR-ClientApp-x64.msi'
    if (-not (Test-Path -LiteralPath $msi)) {
        # The client MSI of this version is extracted once and reused (no new download for the next clients)
        try { [void](Save-ReleaseZip -Target $Target) }
        catch {
            if ($_.Exception.Message -match '404') {
                throw "$($Target.ZipName) is listed in release.json but not available on releases.2pintsoftware.com (HTTP 404). Check $ReleasesBase/$($Target.ZipPath) in a browser, or try again later."
            }
            throw
        }
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $outer = [System.IO.Compression.ZipFile]::OpenRead($zip)
        try {
            $entry = $outer.Entries | Where-Object { $_.Name -like 'StifleR-ClientApp-*.zip' } | Select-Object -First 1
            if (-not $entry) { throw "No StifleR-ClientApp-*.zip in $($Target.ZipName)." }
            $ms = New-Object System.IO.MemoryStream
            $s = $entry.Open(); try { $s.CopyTo($ms) } finally { $s.Dispose() }
            $ms.Position = 0
            $inner = New-Object System.IO.Compression.ZipArchive($ms, [System.IO.Compression.ZipArchiveMode]::Read)
            try {
                $m = $inner.Entries | Where-Object { $_.Name -like '*.msi' } | Select-Object -First 1
                if (-not $m) { throw "No MSI in $($entry.Name)." }
                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($m, $msi, $true)
            }
            finally { $inner.Dispose(); $ms.Dispose() }
        }
        finally { $outer.Dispose() }
        Unblock-File -LiteralPath $msi -ErrorAction SilentlyContinue
    }
    $up = Get-MsiProperty -Path $msi -Name 'UpgradeCode'
    $pv = Get-MsiProperty -Path $msi -Name 'ProductVersion'
    if ($up -and $up.ToUpper() -ne $ClientUpgradeCode) { throw "Client MSI has UpgradeCode $up, expected $ClientUpgradeCode - not used." }
    Write-Log "Clients: package $(Split-Path $msi -Leaf) $pv (UpgradeCode OK) from $($Target.ZipName)."
    return @{ Path = $msi; Version = [string]$pv; Folder = $dir }
}

# Runs in a thread job per client (local PowerShell 7); the remote parts run in Windows PowerShell 5.1 on the client.
$ClientInstallJob = {
    param([string]$Fqdn, [string]$MsiPath, $Cred, [string]$MsiVersion, [string]$UpgradeCode, [bool]$Force, [string]$Staging)
    $r = @{ State = 'Failed'; Status = ''; Detail = ''; Version = $null }
    $findInstalled = {
        param($Up)
        $g = $Up.Trim('{}').Replace('-', '')
        $rev = { param($s) -join ($s.ToCharArray()[($s.Length - 1)..0]) }
        $packed = (& $rev $g.Substring(0, 8)) + (& $rev $g.Substring(8, 4)) + (& $rev $g.Substring(12, 4))
        for ($i = 16; $i -lt 32; $i += 2) { $packed += (& $rev $g.Substring($i, 2)) }
        $key = "HKLM:\SOFTWARE\Classes\Installer\UpgradeCodes\$packed"
        if (-not (Test-Path $key)) { return $null }
        foreach ($pc in (Get-Item $key).Property) {
            $p = $pc
            $code = '{' + (& $rev $p.Substring(0, 8)) + '-' + (& $rev $p.Substring(8, 4)) + '-' + (& $rev $p.Substring(12, 4)) + '-' +
                (-join (16, 18 | ForEach-Object { & $rev $p.Substring($_, 2) })) + '-' + (-join (20, 22, 24, 26, 28, 30 | ForEach-Object { & $rev $p.Substring($_, 2) })) + '}'
            foreach ($root in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall') {
                $u = Get-ItemProperty "$root\$code" -ErrorAction SilentlyContinue
                if ($u) { return @{ ProductCode = $code; Version = [string]$u.DisplayVersion } }
            }
        }
        return $null
    }
    $s = $null
    try {
        $p = @{ ComputerName = $Fqdn; ErrorAction = 'Stop'; SessionOption = (New-PSSessionOption -OpenTimeout 30000 -OperationTimeout 1200000) }
        if ($Cred) { $p.Credential = $Cred; $p.Authentication = 'Negotiate' }
        try { $s = New-PSSession @p }
        catch { $r.State = 'Unreachable'; $r.Status = 'WinRM not reachable'; $r.Detail = $_.Exception.Message; return [pscustomobject]$r }

        $inst = Invoke-Command -Session $s -ScriptBlock $findInstalled -ArgumentList $UpgradeCode
        if (-not $inst) { $r.State = 'Failed'; $r.Status = 'Client not installed (UpgradeCode not found)'; return [pscustomobject]$r }
        $r.Version = $inst.Version
        $iv = $null; $mv = $null
        if (-not $Force -and [version]::TryParse($inst.Version, [ref]$iv) -and [version]::TryParse($MsiVersion, [ref]$mv) -and $iv -ge $mv) {
            $r.State = 'Up to date'; $r.Status = "Up to date ($($inst.Version))"; return [pscustomobject]$r
        }
        $free = Invoke-Command -Session $s -ScriptBlock { param($d) New-Item -ItemType Directory -Path $d -Force | Out-Null; (Get-PSDrive C).Free } -ArgumentList $Staging
        if ($free -lt 500MB) { $r.Status = "Not enough space on C: ($([math]::Round($free / 1MB)) MB free)"; return [pscustomobject]$r }
        Copy-Item -LiteralPath $MsiPath -Destination $Staging -ToSession $s -Force -ErrorAction Stop
        $res = Invoke-Command -Session $s -ArgumentList $Staging, (Split-Path $MsiPath -Leaf) -ScriptBlock {
            param($Dir, $Name)
            $msi = Join-Path $Dir $Name
            $log = "C:\Windows\Temp\2Pint-UpdateR-StifleRClient-$(Get-Date -Format 'yyyyMMdd-HHmmss').log"
            $proc = Start-Process -FilePath msiexec.exe -ArgumentList "/i `"$msi`" /qn /norestart /l*v `"$log`"" -Wait -PassThru
            Remove-Item -LiteralPath $msi -Force -ErrorAction SilentlyContinue
            $svc = Get-Service StifleRClient -ErrorAction SilentlyContinue
            if ($svc -and $svc.Status -ne 'Running' -and $proc.ExitCode -in 0, 3010, 1641) {
                try { Start-Service StifleRClient -ErrorAction Stop } catch { }
                $svc = Get-Service StifleRClient -ErrorAction SilentlyContinue
            }
            @{ Code = $proc.ExitCode; Log = $log; Service = $(if ($svc) { [string]$svc.Status } else { 'missing' }) }
        }
        $after = Invoke-Command -Session $s -ScriptBlock $findInstalled -ArgumentList $UpgradeCode
        if ($after) { $r.Version = $after.Version }
        $r.Detail = "msiexec $($res.Code), service $($res.Service), log $($res.Log) on the client"
        switch ($res.Code) {
            0 { $r.State = 'Done'; $r.Status = "Updated to $($r.Version)$(if ($res.Service -ne 'Running') { " - service $($res.Service)" })" }
            { $_ -in 3010, 1641 } { $r.State = 'Restart needed'; $r.Status = "Updated to $($r.Version) - restart needed" }
            1618 { $r.Status = 'Another installation is running - try again later' }
            default { $r.Status = "msiexec failed ($($res.Code))" }
        }
        if ($r.State -eq 'Done' -and $res.Service -ne 'Running') { $r.State = 'Restart needed' }
    }
    catch { $r.Status = 'Failed'; $r.Detail = $_.Exception.Message }
    finally { if ($s) { Remove-PSSession $s -ErrorAction SilentlyContinue } }
    [pscustomobject]$r
}

function Test-ClientWinRM {
    <#
      Quick WinRM check (Test-WSMan) of the given clients, in parallel, before anything is downloaded or copied.
      Returns the clients that answered; the others get "WinRM not reachable" in the Status column.
    #>
    param($Clients)
    Set-Status "Checking WinRM on $(@($Clients).Count) client(s)..." $Theme.Accent
    $jobs = @{}
    foreach ($c in $Clients) {
        Set-ClientRow $c 'Installing' 'Checking WinRM...'
        $a = @($c.Fqdn, (Get-CredentialFor $c.Fqdn))
        $sb = {
            param($Fqdn, $Cred)
            try {
                $p = @{ ComputerName = $Fqdn; ErrorAction = 'Stop' }
                if ($Cred) { $p.Credential = $Cred; $p.Authentication = 'Negotiate' }
                Test-WSMan @p | Out-Null
                'OK'
            }
            catch { $_.Exception.Message }
        }
        $j = if ($script:HasThreadJob) { Start-ThreadJob -ScriptBlock $sb -ArgumentList $a -ThrottleLimit 50 } else { Start-Job -ScriptBlock $sb -ArgumentList $a }
        $jobs[$j.Id] = @{ Job = $j; Client = $c }
    }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while (@($jobs.Values | Where-Object { $_.Job.State -in 'NotStarted', 'Running' }).Count -and $sw.Elapsed.TotalSeconds -lt 30) {
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
    }
    $ok = @()
    foreach ($item in $jobs.Values) {
        $c = $item.Client
        $res = if ($item.Job.State -in 'NotStarted', 'Running') { Stop-Job $item.Job -ErrorAction SilentlyContinue; 'No answer within 30 s' }
               else { [string](Receive-Job $item.Job -ErrorAction SilentlyContinue | Select-Object -Last 1) }
        Remove-Job $item.Job -Force -ErrorAction SilentlyContinue
        if ($res -eq 'OK') { $ok += $c; Set-ClientRow $c 'Installing' 'WinRM OK - waiting' }
        else {
            # WSMan faults come as XML - keep the message only
            $msg = if ($res -match '<f:Message>(.*?)</f:Message>') { $Matches[1] } else { $res }
            $msg = ($msg -split '(?<=\.)\s', 2)[0]
            Set-ClientRow $c 'Unreachable' 'WinRM not reachable' $msg
            Write-Log "[$($c.Name)] WinRM not reachable - $msg" Error
        }
    }
    return $ok
}

function Invoke-ClientUpdate {
    $sel = @($script:Clients | Where-Object Selected)
    if (-not $sel.Count) { return }
    $todo = @($sel | Where-Object { $_.Target.Channel })
    $noChannel = @($sel | Where-Object { -not $_.Target.Channel })
    foreach ($c in $noChannel) { Write-Log "Clients: $($c.Name) - no release in its channel, skipped." Warn }
    if (-not $todo.Count) { return }

    # 1. WinRM first - nothing is downloaded or copied for clients that cannot be reached
    $reach = @(Test-ClientWinRM $todo | ForEach-Object { $_ })   # flat list of client objects
    $unreach = $todo.Count - $reach.Count
    if (-not $reach.Count) {
        Set-Status "None of the $($todo.Count) selected client(s) answers over WinRM - nothing downloaded. See the Status column." $Theme.Err
        Write-Log 'Clients: no selected client reachable over WinRM (GPO not applied yet, client off, or firewall) - stopped before the download.' Error
        return
    }
    if ($unreach) { Write-Log "Clients: $unreach of $($todo.Count) not reachable over WinRM - skipped; continuing with $($reach.Count)." Warn }
    $todo = $reach
    $offline = @($todo | Where-Object { -not $_.Online })
    $par = [Math]::Max(1, [int]$script:Settings.ClientParallel)

    $versions = @($todo | ForEach-Object { $_.Target.Version } | Select-Object -Unique)
    $msg = "Update $($todo.Count) StifleR client$(if ($todo.Count -ne 1) { 's' }) to $($versions -join ', ')?`r`n`r`n" +
        "$Dot  Silent install (msiexec /qn /norestart); the StifleR Client service restarts, the client keeps its settings.`r`n" +
        "$Dot  $par client(s) at the same time; the MSI (~95 MB) is copied to each client over WinRM.`r`n" +
        $(if ($unreach) { "$Dot  $unreach selected client(s) do not answer over WinRM and are skipped (see the Status column).`r`n" } else { '' }) +
        $(if ($offline.Count) { "$Dot  $($offline.Count) client(s) answer over WinRM but are not connected to StifleR.`r`n" } else { '' }) +
        $(if ($script:Force) { "$Dot  Force is on: installed even when the client already has this version.`r`n" } else { '' })
    if ((Show-UpdateRDialog -Title 'Update StifleR clients' -Kind Question -Buttons YesNo -Message $msg) -ne 'Yes') {
        foreach ($c in $todo) { Set-ClientRow $c 'Outdated' "Update to $($c.Latest)" 'WinRM OK' }
        Write-Log 'Clients: update cancelled.'
        return
    }

    # Packages (one per release; usually one)
    $pkgs = @{}
    foreach ($v in $versions) {
        $t = @($todo | Where-Object { $_.Target.Version -eq $v })[0].Target
        Set-Status "Preparing the client package $v..." $Theme.Accent
        try { $pkgs[$v] = Get-ClientMsi -Target $t }
        catch {
            Write-Log "Clients: package $v - $($_.Exception.Message)" Error
            foreach ($c in ($todo | Where-Object { $_.Target.Version -eq $v })) { Set-ClientRow $c 'Failed' 'No package' $_.Exception.Message }
        }
    }
    $queue = New-Object System.Collections.Generic.Queue[object]
    foreach ($c in $todo) { if ($pkgs.ContainsKey($c.Target.Version)) { $queue.Enqueue($c); Set-ClientRow $c 'Installing' 'Waiting' } }
    $total = $queue.Count
    if (-not $total) {
        $failedPkg = @($todo | Where-Object { $_.State -eq 'Failed' }).Count
        Set-Status "No client updated: the client package could not be prepared$(if ($unreach) { ", $unreach client(s) not reachable" }). See the activity log." $Theme.Err
        Write-Log "Clients: nothing installed - package not available for $failedPkg client(s)$(if ($unreach) { ", $unreach not reachable over WinRM" })." Error
        Show-Clients
        return
    }
    $running = @{}
    $done = 0
    Write-Log "Clients: updating $total client(s), $par at the same time."
    while ($queue.Count -or $running.Count) {
        while ($queue.Count -and $running.Count -lt $par) {
            $c = $queue.Dequeue()
            $pkg = $pkgs[$c.Target.Version]
            $jobArgs = @($c.Fqdn, $pkg.Path, (Get-CredentialFor $c.Fqdn), $pkg.Version, $ClientUpgradeCode, [bool]$script:Force, $ClientStaging)
            $job = if ($script:HasThreadJob) { Start-ThreadJob -ScriptBlock $ClientInstallJob -ArgumentList $jobArgs -ThrottleLimit 50 }
                   else { Start-Job -ScriptBlock $ClientInstallJob -ArgumentList $jobArgs }
            $running[$job.Id] = @{ Job = $job; Client = $c; Start = Get-Date }
            Set-ClientRow $c 'Installing' 'Installing...'
        }
        foreach ($id in @($running.Keys)) {
            $item = $running[$id]
            $job = $item.Job
            if ($job.State -in 'NotStarted', 'Running') {
                if (((Get-Date) - $item.Start).TotalMinutes -gt 20) {
                    Stop-Job $job -ErrorAction SilentlyContinue; Remove-Job $job -Force -ErrorAction SilentlyContinue
                    $running.Remove($id); $done++
                    Set-ClientRow $item.Client 'Failed' 'Timed out after 20 min'
                    Write-Log "[$($item.Client.Name)] timed out after 20 minutes." Error
                }
                continue
            }
            $res = Receive-Job $job -ErrorAction SilentlyContinue | Select-Object -Last 1
            Remove-Job $job -Force -ErrorAction SilentlyContinue
            $running.Remove($id); $done++
            $c = $item.Client
            if (-not $res) { $res = [pscustomobject]@{ State = 'Failed'; Status = 'No result from the job'; Detail = ''; Version = $null } }
            if ($res.Version) { $c.Version = $res.Version }
            Set-ClientRow $c $res.State $res.Status $res.Detail
            $lvl = switch ($res.State) { 'Done' { 'Success' } 'Up to date' { 'Success' } 'Restart needed' { 'Warn' } default { 'Error' } }
            Write-Log "[$($c.Name)] $($res.Status)$(if ($res.Detail) { " - $($res.Detail)" })" $lvl
        }
        Set-Status "Updating StifleR clients: $done of $total finished, $($running.Count) running..." $Theme.Accent
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 250
    }
    $all = @($sel | Where-Object { $_.Target.Channel })
    $ok = @($all | Where-Object { $_.State -in 'Done', 'Up to date' }).Count
    $rs = @($all | Where-Object { $_.State -eq 'Restart needed' }).Count
    $bad = $all.Count - $ok - $rs
    foreach ($c in $todo) { if ($c.State -in 'Done', 'Up to date') { $c.Selected = $false } }
    # The extracted client MSI is kept only while something still needs it
    if (-not $bad) { foreach ($p in $pkgs.Values) { Remove-Item -LiteralPath $p.Folder -Recurse -Force -ErrorAction SilentlyContinue } }
    Show-Clients
    Write-Log "Clients: $ok updated, $rs need a restart, $bad failed. StifleR shows the new versions once the clients reconnect (Check for updates)." $(if ($bad) { 'Warn' } else { 'Success' })
    Set-Status "Clients: $ok updated$(if ($rs) { ", $rs need a restart" })$(if ($bad) { ", $bad failed - see the Status column" })." $(if ($bad) { $Theme.Warn } else { $Theme.Ok })
}

function Get-CheckGaps {
    <#
      2.2.0: what Check for updates needs before it can run. Returns @{ Focus; Text } or $null.
      Boot image / passcode are not needed here - they are asked at Install.
    #>
    if (-not $script:TargetChosen) { return @{ Focus = 'Target'; Text = 'First run: choose where to check - this computer or remote servers - then click Done' } }
    if ($script:Settings.TargetMode -eq 'Remote') {
        $api = $script:Settings.ServerSource -eq 'Api'
        if ($api -and -not $script:Settings.StifleRApiUrl) { return @{ Focus = 'Target'; Text = 'Enter the StifleR URL (or switch the server list to Typed in)' } }
        if (-not $api -and -not @($script:RemoteServers).Count) { return @{ Focus = 'Target'; Text = 'Enter at least one server (or take the list from StifleR)' } }
    }
    if (-not $script:Valid.SourceFolder) { return @{ Focus = 'Source'; Text = 'Choose the download folder - updates found by the check are downloaded there' } }
    return $null
}

function Confirm-CheckReady {
    <# Opens Settings with a hint while something Check for updates needs is missing. Returns $true when ready. #>
    $gap = Get-CheckGaps
    if (-not $gap) { return $true }
    Write-Log "Check for updates needs settings: $($gap.Text)" Warn
    Show-Settings -Focus $gap.Focus -Hint $gap.Text
    $gap = Get-CheckGaps
    if ($gap) {
        Set-Status "Not checked - $($gap.Text)." $Theme.Warn
        return $false
    }
    return $true
}

function Confirm-RemoteReady {
    <#
      2.0.0: before a remote step - refresh the list from StifleR (Check for updates, when chosen, or when the list
      is still empty) and test the access once (instead of a separate Test access button).
    #>
    param([switch]$Discover)
    if ($script:Settings.TargetMode -ne 'Remote') { return $true }
    $api = $script:Settings.ServerSource -eq 'Api' -and $script:Settings.StifleRApiUrl
    if ($api -and ($Discover -and $script:Settings.AutoDiscover -eq 'True' -or -not @($script:RemoteServers).Count)) { [void](Invoke-Discover) }
    if (-not @($script:RemoteServers).Count) {
        Write-Log 'No remote servers - open Settings and add servers or set the StifleR URL.' Error
        Set-Status 'No remote servers - see Settings.' $Theme.Err
        return $false
    }
    if ($script:AccessOk -ne $true) {
        if (-not (Test-RemoteAccess)) { return $false }
    }
    return $true
}

function Write-ApiOverview {
    <# Check for updates: versions as reported by the registered services, before reading every server. #>
    param($Releases)
    if (-not $script:Settings.StifleRApiUrl) { return }
    try { $services = @(Get-ApiServices) }
    catch { Write-Log "StifleR API not read: $($_.Exception.Message)" Warn; return }
    Write-Log "StifleR API - $($services.Count) registered service(s):"
    foreach ($s in ($services | Sort-Object Fqdn, Type)) {
        $note = if ($s.Key) { Get-LatestNoteFor -Release $Releases[$s.Key] -Version $s.Version } else { '' }
        $lvl = if (-not $s.Online) { 'Warn' } elseif ($note -like 'OUTDATED*') { 'Info' } else { 'Success' }
        Write-Log "  [API] $($s.Fqdn): $($s.Product) $($s.Version)$(if ($note) { " - $note" })$(if (-not $s.Online) { ' - OFFLINE' })" $lvl
    }
}

function Test-ApiAfterInstall {
    <#
      After Install: the updated services must re-register with the new version, online, with a fresh heartbeat.
      Checks every 15 s for up to 3 minutes (window stays responsive). StifleR Server / Dashboards are not
      registered; for StifleR Server the API answering again is the check.
    #>
    param($Products)
    if (-not $script:Settings.StifleRApiUrl) { return }
    $byName = @{ 'StifleR Beacon' = 1; 'StifleR ActionHub' = 2; 'iPXE WS' = 8; '2PXE' = 9; 'DeployR' = 11 }
    $expect = @(foreach ($p in @($Products | Where-Object { $_.Status -eq 'Done' })) {
        $short = if ($p.Server) { ($p.Server -split '\.')[0] } else { $env:COMPUTERNAME }
        if ($byName.ContainsKey($p.Name)) { [pscustomobject]@{ Name = $p.Name; Type = $byName[$p.Name]; Host = $short; Version = $p.MsiVersion; Ok = $false } }
    })
    $serverUpdated = @($Products | Where-Object { $_.Status -eq 'Done' -and $_.Name -eq 'StifleR Server' }).Count -gt 0
    if (-not $expect.Count -and -not $serverUpdated) { return }
    Write-Log '--- StifleR API check after install ---'
    $deadline = (Get-Date).AddMinutes(3)
    do {
        $ok = $true
        try {
            $services = @(Get-ApiServices)
            if ($serverUpdated -and -not $script:ApiServerOk) { $script:ApiServerOk = $true; Write-Log 'StifleR Server answers on its API again.' Success }
            foreach ($e in @($expect | Where-Object { -not $_.Ok })) {
                $svc = $services | Where-Object { $_.Type -eq $e.Type -and $_.Host -ieq $e.Host } | Select-Object -First 1
                $ev = ConvertTo-NormalizedVersion $e.Version
                if ($svc -and $svc.Online -and $svc.HeartbeatMin -le 2 -and (ConvertTo-NormalizedVersion $svc.Version) -eq $ev) {
                    $e.Ok = $true
                    Write-Log "[API] $($e.Name) on $($e.Host): $($svc.Version), online, heartbeat $($svc.HeartbeatMin) min ago." Success
                }
                else { $ok = $false }
            }
        }
        catch { $ok = $false }
        if ($ok) { break }
        for ($i = 0; $i -lt 150; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
    } while ((Get-Date) -lt $deadline)
    $script:ApiServerOk = $false
    foreach ($e in @($expect | Where-Object { -not $_.Ok })) {
        $svc = $script:ApiServices | Where-Object { $_.Type -eq $e.Type -and $_.Host -ieq $e.Host } | Select-Object -First 1
        $seen = if ($svc) { "API shows $($svc.Version), $(if ($svc.Online) { 'online' } else { 'offline' }), heartbeat $($svc.HeartbeatMin) min ago" } else { 'not in the API' }
        Write-Log "[API] $($e.Name) on $($e.Host): expected $($e.Version), $seen - the service may not have restarted or re-registered yet." Warn
    }
}

function Close-RemoteSessions {
    foreach ($s in @($script:Sessions.Values)) { Remove-PSSession $s -ErrorAction SilentlyContinue }
    $script:Sessions = @{}
}

function Get-LocalZipFor {
    # Newest local zip for a release key (same patterns as local mode)
    param([string]$Key)
    $pattern = switch ($Key) { 'stifler' { 'StifleR*.zip' } '2pxe' { '2PXE-*.zip' } 'ipxews' { 'iPXEAnywhereWS-*.zip' } 'deployr' { 'DeployR-*.zip' } }
    Get-ChildItem -Path $sourceFolder -Filter $pattern -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Get-NeededKeys {
    # Which packages a server needs, from its installed products
    param($Apps)
    $keys = @()
    if (@($Apps | Where-Object { $_.DisplayName -like '2Pint Software StifleR*' }).Count) { $keys += 'stifler' }
    if (@($Apps | Where-Object { $_.DisplayName -like '2Pint Software iPXE Anywhere 2PXE*' -or $_.DisplayName -like '2Pint Software PXE Server*' }).Count) { $keys += '2pxe' }
    if (@($Apps | Where-Object { $_.DisplayName -like '2Pint Software iPXE Anywhere Web Service*' }).Count) { $keys += 'ipxews' }
    if (@($Apps | Where-Object { $_.DisplayName -match [regex]::Escape('2Pint Software DeployR') }).Count) { $keys += 'deployr' }
    return $keys
}

function Invoke-RemoteAnalysis {
    $gridProducts.Rows.Clear()
    $script:Products = @()
    $script:Mode = 'Analyze'
    $script:DownloadTargets = @{}
    $script:Force = $checkForce.Tag.Checked
    Write-Log "--- Analyze (remote: $($script:RemoteServers -join ', ')) ---"
    foreach ($server in $script:RemoteServers) {
        try {
            Set-Status "Analyzing $server..." $Theme.Accent
            $inv = Invoke-RemoteEngine -Server $server -Mode 'Inventory'
            $script:RemoteInventory[$server] = $inv
            $prep = Invoke-RemoteEngine -Server $server -Mode 'Prepare' -Data @{ Staging = $RemoteStaging }
            $zips = @{}; $localZips = @{}
            foreach ($key in Get-NeededKeys $inv.Apps) {
                $local = Get-LocalZipFor $key
                if (-not $local) { Write-Log "[$server] No local $key zip in $sourceFolder - run Check for updates / Download first." Warn; continue }
                $remotePath = "$RemoteStaging\$($local.Name)"
                $have = $prep.Files[$local.Name]
                if ($have -and [long]$have -eq $local.Length) { Write-Log "[$server] $($local.Name) already on the server." }
                else {
                    Set-Status "Copying $($local.Name) to $server..." $Theme.Accent
                    Write-Log "[$server] Copying $($local.Name) ($('{0:N1}' -f ($local.Length / 1MB)) MB)..."
                    [System.Windows.Forms.Application]::DoEvents()
                    [void](Invoke-NonBlocking -What "Copying $($local.Name) to $server" -TimeoutSec 3600 -ArgumentList $local.FullName, $remotePath, (Get-RemoteSession $server) -ScriptBlock {
                        param($Path, $Destination, $Session)
                        Copy-Item -Path $Path -Destination $Destination -ToSession $Session -Force -ErrorAction Stop
                    })
                }
                $zips[$key] = $remotePath; $localZips[$key] = $local.FullName
            }
            Set-Status "Extracting and comparing on $server..." $Theme.Accent
            $res = Invoke-RemoteEngine -Server $server -Mode 'Analyze' -Data @{ Staging = $RemoteStaging; Zips = $zips; Force = $script:Force }
            foreach ($rec in @($res.Recs)) {
                $p = New-Product -Name $rec.Name -Kind $rec.Kind -Title $rec.Title
                $p.Server = $server
                $p.Installed = [bool]$rec.Installed
                $p.InstalledVersion = [string]$rec.InstalledVersion
                $p.MsiVersion = [string]$rec.MsiVersion
                $p.FileName = [string]$rec.FileName
                $p.Status = [string]$rec.Status
                $p.Remote = $rec
                $key = switch ($rec.Kind) { 'StifleR' { 'stifler' } '2PXE' { '2pxe' } 'iPXEWS' { 'ipxews' } 'DeployR' { 'deployr' } }
                if ($rec.ZipPath) { $p.ZipPath = $localZips[$key] }
                Add-ProductRow $p
                if ($rec.Note) { Set-ProductStatus $p $p.Status ([string]$rec.Note) }
            }
        }
        catch { Write-Log "[$server] $($_.Exception.Message)" Error }
    }
    Sort-ProductRows
    $pending = @($script:Products | Where-Object { $_.Status -eq 'Update' }).Count
    if ($pending) { Set-Status "$pending update(s) ready on the server(s)." $Theme.Accent; Write-Log "Analyze finished: $pending update(s) available." Success }
    else { Set-Status 'Nothing to update on the server(s).' $Theme.Ok; Write-Log 'Analyze finished: nothing to update.' Success }
}

function Invoke-RemoteInstall {
    param($Todo, [string]$BootImageId, [string]$GenerateScriptPath, [int]$Delay, [bool]$SkipRegen)
    Write-Log '--- Install (remote) ---'
    foreach ($group in @($Todo | Group-Object { $_.Server })) {
        $server = $group.Name
        foreach ($p in $group.Group) { Set-ProductStatus $p 'Installing' }
        Set-Status "Installing on $server..." $Theme.Accent
        try {
            $data = @{
                Recs = @($group.Group | ForEach-Object { $_.Remote })
                Force = $script:Force; SkipRegen = $SkipRegen; BootImageId = $BootImageId; Generate = $GenerateScriptPath
                Delay = $Delay; Passcode = $(if ($script:RunPasscode) { $script:RunPasscode } else { '' }); ChildScript = $DeployRChildScript; Staging = $RemoteStaging
            }
            $res = Invoke-RemoteEngine -Server $server -Mode 'Install' -Data $data
            foreach ($rec in @($res.Recs)) {
                $p = $group.Group | Where-Object { $_.Name -eq $rec.Name } | Select-Object -First 1
                if ($p) { Set-ProductStatus $p ([string]$rec.Status) ([string]$rec.Note) }
            }
        }
        catch {
            Write-Log "[$server] $($_.Exception.Message)" Error
            foreach ($p in $group.Group) { if ($p.Status -eq 'Installing') { Set-ProductStatus $p 'Failed' $_.Exception.Message } }
        }
    }
    # Local zips: removed when every product on every server that used them is Done
    $local = @($script:Products | Where-Object { $_.ZipPath } | Group-Object { $_.ZipPath })
    foreach ($g in $local) {
        if (@($g.Group | Where-Object { $_.Status -ne 'Done' }).Count -eq 0) { Remove-OwnedItem -Path $g.Name -What 'package' }
    }
}

function Invoke-Install {
    $todo = @($script:Products | Where-Object { $_.Status -eq 'Update' })
    if ($todo.Count -eq 0) { return }

    # Boot image ID / delay / passcode are confirmed in the Install dialog (only when DeployR is in the list)
    $generatePath = $script:Settings.GenerateScriptPath
    $script:Force = $checkForce.Tag.Checked
    $isRemote = [bool]$script:RemoteServers.Count

    $choice = Show-InstallDialog -Todo $todo -IsRemote $isRemote
    if (-not $choice) { Write-Log 'Install cancelled.'; return }
    $skipRegen = $choice.SkipRegen
    $bootImageId = $choice.BootImageId
    $delay = $choice.Delay
    $script:RunPasscode = $choice.Passcode
    if (@($todo | Where-Object { $_.Kind -eq 'DeployR' }).Count) {
        if ($skipRegen) { Write-Log 'DeployR: boot image regeneration switched off for this run.' Warn }
        else { Write-Log "DeployR: boot image $bootImageId is regenerated $delay s after the service starts." }
    }
    try {

        if ($isRemote) {
            Invoke-RemoteInstall -Todo $todo -BootImageId $bootImageId -GenerateScriptPath $generatePath -Delay $delay -SkipRegen $skipRegen
            Test-ApiAfterInstall $todo
            $failed = @($todo | Where-Object { $_.Status -eq 'Failed' }).Count
            $restart = @($todo | Where-Object { $_.Status -eq 'Restart needed' }).Count
            if ($failed) { Set-Status "Finished with $failed failure(s). See the activity log and C:\Windows\Temp\*.log on the server." $Theme.Err }
            elseif ($restart) { Set-Status 'Finished. A server restart is required to complete the update.' $Theme.Warn }
            else { Set-Status 'Finished.' $Theme.Ok }
            Write-Log 'Install finished.' Success
            return
        }

        Write-Log '--- Install ---'
        foreach ($p in $todo) { Set-ProductStatus $p 'Pending' }

        #Close Event Viewer and 2Pint Config Editor before any product installer starts
        $BlockingUiProcesses = @(Get-CimInstance -ClassName Win32_Process -Filter "Name = 'mmc.exe' OR Name = 'eventvwr.exe' OR Name = 'TwoPint.ConfigEditor.Wpf.exe'" -ErrorAction Stop |
            Where-Object {
                $_.Name -eq 'eventvwr.exe' -or
                $_.Name -eq 'TwoPint.ConfigEditor.Wpf.exe' -or
                $_.CommandLine -match '(?i)\beventvwr\.msc\b'
            })
        if ($BlockingUiProcesses.Count -gt 0) {
            Write-Log 'Closing Event Viewer and 2Pint Config Editor before installing updates. Unsaved work may be lost.' Warn
            foreach ($BlockingUiProcess in $BlockingUiProcesses) {
                $ProcessDescription = if ($BlockingUiProcess.Name -eq 'TwoPint.ConfigEditor.Wpf.exe') { '2Pint Config Editor' } else { 'Event Viewer' }
                Write-Log "Closing $ProcessDescription (PID $($BlockingUiProcess.ProcessId))"
                Stop-Process -Id $BlockingUiProcess.ProcessId -Force -ErrorAction Stop
            }
        }

        # StifleR in the original script's order (Server first). The grid is sorted by name, so the order is set here explicitly.
        $StifleROrder = @('StifleR Server', 'StifleR Dashboards', 'StifleR WMI Agent', 'StifleR ActionHub', 'StifleR Beacon')
        foreach ($p in @($todo | Where-Object { $_.Kind -eq 'StifleR' } | Sort-Object { [array]::IndexOf($StifleROrder, $_.Name) })) { Install-StifleRComponent $p }
        foreach ($p in @($todo | Where-Object { $_.Kind -eq '2PXE' })) { Install-TwoPxe $p }
        foreach ($p in @($todo | Where-Object { $_.Kind -eq 'iPXEWS' })) { Install-IpxeWs $p }
        foreach ($p in @($todo | Where-Object { $_.Kind -eq 'DeployR' })) {
            Install-DeployR -Product $p -BootImageId $bootImageId -GenerateScriptPath $generatePath `
                -RegenerateDelaySeconds $delay -SkipRegenerate $skipRegen
        }

        $failed = @($todo | Where-Object { $_.Status -eq 'Failed' }).Count
        $restart = @($todo | Where-Object { $_.Status -eq 'Restart needed' }).Count
        if ($failed) { Set-Status "Finished with $failed failure(s). See the activity log and C:\Windows\Temp\*.log" $Theme.Err }
        elseif ($restart) { Set-Status 'Finished. A restart is required to complete the update.' $Theme.Warn }
        else { Set-Status 'Finished.' $Theme.Ok }
        Test-ApiAfterInstall $todo
        Write-Log 'Install finished.' Success
        Invoke-PostInstallCleanup $todo
    }
    finally { $script:RunPasscode = $null }   # the passcode is not kept after the run
}

# ---------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------
$buttonCheck.Add_Click({
    if ($script:Busy) { return }
    $script:Busy = $true; Update-Buttons
    try {
        if ($script:View -eq 'Clients') { Invoke-ClientCheck }
        elseif ((Confirm-CheckReady) -and (Confirm-RemoteReady -Discover)) { Invoke-CheckForUpdates }
    }
    catch { Write-Log "Check for updates failed: $($_.Exception.Message)" Error; Set-Status 'Check for updates failed - see the activity log.' $Theme.Err }
    finally { $script:Busy = $false; Update-Buttons }
})

$buttonInstall.Add_Click({
    if ($script:Busy) { return }
    $script:Busy = $true; Update-Buttons
    try { if ($script:View -eq 'Clients') { Invoke-ClientUpdate } else { Invoke-UpdateFlow } }
    catch { Write-Log "Update failed: $($_.Exception.Message)" Error; Set-Status 'Update failed - see the activity log.' $Theme.Err }
    finally { $script:Busy = $false; Update-Buttons }
})


$checkForce.Tag.OnChange = {
    $script:Force = $checkForce.Tag.Checked
    if ($script:Products.Count -gt 0 -and -not $script:Busy) { Update-Decisions }
}

$form.Add_FormClosed({ Close-RemoteSessions })
$form.Add_FormClosing({
    if ($script:Busy) {
        $_.Cancel = $true
        [void](Show-UpdateRDialog -Title 'Still working' -Kind Warning -Message 'Wait until the current step has finished before closing.')
    }
})

# Setup events
$buttonSetup.Add_Click({ if (-not $script:Busy) { Show-Settings } })
$buttonSettingsDone.Add_Click({
    $srcOk = Update-SourceField $textSource.Text
    $bootOk = Update-BootFields
    $srvOk = Update-ServersField $textServers.Text
    $apiOk = if ($script:Settings.TargetMode -eq 'Remote' -and $script:Settings.ServerSource -eq 'Api') { Update-ApiField } else { $true }
    $clientOk = Update-ClientFields
    if ($srcOk -and $bootOk -and $srvOk -and $apiOk -and $clientOk) {
        $script:TargetChosen = $true
        Save-Settings                       # also stores the target mode on the first run
        $settingsForm.DialogResult = 'OK'; $settingsForm.Hide()
    }
    else { $labelSettingsHint.Text = "$Dot  Fix the fields marked in red first"; $labelSettingsHint.ForeColor = $Theme.Err }
})
$radioLocal.Tag.OnChange = { Set-TargetMode 'Local' }
$radioRemote.Tag.OnChange = { Set-TargetMode 'Remote' }
$radioApi.Tag.OnChange = { Set-ServerSource 'Api' }
$radioManual.Tag.OnChange = { Set-ServerSource 'Manual' }
$checkAutoDiscover.Tag.OnChange = { $script:Settings.AutoDiscover = [string][bool]$checkAutoDiscover.Tag.Checked; Save-Settings }
$textApi.Add_Leave({ [void](Update-ApiField) })
$textApi.Add_KeyDown({ if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; [void](Update-ApiField) } })
$textSource.Add_Leave({ [void](Update-SourceField $textSource.Text) })
$textSource.Add_KeyDown({ if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; [void](Update-SourceField $textSource.Text) } })
foreach ($box in @($textBootImage, $textDelay, $textGenerate)) {
    $box.Add_Leave({ [void](Update-BootFields) })
    $box.Add_KeyDown({ if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; [void](Update-BootFields) } })
}
$buttonDiscover.Add_Click({
    if ($script:Busy) { return }
    $script:Busy = $true; Update-Buttons
    try { if (Update-ApiField) { [void](Invoke-Discover) } }
    catch { Write-Log "Discover failed: $($_.Exception.Message)" Error }
    finally { $script:Busy = $false; Update-Buttons }
})
$buttonCredentials.Add_Click({
    if ($script:Busy) { return }
    [void](Update-ServersField $textServers.Text)
    Show-CredentialDialog
    Close-RemoteSessions                   # next step reconnects with the new credentials
    $script:AccessOk = $null
    Update-CredentialLabel
    $setupStrip.Invalidate($true); Update-SetupTips
})
$buttonTestAccess.Add_Click({
    if ($script:Busy) { return }
    if (-not (Update-ServersField $textServers.Text)) { return }
    $script:Busy = $true; Update-Buttons
    try { [void](Test-RemoteAccess) }
    catch { Write-Log "Test access failed: $($_.Exception.Message)" Error }
    finally { $script:Busy = $false; Update-Buttons }
})
$textServers.Add_Leave({ [void](Update-ServersField $textServers.Text) })
$textServers.Add_KeyDown({ if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; [void](Update-ServersField $textServers.Text) } })
$textModule.Add_Leave({ if ((Get-CleanPath $textModule.Text) -ne $script:DeployRModulePath -or -not $script:Valid.Module) { [void](Update-ModuleField $textModule.Text) } })
$textModule.Add_KeyDown({ if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; [void](Update-ModuleField $textModule.Text) } })
$buttonModuleBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Folder of the DeployR.Utility module'
    if ($textModule.Text -and (Test-Path -LiteralPath $textModule.Text)) { $dlg.SelectedPath = $textModule.Text }
    if ($dlg.ShowDialog() -eq 'OK') { [void](Update-ModuleField $dlg.SelectedPath) }
})
$buttonSourceBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Folder the zip files are downloaded to and read from'
    if ($textSource.Text -and (Test-Path -LiteralPath $textSource.Text)) { $dlg.SelectedPath = $textSource.Text }
    if ($dlg.ShowDialog() -eq 'OK') { [void](Update-SourceField $dlg.SelectedPath) }
})
$buttonGenerateBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Generate.ps1|Generate.ps1|PowerShell scripts (*.ps1)|*.ps1'
    $dir = Split-Path -Path $textGenerate.Text -Parent -ErrorAction SilentlyContinue
    if ($dir -and (Test-Path -LiteralPath $dir)) { $dlg.InitialDirectory = $dir }
    if ($dlg.ShowDialog() -eq 'OK') { $textGenerate.Text = $dlg.FileName; [void](Update-BootFields) }
})

# Startup: restore + check the saved setup; collapse it when the required values are valid
$textBootImage.Text = $script:Settings.BootImageId
$textDelay.Text = $script:Settings.RegenerateDelaySeconds
$textGenerate.Text = $script:Settings.GenerateScriptPath
[void](Update-SourceField $script:Settings.SourceFolder)
[void](Update-BootFields)
# DeployR.Utility: saved path, default path, then search under Program Files\2Pint Software (as AppFetchR)
$moduleFound = $false
foreach ($candidate in @($script:Settings.DeployRModulePath, $DefaultModulePath) | Where-Object { $_ } | Select-Object -Unique) {
    if (Test-Path -LiteralPath (Get-CleanPath $candidate)) { if (Update-ModuleField $candidate) { $moduleFound = $true; break } }
}
if (-not $moduleFound) {
    $searchRoot = Join-Path $env:ProgramFiles '2Pint Software'
    $hit = if (Test-Path -LiteralPath $searchRoot) {
        Get-ChildItem -LiteralPath $searchRoot -Recurse -Depth 6 -File -Filter 'DeployR.Utility.psd1' -ErrorAction SilentlyContinue | Select-Object -First 1
    }
    if (-not ($hit -and (Update-ModuleField $hit.DirectoryName))) { [void](Update-ModuleField $script:Settings.DeployRModulePath) }
}
# 2.0.0 settings: derive mode / list source from older setups
$script:TargetChosen = [bool]$script:Settings.TargetMode -or [bool]$script:Settings.RemoteServers   # older setups: already chosen
if (-not $script:Settings.TargetMode) { $script:Settings.TargetMode = if ($script:Settings.RemoteServers) { 'Remote' } else { 'Local' } }
if (-not $script:Settings.ServerSource) { $script:Settings.ServerSource = if ($script:Settings.StifleRApiUrl) { 'Api' } else { 'Manual' } }
if (-not $script:Settings.AutoDiscover) { $script:Settings.AutoDiscover = 'True' }
$textApi.Text = $script:Settings.StifleRApiUrl
if ($script:Settings.StifleRApiUrl) { Set-FieldState -Box $null -StatusLabel $labelApiStatus -Ok $true -Message 'OK' }
$textServers.Text = $script:Settings.RemoteServers
[void](Update-ServersField $script:Settings.RemoteServers)
$textClientSuffix.Text = $script:Settings.ClientDnsSuffix
$textClientParallel.Text = $script:Settings.ClientParallel
[void](Update-ClientFields)
[void](Update-BootFields)        # again, now that the target mode is known (Generate.ps1 only matters locally)
Update-CredentialLabel
# 2.2.0: Settings is opened by Check for updates when something it needs is missing (not at start)

$form.Add_Shown({
    Set-View 'Servers'
    if (Get-CheckGaps) { Set-Status 'Click Check for updates - it asks for the missing settings first.' $Theme.Accent }
    # Required module check: DeployR.Utility comes with the DeployR client (not from PSGallery), so it can only be reported
    if ($script:Valid.Module) { Write-Log "Module DeployR.Utility present ($script:DeployRModulePath)." Success }
    else { Write-Log 'Module DeployR.Utility not found (installed with the DeployR client). Boot image regeneration on this computer is not available - set it in Settings.' Warn }
    if (-not $script:IsAdmin) { Write-Log 'Not running as administrator: Check for updates only (remote servers can still be updated).' Warn }
    $loaded = @((Get-Process -Id $PID).Modules | Where-Object { $_.FileName -like '*\2Pint Software\DeployR\*' })
    if ($loaded.Count) {
        Write-Log "This PowerShell process (PID $PID) already has DeployR files loaded - a DeployR update would have to close it. Start UpdateR in a new process: pwsh -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" Warn
    }
    if ($script:SettingsLoadNote) { Write-Log $script:SettingsLoadNote Warn }
    if ($script:CredLoadNote) { Write-Log $script:CredLoadNote Warn }
    if ($script:RemoteServers.Count) { Write-Log (Get-CredentialSummary) }
    if (-not $script:IsDomainJoined -and $script:RemoteServers.Count -and -not $script:Creds.Count) {
        Write-Log 'This computer is not in a domain: set credentials (Settings > Account...) and add the servers to TrustedHosts (Test now shows the command).' Warn
    }
    Write-Log "Source: $sourceFolder"
    $shared = if ($SettingsPath -eq $SharedSettingsPath) { 'shared with everyone who starts this copy' } else { "only for $env:USERNAME - the script folder is not writable" }
    Write-Log "Setup saved in $SettingsPath ($shared)."
    # (2.2.0: missing settings are asked by Check for updates)
})

[void]$form.ShowDialog()
