<#
.SYNOPSIS
    DeployR AppFetchR - add winget applications to DeployR in a few clicks, and clean up
    DeployR content that is no longer used.

.DESCRIPTION
    DeployR AppFetchR is a PowerShell 7 GUI (Windows Forms, dark theme) that turns winget
    packages into ready-to-deploy DeployR Application content items.

    Workflow
      1. First run: point the tool at the DeployR.Utility module and an application source
         root. Both are validated and remembered; DeployR.Utility is found automatically when
         installed in the default location. Once valid, the setup collapses into a one-line
         summary ("Edit setup" opens it again).
      2. Enter the DeployR passcode and click Connect. The tool confirms the connection and
         loads the existing content items.
      3. Search winget (Ctrl+F jumps to the search box). Click a result to see publisher,
         description, licence, homepage, installer type and whether a silent install can be
         generated automatically. The "In DeployR" column shows Yes / Older version / -.
      4. Tick the apps you need (click, double-click a row or press Space).
      5. Click "Add N to DeployR". For each selected app the tool:
           - creates   <source root>\<App name>\<Version>
           - downloads the installer and its manifest with `winget download`
           - verifies the installer SHA256 hash against the manifest (mismatch = not uploaded)
           - builds a silent install command from the manifest (InstallerType / InstallerSwitches)
           - creates a DeployR Content Item named "<Name> <arch> <version>" (e.g. "7-Zip x64 26.06")
             with a description taken from the manifest, and an active content version
             pointing at the version folder

    Supported automatically: msi, wix, inno, nullsoft, burn, and exe installers whose manifest
    defines a Silent switch. Everything else (zip, portable, msix/appx, exe without a Silent
    switch) is marked "Manual" and skipped - the downloaded files stay in the version folder.

    Clean up tab (2.0)
      - Lists every content item version with its size, status and where it is used: task
        sequence versions (any status), boot images (certificate, drivers, StifleR client,
        WinRE, extra files) and step definitions.
      - Findings: Unused (not referenced anywhere), Old version (not referenced and older than
        the newest 1/2/3 versions), Duplicate (unused, same name + number/"copy" or same hash).
        DeployR's own content (readOnly / system IDs) is Protected; In use and Kept rows can't
        be ticked. Analysis stops (nothing deletable) if any source can't be read completely.
      - Deleting: tick rows one by one, then "Delete N selected" re-checks every tick against
        DeployR, asks for confirmation, exports each item to the backup folder (optional
        "Skip backup") and removes the whole item or only the ticked versions.
      - Source folders (optional tick, off by default): a folder inside the application source
        root is cleaned up only if it holds exactly the files DeployR has for that version
        (paths and sizes) and only one folder matches. It is moved into the backup run folder,
        or deleted permanently when the backup is skipped.
      - "Unused" means not referenced in DeployR's configuration. Content chosen at runtime
        (e.g. apps added to a list variable by a script) can't be seen.
      - Every export, delete and restore is logged to <backup folder>\AppFetchR-DeleteLog.csv.

    Restore tab (2.0)
      - Lists exported versions that are not in DeployR. A deleted item is imported again with
        Import-DeployRContentItem (original ID and version numbers); a version of an item that
        still exists is added as a new version (next free number). -Force is never used, so
        nothing in DeployR is overwritten.

.EXAMPLE
    PS> Unblock-File .\DeployR-AppFetchR.ps1
    PS> pwsh -ExecutionPolicy Bypass -File .\DeployR-AppFetchR.ps1

    Starts the GUI. -ExecutionPolicy Bypass applies to this process only.

.NOTES
    Name        : DeployR-AppFetchR.ps1
    Version     : 2.0.0
    Date        : 2026-12-01
    Author      : d11n
    Co-author   : Claude (Anthropic) - AI pair programming assistant
    License     : GNU General Public License v3.0 (GPL-3.0) - see LICENSE in the repository
    Repository  : https://github.com/d11n/2Pint

    Requirements
      - Windows, PowerShell 7.0 or later
      - winget 1.8 or later (needed for `winget download`) - offered to install/update if missing
      - DeployR.Utility PowerShell module (installed with the DeployR client)
      - PowerShell modules Microsoft.WinGet.Client and powershell-yaml - offered to install
        from PSGallery (current user scope) if missing
      - Internet access to winget sources and vendor download sites
      - The DeployR passcode (Configure DeployR > Security Settings on the DeployR server)

    Settings
      %APPDATA%\DeployR-AppFetchR\settings.json stores the DeployR.Utility path, the
      application source root, the selected architecture, the backup folder and the number
      of versions to keep. Only validated values are
      written. The DeployR passcode is never stored.

    Safety and behaviour
      - Import never overwrites or deletes DeployR content. If an item with the same name
        exists, you are asked to Skip or upload it again as an additional content version.
      - Only the Clean up tab deletes, and only rows you tick, after a re-check and a
        confirmation. Deleted content can't be undone in DeployR; restore an export with
        Import-DeployRContentItem. With "Skip backup" nothing is kept.
      - Imported items are created with status Active on the DeployR server you connect to.
        Test with a non-critical app (or a test server) first.
      - Updating winget via Repair-WinGetPackageManager changes winget machine-wide.
      - On startup the selected DeployR.Utility module is imported to validate it; point the
        tool only at the genuine 2Pint module.
      - winget packages come from the community-moderated winget-pkgs repository. The hash
        check proves the file matches its manifest, not that the vendor installer is safe -
        import only applications approved in your organisation.

    Known limitations
      - App details (right panel) are read from `winget show`, which is printed in the Windows
        display language; on non-English systems the panel may show "Details unavailable".
        Search and import are not affected (they use the manifest).
      - x86 and x64 of the same version share one version folder; importing the other
        architecture into an existing folder is blocked with a clear message.
      - Always imports the latest winget version of a package; older versions are not selectable.
      - The DeployR content item description is capped at 500 characters.
      - "In DeployR" is matched by item name ("<Name> <arch> <version>"), using the selected
        architecture. Items renamed in DeployR, or imported by other tools, are not recognised.
      - Whether a wrong passcode is reported by Connect-DeployR or only by the next DeployR call
        depends on the DeployR.Utility module; Connect reports success only after content items
        were read successfully.
      - Download progress within a single file is not shown (winget does not expose it).

    Release notes: see CHANGELOG.md in the repository, or the GitHub Releases page.
#>

#Requires -Version 7.0

$AppVersion = '2.0.0'
$AppTitle = 'DeployR AppFetchR'
$AppSubtitle = "Import and clean up DeployR content  -  v$AppVersion"
$DefaultDeployRModulePath = 'C:\Program Files\2Pint Software\DeployR\Client\PSModules\DeployR.Utility'
$DefaultSourceRoot = if (Test-Path 'D:\') { 'D:\DeployR Source Files\Applications' } else { 'C:\DeployR Source Files\Applications' }
$DefaultBackupFolder = if (Test-Path 'D:\') { 'D:\DeployR Backup\AppFetchR' } else { 'C:\DeployR Backup\AppFetchR' }
$SettingsPath = Join-Path $env:APPDATA 'DeployR-AppFetchR\settings.json'

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------------------------------------------------------------------------
# Theme - dark, UniFi-like, muted accents
# ---------------------------------------------------------------------------
function ConvertTo-Color { param([string]$Hex) [System.Drawing.ColorTranslator]::FromHtml($Hex) }
$Theme = @{
    Bg         = ConvertTo-Color '#16181D'   # window
    Panel      = ConvertTo-Color '#1E2128'   # inputs, grids
    PanelAlt   = ConvertTo-Color '#22252D'   # alternating rows
    Header     = ConvertTo-Color '#2A2E37'   # grid headers, secondary buttons
    Border     = ConvertTo-Color '#363B45'
    Text       = ConvertTo-Color '#DADDE3'
    Muted      = ConvertTo-Color '#8A909C'
    Accent     = ConvertTo-Color '#3D7EBF'   # muted UniFi blue
    AccentHov  = ConvertTo-Color '#4A8BCC'
    Selection  = ConvertTo-Color '#2C4A6B'
    Ok         = ConvertTo-Color '#5FA877'
    Warn       = ConvertTo-Color '#C9A24E'
    Err        = ConvertTo-Color '#C96A6A'
    ErrHov     = ConvertTo-Color '#D67B7B'
}
$FontNormal = New-Object System.Drawing.Font('Segoe UI', 10)
$FontSmall = New-Object System.Drawing.Font('Segoe UI', 9)
$FontLabel = New-Object System.Drawing.Font('Segoe UI Semibold', 9.5)
$FontTitle = New-Object System.Drawing.Font('Segoe UI Semibold', 18)
$FontSection = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
$FontButtonPrimary = New-Object System.Drawing.Font('Segoe UI Semibold', 10)

# Dark title bar (Windows 10 1809+ / Windows 11); silently ignored elsewhere
if (-not ('AppFetchRNative' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AppFetchRNative {
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
    [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)]
    public static extern int SetWindowTheme(IntPtr hwnd, string appName, string idList);
}
'@
}
function Set-DarkTitleBar {
    param([System.Windows.Forms.Form]$Window)
    $Window.Add_HandleCreated({
        param($s, $e)
        try { $v = 1; [void][AppFetchRNative]::DwmSetWindowAttribute($s.Handle, 20, [ref]$v, 4) } catch {}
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
    # Paints the control's parent colour, then a smooth rounded box with optional border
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
    <# Owner-drawn rounded button. -Primary = accent; Tag.Selected = accent too (segmented use). #>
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
    if ($Primary) { $b.Font = $FontButtonPrimary }
    if ($Danger) { $b.Font = $FontButtonPrimary }
    $b.Tag = @{ Primary = [bool]$Primary; Danger = [bool]$Danger; Selected = $false; Hover = $false; Down = $false }

    $b.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
    $b.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Tag.Down = $false; $this.Invalidate() })
    $b.Add_MouseDown({ $this.Tag.Down = $true; $this.Invalidate() })
    $b.Add_MouseUp({ $this.Tag.Down = $false; $this.Invalidate() })
    $b.Add_EnabledChanged({ $this.Invalidate() })
    $b.Add_Paint({
        param($s, $e)
        $t = $s.Tag
        $accent = $t.Primary -or $t.Selected
        if (-not $s.Enabled) {
            $fill = $Theme.Header; $border = $Theme.Header; $fore = $Theme.Muted
        }
        elseif ($t.Danger) {
            $fill = if ($t.Hover -and -not $t.Down) { $Theme.ErrHov } else { $Theme.Err }
            $border = $fill; $fore = [System.Drawing.Color]::White
        }
        elseif ($accent) {
            $fill = if ($t.Down) { $Theme.Accent } elseif ($t.Hover) { $Theme.AccentHov } else { $Theme.Accent }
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
    <#
      Rounded input: a painted host panel with a borderless TextBox inside.
      The host is added to -Parent; the TextBox is returned (host is in .Tag).
      Border turns accent while the field has focus.
    #>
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

function New-RoundedContainer {
    <# Rounded panel that hosts a grid or log (docked inside with padding). #>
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
    $h = $Grid.ColumnHeadersDefaultCellStyle
    $h.BackColor = $Theme.Panel; $h.ForeColor = $Theme.Muted; $h.Font = $FontLabel
    $h.SelectionBackColor = $Theme.Panel; $h.SelectionForeColor = $Theme.Muted
    $h.WrapMode = [System.Windows.Forms.DataGridViewTriState]::False   # headers always on one line
    $c = $Grid.DefaultCellStyle
    $c.BackColor = $Theme.Panel; $c.ForeColor = $Theme.Text; $c.Font = $FontSmall
    $c.SelectionBackColor = $Theme.Selection; $c.SelectionForeColor = $Theme.Text
    $Grid.AlternatingRowsDefaultCellStyle.BackColor = $Theme.PanelAlt
}

function Show-AppFetchRDialog {
    <# Dark replacement for MessageBox. Returns 'Yes', 'No' or 'OK'. #>
    param(
        [string]$Title,
        [string]$Message,
        [ValidateSet('OK', 'YesNo')][string]$Buttons = 'OK',
        [ValidateSet('Info', 'Question', 'Warning', 'Error')][string]$Kind = 'Info',
        [string]$YesText = 'Yes',
        [string]$NoText = 'No',
        # Optional tick boxes above the buttons: @(@{ Text = '...'; CheckedYesText = '...' }, ...)
        # A box with CheckedYesText turns the Yes button red with that text while ticked.
        # Results: $script:DialogChecks[i] = $true/$false
        [object[]]$Checks = @()
    )
    $script:DialogChecks = @($Checks | ForEach-Object { $false })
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
    $checkPanels = @()
    for ($ci = 0; $ci -lt $Checks.Count; $ci++) {
        # Tick box drawn like the grid checkboxes; a "danger" box (CheckedYesText) is red when ticked
        $c = $Checks[$ci]
        $check = New-Object System.Windows.Forms.Panel
        $check.Location = New-Object System.Drawing.Point(42, ($btnY - 8))
        $check.Size = New-Object System.Drawing.Size(470, 24)
        $check.BackColor = $Theme.Bg
        $check.Cursor = [System.Windows.Forms.Cursors]::Hand
        $check.Tag = @{ Index = $ci; Checked = $false; Hover = $false; Text = [string]$c.Text; Yes = $null; YesText = $YesText
                        CheckedYesText = [string]$c.CheckedYesText; Danger = [bool]$c.CheckedYesText; All = $null }
        $check.Add_Paint({
            param($s, $e)
            $g = $e.Graphics
            $g.Clear($Theme.Bg)
            $g.SmoothingMode = 'AntiAlias'
            $x = 0; $y = 3; $size = 18
            $on = if ($s.Tag.Danger) { $Theme.Err } else { $Theme.Accent }
            $onHov = if ($s.Tag.Danger) { $Theme.ErrHov } else { $Theme.AccentHov }
            $path = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF($x, $y, $size, $size)) -Radius 5
            if ($s.Tag.Checked) {
                $brush = New-Object System.Drawing.SolidBrush($(if ($s.Tag.Hover) { $onHov } else { $on }))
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
                $pen = New-Object System.Drawing.Pen($(if ($s.Tag.Hover) { $Theme.Muted } else { $Theme.Border }), 1.5)
                $g.DrawPath($pen, $path); $pen.Dispose()
            }
            $path.Dispose()
            $color = if ($s.Tag.Checked -and $s.Tag.Danger) { $Theme.Err } else { $Theme.Text }
            [System.Windows.Forms.TextRenderer]::DrawText($g, $s.Tag.Text, $FontNormal,
                (New-Object System.Drawing.Rectangle(28, 0, ($s.Width - 28), $s.Height)), $color,
                [System.Windows.Forms.TextFormatFlags]'VerticalCenter, SingleLine, EndEllipsis')
        })
        $check.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
        $check.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Invalidate() })
        $check.Add_Click({
            $t = $this.Tag
            $t.Checked = -not $t.Checked
            $script:DialogChecks[$t.Index] = $t.Checked
            if ($t.Yes) {
                # Yes button: red with the danger text while any danger box is ticked
                $danger = @($t.All | Where-Object { $_.Tag.Danger -and $_.Tag.Checked }) | Select-Object -First 1
                $t.Yes.Tag.Danger = [bool]$danger
                $t.Yes.Text = if ($danger) { $danger.Tag.CheckedYesText } else { $t.YesText }
                $t.Yes.Invalidate()
            }
            $this.Invalidate()
        })
        $dlg.Controls.Add($check)
        $checkPanels += $check
        $btnY += 30
    }
    foreach ($cp in $checkPanels) { $cp.Tag.All = $checkPanels }
    $dlg.ClientSize = New-Object System.Drawing.Size(540, ($btnY + 56))
    $dlg.Controls.AddRange(@($bar, $lblTitle, $lblMsg))

    if ($Buttons -eq 'YesNo') {
        $no = New-ThemedButton -Text $NoText -X 168 -Y $btnY -W 170 -H 34
        $no.DialogResult = 'No'
        $yes = New-ThemedButton -Text $YesText -X 348 -Y $btnY -W 170 -H 34 -Primary
        $yes.DialogResult = 'Yes'
        foreach ($cp in $checkPanels) { $cp.Tag.Yes = $yes }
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

function Stop-AppFetchR {
    param([string]$Message)
    [void](Show-AppFetchRDialog -Title 'Cannot continue' -Message $Message -Kind Error)
    exit 1
}

# ---------------------------------------------------------------------------
# Required modules: check, offer to install if missing, continue if present
# ---------------------------------------------------------------------------
$requiredModules = [ordered]@{
    'Microsoft.WinGet.Client' = 'searches the winget catalog'
    'powershell-yaml'         = 'reads the winget manifests'
}
foreach ($moduleName in $requiredModules.Keys) {
    if (Get-Module -ListAvailable -Name $moduleName) {
        Write-Host "Module $moduleName present." -ForegroundColor Green
    }
    else {
        Write-Host "Module $moduleName not found." -ForegroundColor Yellow
        $answer = Show-AppFetchRDialog -Title 'Module missing' -Kind Question -Buttons YesNo -YesText 'Install' -NoText 'Exit' -Message (
            "PowerShell module '$moduleName' is not installed. It $($requiredModules[$moduleName]).`r`n`r`n" +
            'Install it now from PSGallery for the current user?')
        if ($answer -ne 'Yes') { Stop-AppFetchR "'$moduleName' is required. Exiting without changes." }
        try {
            Write-Host "Installing $moduleName for current user..." -ForegroundColor Yellow
            Install-Module -Name $moduleName -Scope CurrentUser -Force -AllowClobber -Repository PSGallery
        }
        catch { Stop-AppFetchR "Installing '$moduleName' failed:`r`n`r`n$($_.Exception.Message)" }
    }
    Import-Module $moduleName
}

# DeployR.Utility is located and validated in the UI (field + auto-discovery), not here.

# ---------------------------------------------------------------------------
# winget itself: must exist and be 1.8+ (needed for "winget download")
# ---------------------------------------------------------------------------
function Get-WinGetState {
    <#
      Returns @{ State = 'OK' | 'Old' | 'Missing' | 'Broken'; Version; Error }
      'Broken' = the winget.exe alias exists but Windows cannot start it, e.g.
      "No applicable app licenses found" (App Installer not registered/licensed for this user -
      common on Windows Server and new user profiles). Never throws.
    #>
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        return @{ State = 'Missing'; Version = $null; Error = $null }
    }
    try {
        $raw = (& winget.exe --version 2>$null | Out-String).Trim()     # e.g. "v1.9.25200"
    }
    catch {
        # Drop PowerShell's "At line:..." position suffix - only the Windows reason is useful here
        $msg = ($_.Exception.Message -replace '(?s)\s*At (line:\d+|[A-Za-z]:\\|\\\\).*$', '').Trim()
        return @{ State = 'Broken'; Version = $null; Error = $msg }
    }
    if ($raw -match 'v?(\d+\.\d+(\.\d+)?)') {
        $ver = [version]$Matches[1]
        $state = if ($ver -ge [version]'1.8') { 'OK' } else { 'Old' }
        return @{ State = $state; Version = $ver; Error = $null }
    }
    return @{ State = 'Broken'; Version = $null; Error = "Unexpected output from 'winget --version': $raw" }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
# Windows Server needs a different fix than Windows 10/11 (no Microsoft Store to license App Installer)
$os = try { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } catch { $null }
$isServer = $os -and $os.ProductType -ne 1
$osName = if ($os) { "$($os.Caption) (build $($os.BuildNumber))" } else { 'Windows' }
$serverFix = (
    "Windows Server ($osName) has no Microsoft Store, so App Installer must be provisioned with its licence.`r`n" +
    "As administrator, download from github.com/microsoft/winget-cli/releases (latest):`r`n" +
    "  - Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle`r`n" +
    "  - <id>_License1.xml`r`n" +
    "  - DesktopAppInstaller_Dependencies.zip (extract; use the x64 .appx files)`r`n" +
    "then run:`r`n" +
    "  Add-AppxProvisionedPackage -Online -PackagePath <msixbundle> -LicensePath <License1.xml> -DependencyPackagePath <x64 .appx files>`r`n" +
    "Sign out and in again afterwards. Note: winget on Server 2022 is not officially supported by Microsoft; " +
    "Server Core is not supported at all. Running AppFetchR on a Windows 10/11 admin machine avoids this.")
$clientFix = (
    "Manual fix (Windows 10/11, as the affected user):`r`n" +
    "  Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe`r`n" +
    "or update 'App Installer' from the Microsoft Store.")
$manualWinGetFix = if ($isServer) { $serverFix } else { $clientFix }

function Install-WinGetOnServer {
    <#
      Automates the Windows Server procedure (Server 2022 etc., no Microsoft Store):
        1. reads the latest winget release from the GitHub API (microsoft/winget-cli)
        2. downloads the App Installer .msixbundle, its *_License1.xml and DesktopAppInstaller_Dependencies.zip
        3. verifies each download against the SHA256 digest GitHub publishes (when available)
        4. provisions App Installer machine-wide with its licence and the x64/arm64 dependencies
           (Add-AppxProvisionedPackage -Online ... -LicensePath ... -DependencyPackagePath ...)
        5. registers it for the current user so winget works without signing out
      Requires administrator. Throws with a readable message on failure.
    #>
    $headers = @{ 'User-Agent' = 'DeployR-AppFetchR'; 'Accept' = 'application/vnd.github+json' }
    Write-Host 'Reading the latest winget release from GitHub...' -ForegroundColor Yellow
    $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/microsoft/winget-cli/releases/latest' -Headers $headers -ErrorAction Stop

    $pick = {
        param([string]$Pattern, [string]$What)
        $asset = @($release.assets | Where-Object { $_.name -match $Pattern }) | Select-Object -First 1
        if (-not $asset) { throw "The latest winget release ($($release.tag_name)) has no $What file." }
        return $asset
    }
    $bundleAsset = & $pick '^Microsoft\.DesktopAppInstaller_8wekyb3d8bbwe\.msixbundle$' 'App Installer .msixbundle'
    $licenseAsset = & $pick '_License1\.xml$' 'licence (*_License1.xml)'
    $depsAsset = @($release.assets | Where-Object { $_.name -match '^DesktopAppInstaller_Dependencies\.zip$' }) | Select-Object -First 1

    $work = Join-Path $env:TEMP "AppFetchR-winget\$($release.tag_name)"
    New-Item -ItemType Directory -Path $work -Force | Out-Null

    $download = {
        param($Asset)
        $target = Join-Path $work $Asset.name
        Write-Host "  Downloading $($Asset.name)..." -ForegroundColor Gray
        Invoke-WebRequest -Uri $Asset.browser_download_url -OutFile $target -Headers @{ 'User-Agent' = 'DeployR-AppFetchR' } -ErrorAction Stop
        if ($Asset.digest -and $Asset.digest -match '^sha256:(?<h>[0-9a-fA-F]{64})$') {
            $actual = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
            if ($actual -ne $Matches.h) { throw "SHA256 mismatch for $($Asset.name) - download rejected." }
            Write-Host "    SHA256 verified" -ForegroundColor Gray
        }
        return $target
    }
    $bundlePath = & $download $bundleAsset
    $licensePath = & $download $licenseAsset

    $depPaths = @()
    if ($depsAsset) {
        $zip = & $download $depsAsset
        $depDir = Join-Path $work 'dependencies'
        Expand-Archive -LiteralPath $zip -DestinationPath $depDir -Force
        $cpu = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
        $depPaths = @(Get-ChildItem -LiteralPath $depDir -Recurse -File |
            Where-Object { $_.Extension -in '.appx', '.msix' -and $_.FullName -match "[\\/]$cpu[\\/]" } |
            Select-Object -ExpandProperty FullName)
        Write-Host "  $($depPaths.Count) dependency package(s) for $cpu" -ForegroundColor Gray
    }
    else {
        Write-Host '  Release has no dependencies zip - provisioning without explicit dependencies.' -ForegroundColor Yellow
    }

    Write-Host "Provisioning App Installer $($release.tag_name) for all users..." -ForegroundColor Yellow
    $provision = @{ Online = $true; PackagePath = $bundlePath; LicensePath = $licensePath; ErrorAction = 'Stop' }
    if ($depPaths.Count) { $provision.DependencyPackagePath = $depPaths }
    Add-AppxProvisionedPackage @provision | Out-Null

    # Make it usable in this session for the current user (otherwise only after the next sign-in)
    try { Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop }
    catch { Write-Host "  Registration for the current user deferred to next sign-in: $($_.Exception.Message)" -ForegroundColor Yellow }
}

function Restart-AppFetchRElevated {
    # Relaunch this script in an elevated PowerShell 7 window, then exit this instance
    $pwshPath = (Get-Process -Id $PID).Path
    Start-Process -FilePath $pwshPath -Verb RunAs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    exit 0
}

$winget = Get-WinGetState
if ($winget.State -eq 'OK') {
    Write-Host "winget $($winget.Version) present." -ForegroundColor Green
}
elseif ($isServer) {
    # --- Windows Server: automated licence provisioning (the manual procedure, scripted) ---
    $reason = switch ($winget.State) {
        'Missing' { 'winget is not installed.' }
        'Old' { "winget $($winget.Version) is installed, but 1.8 or newer is required." }
        default { "winget is installed, but Windows refuses to start it:`r`n$($winget.Error)" }
    }
    Write-Host $reason -ForegroundColor Yellow
    $intro = "$reason`r`n`r`n$osName has no Microsoft Store, so App Installer (winget) must be provisioned with its licence. " +
    "AppFetchR can do this automatically: it downloads the latest App Installer, its licence and dependencies from " +
    "github.com/microsoft/winget-cli/releases, verifies them and provisions them for all users on this server.`r`n`r`n" +
    'Note: Microsoft does not officially support winget on Windows Server 2022. Server Core is not supported.'
    if (-not $isAdmin) {
        $answer = Show-AppFetchRDialog -Title 'winget needs setting up' -Kind Warning -Buttons YesNo `
            -YesText 'Restart as admin' -NoText 'Exit' -Message ($intro + "`r`n`r`nThis needs administrator rights once. Restart AppFetchR as administrator?")
        if ($answer -eq 'Yes') {
            try { Restart-AppFetchRElevated } catch { Stop-AppFetchR "Could not restart as administrator:`r`n$($_.Exception.Message)`r`n`r`n$manualWinGetFix" }
        }
        Stop-AppFetchR "winget 1.8+ is required. Exiting without changes.`r`n`r`n$manualWinGetFix"
    }
    $answer = Show-AppFetchRDialog -Title 'winget needs setting up' -Kind Warning -Buttons YesNo `
        -YesText 'Install winget' -NoText 'Exit' -Message ($intro + "`r`n`r`nThis changes the server (machine-wide app provisioning). Continue?")
    if ($answer -ne 'Yes') { Stop-AppFetchR "winget 1.8+ is required. Exiting without changes.`r`n`r`n$manualWinGetFix" }
    try { Install-WinGetOnServer }
    catch { Stop-AppFetchR "Automatic winget setup failed:`r`n$($_.Exception.Message)`r`n`r`n$manualWinGetFix" }

    $winget = Get-WinGetState
    if ($winget.State -ne 'OK') {
        Stop-AppFetchR ("App Installer was provisioned, but winget does not start in this session yet:`r`n" +
            "$($winget.Error)`r`n`r`nSign out and back in (or restart the server), then start AppFetchR again.")
    }
    Write-Host "winget $($winget.Version) ready." -ForegroundColor Green
}
else {
    # --- Windows 10/11: Repair-WinGetPackageManager ---
    switch ($winget.State) {
        'Missing' { $title = 'winget missing'; $state = 'winget is not installed.' }
        'Old' { $title = 'winget outdated'; $state = "winget $($winget.Version) is installed, but 1.8 or newer is required." }
        'Broken' {
            $title = 'winget cannot start'
            $state = "winget is installed, but Windows refuses to start it:`r`n$($winget.Error)`r`n`r`n" +
            'This usually means App Installer is not registered for this user (common on new user profiles).'
        }
    }
    Write-Host $state -ForegroundColor Yellow
    $scopeNote = if ($isAdmin) { 'for all users (running as administrator).' } else { 'for the current user. Run PowerShell as administrator to repair it for all users.' }
    $answer = Show-AppFetchRDialog -Title $title -Kind Warning -Buttons YesNo -YesText 'Install / repair' -NoText 'Exit' -Message (
        "$state`r`n`r`nTry to install/repair it now with Repair-WinGetPackageManager -Latest?`r`n" +
        "This downloads the latest winget from Microsoft and installs it $scopeNote")
    if ($answer -ne 'Yes') { Stop-AppFetchR "winget 1.8+ is required. Exiting without changes.`r`n`r`n$manualWinGetFix" }
    try {
        Write-Host 'Installing/repairing winget...' -ForegroundColor Yellow
        if ($isAdmin) { Repair-WinGetPackageManager -Latest -Force -AllUsers }
        else { Repair-WinGetPackageManager -Latest -Force }
    }
    catch { Stop-AppFetchR "winget install/repair failed:`r`n$($_.Exception.Message)`r`n`r`n$manualWinGetFix" }

    $winget = Get-WinGetState
    if ($winget.State -ne 'OK') {
        $detail = if ($winget.Error) { $winget.Error } elseif ($winget.Version) { "Version $($winget.Version) is still older than 1.8." } else { 'winget.exe was not found.' }
        Stop-AppFetchR "winget is still not usable after the repair:`r`n$detail`r`n`r`nRestart PowerShell (or sign out and in) and try again.`r`n`r`n$manualWinGetFix"
    }
    Write-Host "winget $($winget.Version) ready." -ForegroundColor Green
}

# ---------------------------------------------------------------------------
# Clean up: helpers
# ---------------------------------------------------------------------------
function Get-ManifestValue {
    # Installer-level value wins over root-level value (winget manifest inheritance)
    param($Installer, $Manifest, [string]$Key)
    if ($Installer -and $Installer.ContainsKey($Key) -and $Installer[$Key]) { return $Installer[$Key] }
    if ($Manifest.ContainsKey($Key) -and $Manifest[$Key]) { return $Manifest[$Key] }
    return $null
}

function Get-SilentInstallCommand {
    <#
      Returns @{ Command = '...'; Reason = '...' }. Command is $null when the installer
      cannot be installed silently in a predictable way.
    #>
    param([string]$InstallerType, $Switches, [string]$FileName)

    $silent = $null
    $custom = $null
    if ($Switches) {
        if ($Switches.ContainsKey('Silent')) { $silent = $Switches['Silent'] }
        if ($Switches.ContainsKey('Custom')) { $custom = $Switches['Custom'] }
    }

    switch ($InstallerType.ToLowerInvariant()) {
        { $_ -in 'msi', 'wix' } {
            $sw = if ($silent) { $silent } else { '/qn' }
            # winget's Silent switch for msi/wix often already contains /norestart - don't add it twice
            $cmd = "msiexec.exe /i `"$FileName`" $sw"
            if ($sw -notmatch '(?i)(^|\s)/norestart(\s|$)') { $cmd += ' /norestart' }
        }
        'inno' {
            $sw = if ($silent) { $silent } else { '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-' }
            $cmd = "`"$FileName`" $sw"
        }
        'nullsoft' {
            $sw = if ($silent) { $silent } else { '/S' }
            $cmd = "`"$FileName`" $sw"
        }
        'burn' {
            $sw = if ($silent) { $silent } else { '/quiet /norestart' }
            $cmd = "`"$FileName`" $sw"
        }
        'exe' {
            if (-not $silent) {
                return @{ Command = $null; Reason = 'EXE without a Silent switch in the manifest' }
            }
            $cmd = "`"$FileName`" $silent"
        }
        default {
            return @{ Command = $null; Reason = "Installer type '$InstallerType' not supported automatically" }
        }
    }

    if ($custom) { $cmd = "$cmd $custom" }
    return @{ Command = $cmd.Trim(); Reason = $null }
}

function Get-DeployRAppInfo {
    <#
      Builds the DeployR display name and descriptions from the downloaded winget manifest
      (language-independent, always available after download).
        DisplayName        : "<Name> <arch> [<locale>] <version>"   e.g. "7-Zip x64 26.06", "Foo x64 de-DE 1.0"
                             (arch omitted when neutral; locale only when a language-specific installer was used)
        ItemDescription    : short description + publisher + licence + homepage + winget Id (max 500 chars)
        VersionDescription : "<DisplayName> - <installer type> installer, imported from winget"
    #>
    param([string]$Name, [string]$Version, [string]$Id, $Manifest, $Installer, [string]$InstallerType, [string]$Locale)
    $clean = { param($t) if ($t) { ([string]$t -replace '\s+', ' ').Trim() } else { '' } }

    $arch = & $clean (Get-ManifestValue -Installer $Installer -Manifest $Manifest -Key 'Architecture')
    $archLabel = if ($arch -and $arch -ne 'neutral') { $arch } else { '' }
    $displayName = (@($Name, $archLabel, $Locale, $Version) | Where-Object { $_ }) -join ' '

    $summary = & $clean (Get-ManifestValue -Installer $null -Manifest $Manifest -Key 'ShortDescription')
    if (-not $summary) { $summary = & $clean (Get-ManifestValue -Installer $null -Manifest $Manifest -Key 'Description') }
    $publisher = & $clean (Get-ManifestValue -Installer $null -Manifest $Manifest -Key 'Publisher')
    $license = & $clean (Get-ManifestValue -Installer $null -Manifest $Manifest -Key 'License')
    $homepage = & $clean (Get-ManifestValue -Installer $null -Manifest $Manifest -Key 'PackageUrl')
    if (-not $homepage) { $homepage = & $clean (Get-ManifestValue -Installer $null -Manifest $Manifest -Key 'PublisherUrl') }

    $parts = @()
    if ($summary) { $parts += $summary.TrimEnd('.') + '.' }
    if ($publisher) { $parts += "Publisher: $publisher." }
    if ($license) { $parts += "License: $license." }
    if ($homepage) { $parts += "Homepage: $homepage" }
    $parts += "Source: winget $Id"
    $itemDescription = $parts -join ' '
    if ($itemDescription.Length -gt 500) { $itemDescription = $itemDescription.Substring(0, 497) + '...' }

    $typeText = if ($InstallerType) { "$InstallerType installer" } else { 'installer' }
    return @{
        Arch               = $arch
        DisplayName        = $displayName
        ItemDescription    = $itemDescription
        VersionDescription = "$displayName - $typeText, imported from winget"
    }
}

function Get-SafeFolderName {
    # Strip characters Windows does not allow in folder names; no trailing dots/spaces
    param([string]$Name)
    $invalid = [System.IO.Path]::GetInvalidFileNameChars()
    $clean = -join ($Name.ToCharArray() | ForEach-Object { if ($invalid -contains $_) { '_' } else { $_ } })
    $clean = $clean.Trim().TrimEnd('.', ' ')
    if (-not $clean) { $clean = 'Unnamed' }
    return $clean
}

function Get-TargetFolder {
    # <root>\<App>\<Version>, or <root>\<App>\<Version>_<locale> when a language is selected
    param([string]$Root, [string]$AppName, [string]$Version, [string]$Locale)
    $leaf = if ($Locale) { "${Version}_$Locale" } else { $Version }
    return Join-Path (Join-Path $Root (Get-SafeFolderName $AppName)) (Get-SafeFolderName $leaf)
}


# ---------------------------------------------------------------------------
# Path validation - DeployR.Utility module and application source root
# ---------------------------------------------------------------------------
function Get-CleanPath {
    # Forgiving input: strips quotes/spaces, expands %VARS%, fixes slashes, drops trailing backslash
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $p = $Path.Trim().Trim('"', "'").Trim()
    $p = [Environment]::ExpandEnvironmentVariables($p)
    $p = $p -replace '/', '\'
    if ($p.Length -gt 3) { $p = $p.TrimEnd('\') }
    return $p
}

$RequiredDeployRCommands = @('Connect-DeployR', 'Get-DeployRContentItem', 'New-DeployRContentItem', 'New-DeployRContentItemVersion')

function Resolve-DeployRModule {
    <#
      Accepts the module folder, its parent (e.g. PSModules), or the .psd1/.psm1 file.
      Imports it and checks the cmdlets this tool needs exist.
      Returns @{ Ok; Path; Message }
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

    try {
        $module = Import-Module -Name $file.FullName -Force -PassThru -Global -DisableNameChecking -ErrorAction Stop |
            Select-Object -First 1
    }
    catch {
        return @{ Ok = $false; Message = "Module found but failed to load: $($_.Exception.Message)" }
    }
    $missing = @($RequiredDeployRCommands | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
    if ($missing.Count) {
        return @{ Ok = $false; Message = "Module loaded but is missing: $($missing -join ', '). Wrong or outdated DeployR version?" }
    }
    $ver = if ($module.Version) { [string]$module.Version } else { '' }
    return @{ Ok = $true; Path = $file.Directory.FullName; Version = $ver; Message = ("DeployR.Utility $ver".Trim() + ' - loaded') }
}

function Test-SourceRoot {
    <#
      Strict checks for the application source root.
      Returns @{ Ok; Path; Exists; Message }
    #>
    param([string]$InputPath)
    $p = Get-CleanPath $InputPath
    $fail = { param($m) return @{ Ok = $false; Message = $m } }

    if (-not $p) { return & $fail 'Enter the folder where application sources should be stored.' }
    $isDrive = $p -match '^[A-Za-z]:\\'
    $isUnc = $p -match '^\\\\[^\\]+\\[^\\]+'
    if (-not ($isDrive -or $isUnc)) {
        return & $fail 'Use a full path, e.g. D:\DeployR Source Files\Applications or \\server\share\Applications.'
    }
    if ($p.Substring(2) -match '[<>:"|?*]') {
        return & $fail 'Path contains a character Windows does not allow in folder names: < > : " | ? *'
    }
    try { $full = [System.IO.Path]::GetFullPath($p).TrimEnd('\') } catch { return & $fail "Not a valid path: $($_.Exception.Message)" }

    $root = [System.IO.Path]::GetPathRoot($full)
    if ($full -eq $root.TrimEnd('\')) {
        return & $fail "Don't use the root of a drive or share. Pick or create a subfolder, e.g. $($root.TrimEnd('\'))\DeployR Source Files\Applications"
    }
    foreach ($segment in $full.Substring($root.Length).Split('\', [System.StringSplitOptions]::RemoveEmptyEntries)) {
        if ($segment -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$') { return & $fail "'$segment' is a reserved Windows name and cannot be used as a folder." }
        if ($segment -match '[\. ]$') { return & $fail "Folder names cannot end with a dot or space: '$segment'" }
    }
    if (-not (Test-Path -LiteralPath $root)) {
        return & $fail "Drive or share '$root' is not available on this machine."
    }
    foreach ($protected in @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData)) {
        if (-not $protected) { continue }
        $prot = $protected.TrimEnd('\')
        if ($full -eq $prot -or $full.StartsWith("$prot\", [System.StringComparison]::OrdinalIgnoreCase)) {
            return & $fail "That is inside a system folder ($prot). Use a dedicated folder instead."
        }
    }
    if ($full.Length -gt 150) {
        return & $fail "Path is too long ($($full.Length) characters). Keep it under 150 so <app>\<version>\<installer> stays within Windows path limits."
    }
    if (Test-Path -LiteralPath $full -PathType Leaf) {
        return & $fail 'That is a file, not a folder.'
    }
    if (Test-Path -LiteralPath $full -PathType Container) {
        # Write test: create and remove our own temporary file
        $probe = Join-Path $full ('.appfetchr-write-test-' + [guid]::NewGuid().ToString('N'))
        try {
            [System.IO.File]::WriteAllText($probe, 'test')
            Remove-Item -LiteralPath $probe -Force
        }
        catch { return & $fail "No write permission in this folder: $($_.Exception.Message)" }
        return @{ Ok = $true; Path = $full; Exists = $true; Message = 'Writable' }
    }
    return @{ Ok = $true; Path = $full; Exists = $false; Message = 'Does not exist yet - will be created on first import' }
}

# ---------------------------------------------------------------------------
# winget details (publisher, description, ...) via `winget show`
# ---------------------------------------------------------------------------
function ConvertFrom-WinGetShow {
    param([string]$Text)
    $d = @{ Ok = $false; Publisher = ''; Version = ''; Description = ''; Homepage = ''; License = ''; InstallerType = '' }
    if (-not $Text) { return $d }
    $current = $null
    foreach ($line in ($Text -split "`r?`n")) {
        if ($line -match '^(?<k>[A-Za-z][A-Za-z ]*?):\s*(?<v>.*)$') {
            $current = $Matches.k.Trim()
            $value = $Matches.v.Trim()
            switch ($current) {
                'Publisher' { if (-not $d.Publisher) { $d.Publisher = $value } }
                'Version' { if (-not $d.Version) { $d.Version = $value } }
                'Description' { if (-not $d.Description) { $d.Description = $value } }
                'Homepage' { if (-not $d.Homepage) { $d.Homepage = $value } }
                'License' { if (-not $d.License) { $d.License = $value } }
            }
        }
        elseif ($line -match '^\s+Installer Type:\s*(?<v>.+)$') {
            if (-not $d.InstallerType) { $d.InstallerType = $Matches.v.Trim() }
        }
        elseif ($current -eq 'Description' -and $line -match '^\s+\S') {
            $d.Description = ($d.Description + ' ' + $line.Trim()).Trim()
        }
    }
    $d.Ok = [bool]($d.Publisher -or $d.Version)
    return $d
}

function Get-SilentPrediction {
    param([string]$InstallerType)
    switch ($InstallerType.ToLowerInvariant()) {
        { $_ -in 'msi', 'wix', 'inno', 'nullsoft', 'burn' } { return @('Yes - automatic', $Theme.Ok) }
        'exe' { return @('Only if manifest has a Silent switch', $Theme.Warn) }
        '' { return @('Unknown', $Theme.Muted) }
        default { return @("No - manual ($InstallerType)", $Theme.Err) }
    }
}

# ---------------------------------------------------------------------------
# Slim custom scrollbar for DataGridViews (native scrollbars hidden)
# ---------------------------------------------------------------------------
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

# ---------------------------------------------------------------------------
# Settings (only validated values are saved)
# ---------------------------------------------------------------------------
$settings = @{ SourceRoot = ''; DeployRModulePath = ''; Architecture = 'x64'; BackupFolder = ''; KeepVersions = '2' }
if (Test-Path -LiteralPath $SettingsPath) {
    try {
        $saved = Get-Content -LiteralPath $SettingsPath -Raw | ConvertFrom-Json -AsHashtable
        foreach ($k in @($saved.Keys)) { if ($saved[$k]) { $settings[$k] = [string]$saved[$k] } }
    }
    catch { Write-Host 'Settings file unreadable, using defaults.' -ForegroundColor Yellow }
}
$script:ValidModulePath = $null
$script:ValidRoot = $null

function Save-Settings {
    try {
        New-Item -ItemType Directory -Path (Split-Path $SettingsPath) -Force | Out-Null
        $data = @{
            SourceRoot        = if ($script:ValidRoot) { $script:ValidRoot } else { $settings.SourceRoot }
            DeployRModulePath = if ($script:ValidModulePath) { $script:ValidModulePath } else { $settings.DeployRModulePath }
            Architecture      = $script:Arch
            BackupFolder      = if ($script:ValidBackup) { $script:ValidBackup } else { $settings.BackupFolder }
            KeepVersions      = if ($script:KeepVersions) { [string]$script:KeepVersions } else { $settings.KeepVersions }
        }
        $data | ConvertTo-Json | Set-Content -LiteralPath $SettingsPath -Encoding UTF8
    }
    catch {}
}

# ---------------------------------------------------------------------------
# UI
# ---------------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.Text = $AppTitle
$form.ClientSize = New-Object System.Drawing.Size(1100, 850)
$form.MinimumSize = New-Object System.Drawing.Size(1020, 894)
$form.StartPosition = 'CenterScreen'
$form.BackColor = $Theme.Bg
$form.ForeColor = $Theme.Text
$form.Font = $FontNormal
$form.KeyPreview = $true
Set-DarkTitleBar $form

$anchorTLR = [System.Windows.Forms.AnchorStyles]'Top, Left, Right'
$anchorTR = [System.Windows.Forms.AnchorStyles]'Top, Right'
$anchorTL = [System.Windows.Forms.AnchorStyles]'Top, Left'
$anchorAll = [System.Windows.Forms.AnchorStyles]'Top, Bottom, Left, Right'
$anchorTRB = [System.Windows.Forms.AnchorStyles]'Top, Bottom, Right'
$anchorBLR = [System.Windows.Forms.AnchorStyles]'Bottom, Left, Right'
$anchorBR = [System.Windows.Forms.AnchorStyles]'Bottom, Right'
$Dot = [string][char]0x25CF     # status dot

function Set-FieldState {
    # Short status line under a field: coloured dot + message; red border on the field when invalid
    param([System.Windows.Forms.TextBox]$Box, [System.Windows.Forms.Label]$StatusLabel, [bool]$Ok, [string]$Message, [switch]$Info)
    $Box.Tag.Tag.Error = -not $Ok
    $Box.Tag.Invalidate()
    $StatusLabel.Text = "$Dot  $Message"
    $StatusLabel.ForeColor = if (-not $Ok) { $Theme.Err } elseif ($Info) { $Theme.Warn } else { $Theme.Ok }
}

function Set-GridHint {
    # Empty-state text drawn in the middle of an empty grid
    param([System.Windows.Forms.DataGridView]$Grid, [string]$Text)
    $Grid.Tag.Hint = $Text
    $Grid.Invalidate()
}

function Add-EmptyHint {
    param([System.Windows.Forms.DataGridView]$Grid, [string]$Text)
    $Grid.Tag.Hint = $Text
    $Grid.Add_Paint({
        param($s, $e)
        if ($s.RowCount -gt 0 -or -not $s.Tag.Hint) { return }
        $top = if ($s.ColumnHeadersVisible) { $s.ColumnHeadersHeight } else { 0 }
        $rect = New-Object System.Drawing.Rectangle(0, $top, $s.ClientSize.Width, ($s.ClientSize.Height - $top))
        if ($s.Tag.Loading) {
            # Spinner: grey ring + rotating accent arc, hint text underneath
            $g = $e.Graphics
            $g.SmoothingMode = 'AntiAlias'
            $r = 14
            $cx = $rect.X + $rect.Width / 2
            $cy = $rect.Y + $rect.Height / 2 - 14
            $ring = New-Object System.Drawing.RectangleF(($cx - $r), ($cy - $r), ($r * 2), ($r * 2))
            $pen = New-Object System.Drawing.Pen($Theme.Border, 3)
            $g.DrawEllipse($pen, $ring); $pen.Dispose()
            $pen = New-Object System.Drawing.Pen($Theme.Accent, 3)
            $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
            $g.DrawArc($pen, $ring, [float]$s.Tag.Angle, [float]100); $pen.Dispose()
            $textRect = New-Object System.Drawing.Rectangle(0, [int]($cy + $r + 10), $s.ClientSize.Width, 24)
            [System.Windows.Forms.TextRenderer]::DrawText($g, $s.Tag.Hint, $FontNormal, $textRect, $Theme.Muted,
                [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, Top, SingleLine, EndEllipsis')
            return
        }
        [System.Windows.Forms.TextRenderer]::DrawText($e.Graphics, $s.Tag.Hint, $FontNormal, $rect, $Theme.Muted,
            [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, WordBreak')
    })
    $Grid.Add_RowsAdded({ $this.Invalidate() })
    $Grid.Add_RowsRemoved({ $this.Invalidate() })
    $Grid.Add_Resize({ $this.Invalidate() })      # full repaint, otherwise the old hint stays visible
}

# --- Header ---
$accentBar = New-Object System.Windows.Forms.Panel
$accentBar.BackColor = $Theme.Accent
$accentBar.Location = New-Object System.Drawing.Point(28, 22)
$accentBar.Size = New-Object System.Drawing.Size(4, 52)
$form.Controls.Add($accentBar)
$form.Controls.Add((New-ThemedLabel -Text $AppTitle -X 42 -Y 16 -W 330 -H 36 -Font $FontTitle -Color $Theme.Text))
$form.Controls.Add((New-ThemedLabel -Text $AppSubtitle -X 44 -Y 52 -W 330 -H 22 -Font $FontNormal -Color $Theme.Muted))

# --- Header right: passcode (+ show/hide, Connect) ---
$labelPass = New-ThemedLabel -Text 'DEPLOYR PASSCODE' -X 702 -Y 14 -W 250
$labelPass.Anchor = $anchorTR
$form.Controls.Add($labelPass)
$textPass = New-ThemedTextBox -X 702 -Y 36 -W 250 -Anchor $anchorTR
$textPass.UseSystemPasswordChar = $true
$textPass.Width -= 30
$eye = New-Object System.Windows.Forms.Label
$eye.Text = [string][char]0xE890        # Segoe MDL2 Assets "View" (eye)
$eye.Font = New-Object System.Drawing.Font('Segoe MDL2 Assets', 11)
$eye.ForeColor = $Theme.Muted
$eye.BackColor = $Theme.Panel
$eye.TextAlign = 'MiddleCenter'
$eye.Size = New-Object System.Drawing.Size(26, 22)
$eye.Location = New-Object System.Drawing.Point(218, 6)
$eye.Cursor = [System.Windows.Forms.Cursors]::Hand
$textPass.Tag.Controls.Add($eye)
$eye.Add_Click({
    $textPass.UseSystemPasswordChar = -not $textPass.UseSystemPasswordChar
    $eye.ForeColor = if ($textPass.UseSystemPasswordChar) { $Theme.Muted } else { $Theme.Accent }
    $textPass.Focus()
})

$buttonConnect = New-ThemedButton -Text 'Connect' -X 962 -Y 36 -W 110
$buttonConnect.Anchor = $anchorTR
$form.Controls.Add($buttonConnect)
$labelConn = New-ThemedLabel -Text "$Dot  Not connected - enter the passcode and click Connect" -X 704 -Y 74 -W 368 -H 18 -Font $FontSmall -Color $Theme.Muted
$labelConn.Anchor = $anchorTR
$labelConn.AutoEllipsis = $true
$form.Controls.Add($labelConn)

# Architecture: one joined segmented control (custom-drawn)
$labelArch = New-ThemedLabel -Text 'ARCHITECTURE' -X 738 -Y 146 -W 334
$labelArch.Anchor = $anchorTR
$form.Controls.Add($labelArch)
$script:Arch = if ($settings.Architecture -in 'x64', 'x86', 'arm64') { $settings.Architecture } else { 'x64' }
# Three separate rounded buttons inside a transparent row container
# (the container moves with the search row and disables all three during an import)
$archControl = New-Object System.Windows.Forms.Panel
$archControl.Location = New-Object System.Drawing.Point(738, 168)
$archControl.Size = New-Object System.Drawing.Size(334, 34)
$archControl.Anchor = $anchorTR
$archControl.BackColor = $Theme.Bg
$archButtons = @()
$archW = [int]((334 - 16) / 3)      # 3 buttons, 8 px gaps
$archX = 0
foreach ($a in @('x64', 'x86', 'arm64')) {
    $btn = New-ThemedButton -Text $a -X $archX -Y 0 -W $archW
    $btn.Tag.Selected = ($a -eq $script:Arch)
    $btn.Add_Click({
        $script:Arch = $this.Text
        foreach ($ab in $archButtons) { $ab.Tag.Selected = ($ab.Text -eq $script:Arch); $ab.Invalidate() }
        Save-Settings
        Update-InDeployRColumn
        if ($script:HiddenCount -and $textSearch.Text.Trim() -and -not $script:SearchJob) {
            & $doSearch      # apps hidden for the old architecture may be installable on the new one
        }
        else {
            Update-InstallerMarks
            Restart-DetailsPrefetch
        }
    })
    $archControl.Controls.Add($btn)
    $archButtons += $btn
    $archX += $archW + 8
}
$form.Controls.Add($archControl)

# Language: dropdown-style button opening a searchable dark picker (BCP47 codes from Windows' culture list)
$script:Locale = ''      # always starts at Default; the language choice is per session, never saved
$labelLang = New-ThemedLabel -Text 'LANGUAGE' -X 618 -Y 146 -W 110
$labelLang.Anchor = $anchorTR
$form.Controls.Add($labelLang)
$buttonLang = New-ThemedButton -Text '' -X 618 -Y 168 -W 110
$buttonLang.Anchor = $anchorTR
$form.Controls.Add($buttonLang)
function Update-LanguageButton {
    $label = if ($script:Locale) { $script:Locale } else { 'Default' }
    $buttonLang.Text = "$label  $([char]0x25BE)"
    $buttonLang.Invalidate()
}
Update-LanguageButton

# --- Setup: collapsed summary strip  <->  expanded fields ---
# Collapsed summary: two separate bars (module | source root) inside a transparent row
$setupStrip = New-Object System.Windows.Forms.Panel
$setupStrip.Location = New-Object System.Drawing.Point(28, 100)
$setupStrip.Size = New-Object System.Drawing.Size(924, 34)
$setupStrip.Anchor = $anchorTLR
$setupStrip.BackColor = $Theme.Bg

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
        if ($s.Tag.Kind -eq 'Module') {
            $ok = [bool]$script:ValidModulePath
            $caption = 'DEPLOYR.UTILITY'
            $value = if ($ok) { "v$script:ModuleVersion" } else { 'Not set - click to fix' }
        }
        elseif ($s.Tag.Kind -eq 'Root') {
            $ok = [bool]$script:ValidRoot
            $caption = 'SOURCE ROOT'
            $value = if ($ok) { $script:ValidRoot } else { 'Not set - click to fix' }
        }
        else {
            # Backup folder for the Clean up tab (click = folder picker)
            $ok = [bool]$script:ValidBackup
            $caption = 'BACKUP FOLDER'
            $value = if ($ok) { $script:ValidBackup } else { 'Not set - click to choose' }
        }
        $border = if (-not $ok) { $Theme.Err } elseif ($s.Tag.Hover) { $Theme.Muted } else { $Theme.Border }
        Invoke-RoundedFill -G $g -Control $s -Fill $Theme.Panel -Border $border -Radius 8
        $dotColor = if ($ok) { $Theme.Ok } else { $Theme.Err }
        $b = New-Object System.Drawing.SolidBrush($dotColor)
        $g.FillEllipse($b, [float]14, [float](($s.Height - 8) / 2), [float]8, [float]8); $b.Dispose()
        $flags = [System.Windows.Forms.TextFormatFlags]'VerticalCenter, SingleLine, PathEllipsis'
        $capW = [System.Windows.Forms.TextRenderer]::MeasureText($caption, $FontLabel).Width
        [System.Windows.Forms.TextRenderer]::DrawText($g, $caption, $FontLabel,
            (New-Object System.Drawing.Rectangle(30, 0, $capW, $s.Height)), $Theme.Muted, $flags)
        $valX = 30 + $capW + 6
        [System.Windows.Forms.TextRenderer]::DrawText($g, $value, $FontNormal,
            (New-Object System.Drawing.Rectangle($valX, 0, [Math]::Max(0, $s.Width - $valX - 12), $s.Height)),
            $(if ($ok) { $Theme.Text } else { $Theme.Err }), $flags)
    })
    $bar.Add_MouseEnter({ $this.Tag.Hover = $true; $this.Invalidate() })
    $bar.Add_MouseLeave({ $this.Tag.Hover = $false; $this.Invalidate() })
    $bar.Add_Resize({ $this.Invalidate() })
    $bar.Add_Click({
        Set-SetupMode $true
        switch ($this.Tag.Kind) { 'Module' { $textModule.Focus() } 'Root' { $textRoot.Focus() } default { $textBackup.Focus() } }
    })
    $setupStrip.Controls.Add($bar)
    return $bar
}
$setupBarModule = New-SetupBar -Kind 'Module' -X 0 -W 210 -Anchor $anchorTL
$setupBarRoot = New-SetupBar -Kind 'Root' -X 218 -W 370 -Anchor $anchorTLR
$backupBar = New-SetupBar -Kind 'Backup' -X 596 -W 328 -Anchor $anchorTR
$form.Controls.Add($setupStrip)

$buttonSetup = New-ThemedButton -Text 'Edit setup' -X 962 -Y 100 -W 110
$buttonSetup.Anchor = $anchorTR
$form.Controls.Add($buttonSetup)

# Expanded setup fields: three compact rows (label + status on one line, field + Browse below)
function New-SetupRow {
    param([string]$Label, [int]$Y, [string]$Placeholder)
    $lbl = New-ThemedLabel -Text $Label -X 28 -Y $Y -W 220
    $form.Controls.Add($lbl)
    $status = New-ThemedLabel -Text '' -X 250 -Y ($Y + 2) -W 822 -H 18 -Font $FontSmall
    $status.Anchor = $anchorTLR
    $status.AutoEllipsis = $true
    $form.Controls.Add($status)
    $box = New-ThemedTextBox -X 28 -Y ($Y + 26) -W 924 -Anchor $anchorTLR      # 4 px gap below the 22 px label
    $box.PlaceholderText = $Placeholder
    $browse = New-ThemedButton -Text 'Browse' -X 962 -Y ($Y + 26) -W 110
    $browse.Anchor = $anchorTR
    $form.Controls.Add($browse)
    return @{ Label = $lbl; Status = $status; Box = $box; Browse = $browse }
}
$rowModule = New-SetupRow -Label 'DEPLOYR.UTILITY MODULE' -Y 100 -Placeholder 'Folder of DeployR.Utility (or its parent, or the .psd1 file)'
$rowRoot = New-SetupRow -Label 'APPLICATION SOURCE ROOT' -Y 170 -Placeholder 'e.g. D:\DeployR Source Files\Applications or \\server\share\Applications'
$rowBackup = New-SetupRow -Label 'BACKUP FOLDER (CLEAN UP)' -Y 240 -Placeholder 'e.g. D:\DeployR Backup\AppFetchR or \\server\share\DeployR Backup'
$labelModule = $rowModule.Label; $labelModuleStatus = $rowModule.Status; $textModule = $rowModule.Box; $buttonModuleBrowse = $rowModule.Browse
$labelRoot = $rowRoot.Label; $labelRootStatus = $rowRoot.Status; $textRoot = $rowRoot.Box; $buttonBrowse = $rowRoot.Browse
$labelBackup = $rowBackup.Label; $labelBackupStatus = $rowBackup.Status; $textBackup = $rowBackup.Box; $buttonBackupBrowse = $rowBackup.Browse

$setupExpandedControls = @($labelModule, $textModule.Tag, $buttonModuleBrowse, $labelModuleStatus,
    $labelRoot, $textRoot.Tag, $buttonBrowse, $labelRootStatus,
    $labelBackup, $textBackup.Tag, $buttonBackupBrowse, $labelBackupStatus)

# --- Search ---
$labelSearch = New-ThemedLabel -Text 'SEARCH WINGET' -X 28 -Y 146 -W 460
$labelSearch.AutoEllipsis = $true
$form.Controls.Add($labelSearch)
$textSearch = New-ThemedTextBox -X 28 -Y 168 -W 462 -Anchor $anchorTLR
$textSearch.PlaceholderText = 'e.g. 7zip, notepad++, Microsoft.PowerShell - press Enter'
$buttonSearch = New-ThemedButton -Text 'Search' -X 498 -Y 168 -W 110
$buttonSearch.Anchor = $anchorTR
$form.Controls.Add($buttonSearch)

# --- Results grid (left) ---
$gridResults = New-Object System.Windows.Forms.DataGridView
Set-GridTheme $gridResults
$gridResults.MultiSelect = $false
$colCheck = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colCheck.Name = 'Pick'; $colCheck.HeaderText = ''
$colCheck.AutoSizeMode = 'None'; $colCheck.Width = 46; $colCheck.Resizable = 'False'
$colCheck.ReadOnly = $true      # toggled by our own click handler (custom-drawn box)
[void]$gridResults.Columns.Add($colCheck)
foreach ($c in @(@('Name', 25), @('Vendor', 17), @('Id', 23), @('Version', 12), @('Type', 10), @('InDeployR', 16))) {
    $col = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $col.Name = $c[0]; $col.HeaderText = $c[0].ToUpper(); $col.FillWeight = $c[1]; $col.ReadOnly = $true
    [void]$gridResults.Columns.Add($col)
}
$gridResults.Columns['InDeployR'].HeaderText = 'IN DEPLOYR'
$resultsBox = New-RoundedContainer -Child $gridResults -X 28 -Y 212 -W 700 -H 260 -Anchor $anchorTLR
$form.Controls.Add($resultsBox)
Add-SlimScrollBar $gridResults
Add-EmptyHint $gridResults 'Search winget to find apps'

# --- Details panel (right) ---
$details = New-Object System.Windows.Forms.Panel
$details.BackColor = $Theme.Panel
$detailsBox = New-RoundedContainer -Child $details -X 738 -Y 212 -W 334 -H 260 -Anchor $anchorTR
$detailsBox.Padding = New-Object System.Windows.Forms.Padding(14, 10, 12, 10)
$form.Controls.Add($detailsBox)

$detTitle = New-ThemedLabel -Text 'App details' -X 0 -Y 0 -W 306 -H 24 -Font $FontSection -Color $Theme.Text
$detTitle.AutoEllipsis = $true
$detDesc = New-ThemedLabel -Text 'Select an app in the results to see its details.' -X 0 -Y 26 -W 306 -H 52 -Font $FontSmall -Color $Theme.Muted
$detDesc.AutoEllipsis = $true
$details.Controls.AddRange(@($detTitle, $detDesc))
$detValues = @{}
$detY = 84
foreach ($key in 'Publisher', 'Version', 'Installer', 'Silent install', 'License') {
    $details.Controls.Add((New-ThemedLabel -Text $key -X 0 -Y $detY -W 92 -H 20 -Font $FontSmall -Color $Theme.Muted))
    $v = New-ThemedLabel -Text '-' -X 94 -Y $detY -W 212 -H 20 -Font $FontSmall -Color $Theme.Text
    $v.AutoEllipsis = $true
    $details.Controls.Add($v)
    $detValues[$key] = $v
    $detY += 22
}
$details.Controls.Add((New-ThemedLabel -Text 'Homepage' -X 0 -Y $detY -W 92 -H 20 -Font $FontSmall -Color $Theme.Muted))
$detLink = New-Object System.Windows.Forms.LinkLabel
$detLink.Location = New-Object System.Drawing.Point(94, $detY)
$detLink.Size = New-Object System.Drawing.Size(212, 20)
$detLink.Font = $FontSmall
$detLink.AutoEllipsis = $true
$detLink.LinkColor = $Theme.Accent; $detLink.ActiveLinkColor = $Theme.AccentHov; $detLink.VisitedLinkColor = $Theme.Accent
$detLink.LinkBehavior = 'HoverUnderline'
$detLink.BackColor = [System.Drawing.Color]::Transparent
$detLink.Text = '-'
$detLink.Add_LinkClicked({
    $url = [string]$this.Tag
    if ($url -match '^https?://') { Start-Process $url }
})
$details.Controls.Add($detLink)

# --- Selected apps grid ---
$labelQueue = New-ThemedLabel -Text 'SELECTED APPS' -X 28 -Y 486 -W 400
$form.Controls.Add($labelQueue)

$gridQueue = New-Object System.Windows.Forms.DataGridView
$gridQueue.ReadOnly = $true
Set-GridTheme $gridQueue
foreach ($c in @(@('Name', 18), @('Id', 16), @('Version', 9), @('Target', 27), @('Status', 11), @('Command', 19))) {
    $col = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $col.Name = $c[0]; $col.HeaderText = $c[0].ToUpper(); $col.FillWeight = $c[1]
    [void]$gridQueue.Columns.Add($col)
}
$gridQueue.Columns['Target'].HeaderText = 'TARGET FOLDER'
$queueBox = New-RoundedContainer -Child $gridQueue -X 28 -Y 508 -W 1044 -H 160 -Anchor $anchorTLR
$form.Controls.Add($queueBox)
Add-SlimScrollBar $gridQueue
Add-EmptyHint $gridQueue 'Tick apps in the results above to add them here'

function Get-StatusColor {
    param([string]$Status)
    switch ($Status) {
        'Done' { $Theme.Ok }
        'Failed' { $Theme.Err }
        'Manual' { $Theme.Warn }
        'Skipped' { $Theme.Muted }
        'Pending' { $Theme.Muted }
        default { $Theme.Accent }    # Downloading / Uploading
    }
}

# Status as coloured pills
$gridQueue.Add_CellPainting({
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

# --- Action bar: status + progress left, buttons right (all buttons 34 px high) ---
# Status text, progress bar and buttons all share one centre line (the 34 px button row)
$labelStatus = New-ThemedLabel -Text 'Search, tick, add to DeployR.' -X 28 -Y 680 -W 700 -H 34 -Font $FontNormal -Color $Theme.Muted
$labelStatus.TextAlign = 'MiddleLeft'
$labelStatus.Anchor = $anchorTLR
$labelStatus.AutoEllipsis = $true
$buttonRemove = New-ThemedButton -Text 'Remove selected' -X 744 -Y 680 -W 150
$buttonRemove.Anchor = $anchorTR
$buttonRemove.Enabled = $false
$form.Controls.Add($buttonRemove)
$buttonRun = New-ThemedButton -Text 'Add to DeployR' -X 902 -Y 680 -W 170 -Primary
$buttonRun.Anchor = $anchorTR
$buttonRun.Enabled = $false
$form.Controls.Add($buttonRun)

# Slim rounded progress bar (custom-drawn; hidden until an import starts)
$progressBar = New-Object System.Windows.Forms.Panel
$progressBar.Location = New-Object System.Drawing.Point(388, 694)     # 694 + 6/2 = 697 = button centre
$progressBar.Size = New-Object System.Drawing.Size(340, 6)
$progressBar.Anchor = $anchorTLR
$progressBar.BackColor = $Theme.Bg
$progressBar.Visible = $false
$progressBar.Tag = @{ Value = 0.0; Color = $Theme.Accent }
$progressBar.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    $g.Clear($Theme.Bg)
    $g.SmoothingMode = 'AntiAlias'
    $track = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF(0, 0, ($s.Width - 1), ($s.Height - 1))) -Radius 3
    $b = New-Object System.Drawing.SolidBrush($Theme.Header); $g.FillPath($b, $track); $b.Dispose(); $track.Dispose()
    $w = [float](($s.Width - 1) * $s.Tag.Value)
    if ($w -ge 1) {
        $w = [Math]::Max($w, [float]($s.Height - 1))     # keep the rounded ends round at small values
        $fill = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF(0, 0, $w, ($s.Height - 1))) -Radius 3
        $b = New-Object System.Drawing.SolidBrush($s.Tag.Color); $g.FillPath($b, $fill); $b.Dispose(); $fill.Dispose()
    }
})
$progressBar.Add_Resize({ $this.Invalidate() })
$form.Controls.Add($progressBar)
$form.Controls.Add($labelStatus)

function Show-ProgressBar {
    <#
      Hidden: status text uses the whole space left of the buttons.
      Shown : status text (left) and a slim bar (right) sit side by side on the button centre line.
    #>
    param([bool]$Visible)
    $right = $buttonRemove.Left - 16          # keep a 16 px gap before "Remove selected"
    if ($Visible) {
        $labelStatus.Anchor = $anchorTL
        $labelStatus.Width = 344
        $progressBar.Left = 28 + 344 + 16
        $progressBar.Width = [Math]::Max(60, $right - $progressBar.Left)
    }
    else {
        $labelStatus.Anchor = $anchorTLR
        $labelStatus.Width = $right - 28
    }
    $progressBar.Visible = $Visible
}

function Set-Progress {
    param([double]$Value, $Color)
    $progressBar.Tag.Value = [Math]::Min(1.0, [Math]::Max(0.0, $Value))
    if ($Color) { $progressBar.Tag.Color = $Color }
    $progressBar.Invalidate()
    [System.Windows.Forms.Application]::DoEvents()
}

# --- Log (grid, so it gets the same slim scrollbar) ---
$gridLog = New-Object System.Windows.Forms.DataGridView
Set-GridTheme $gridLog
$gridLog.ColumnHeadersVisible = $false
$gridLog.ReadOnly = $true
$gridLog.CellBorderStyle = 'None'
$gridLog.RowTemplate.Height = 20
$gridLog.ClipboardCopyMode = 'EnableWithoutHeaderText'
$gridLog.DefaultCellStyle.Font = New-Object System.Drawing.Font('Consolas', 9)
$gridLog.DefaultCellStyle.ForeColor = $Theme.Muted
$gridLog.AlternatingRowsDefaultCellStyle.BackColor = $Theme.Panel
$logCol = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$logCol.Name = 'Line'
[void]$gridLog.Columns.Add($logCol)
$form.Controls.Add((New-ThemedLabel -Text 'ACTIVITY LOG' -X 28 -Y 728 -W 300))
$form.Controls.Add((New-RoundedContainer -Child $gridLog -X 28 -Y 750 -W 1044 -H 82 -Anchor $anchorAll))
Add-SlimScrollBar $gridLog
Add-EmptyHint $gridLog 'Activity appears here during search and import'

function Write-Log {
    <#
      Activity log line. Levels: Info (grey), Success (green), Warn (amber), Error (red).
      Keep messages to one line with the outcome; per-app details live in the Selected apps table.
    #>
    param([string]$Message, [switch]$IsError, [ValidateSet('Info', 'Success', 'Warn', 'Error')][string]$Level = 'Info')
    if ($IsError) { $Level = 'Error' }
    $i = $gridLog.Rows.Add("[$(Get-Date -Format 'HH:mm:ss')] $Message")
    $gridLog.Rows[$i].DefaultCellStyle.ForeColor = switch ($Level) {
        'Success' { $Theme.Ok } 'Warn' { $Theme.Warn } 'Error' { $Theme.Err } default { $Theme.Muted }
    }
    Set-GridFirstRow -Grid $gridLog -Index $gridLog.RowCount
    [System.Windows.Forms.Application]::DoEvents()
}

$statusTip = New-Object System.Windows.Forms.ToolTip
$statusTip.InitialDelay = 300
$statusTip.AutoPopDelay = 20000
function Set-Status {
    <#
      Status line next to the buttons. Long texts are cut with "..." - hovering shows the full text,
      and -Log also writes it to the activity log.
    #>
    param([string]$Text, $Color = $Theme.Muted, [switch]$Log)
    $labelStatus.Text = $Text
    $labelStatus.ForeColor = $Color
    $statusTip.SetToolTip($labelStatus, $Text)
    if ($Log) { Write-Log $Text }
    [System.Windows.Forms.Application]::DoEvents()
}

function Set-RowStatus {
    param($Row, [string]$Status)
    $Row.Cells['Status'].Value = $Status
    [System.Windows.Forms.Application]::DoEvents()
}

function Find-QueueRow {
    param([string]$Id)
    foreach ($row in $gridQueue.Rows) { if ($row.Cells['Id'].Value -eq $Id) { return $row } }
    return $null
}

function Get-PendingCount {
    $n = 0
    foreach ($row in $gridQueue.Rows) { if ($row.Cells['Status'].Value -notin 'Done', 'Skipped', 'Manual') { $n++ } }
    return $n
}

$script:Busy = $false
function Update-ActionButtons {
    # Run button shows how many apps will be processed; disabled when there is nothing to do
    if ($script:Busy) { $buttonRun.Enabled = $false; $buttonRemove.Enabled = $false; return }
    $n = Get-PendingCount
    $buttonRun.Text = if ($n -gt 0) { "Add $n to DeployR" } else { 'Add to DeployR' }
    $buttonRun.Enabled = ($n -gt 0)
    $buttonRun.Invalidate()
    $buttonRemove.Enabled = ($gridQueue.SelectedRows.Count -gt 0)
    $labelQueue.Text = if ($gridQueue.RowCount) { "SELECTED APPS  ($($gridQueue.RowCount))" } else { 'SELECTED APPS' }
}
$gridQueue.Add_RowsAdded({ Update-ActionButtons })
$gridQueue.Add_RowsRemoved({ Update-ActionButtons })
$gridQueue.Add_SelectionChanged({ Update-ActionButtons })

function Update-TargetColumn {
    $root = if ($script:ValidRoot) { $script:ValidRoot } else { Get-CleanPath $textRoot.Text }
    foreach ($row in $gridQueue.Rows) {
        if ($row.Cells['Status'].Value -in 'Pending', 'Failed') {
            $row.Cells['Target'].Value = if ($root) { Get-TargetFolder -Root $root -AppName $row.Cells['Name'].Value -Version $row.Cells['Version'].Value -Locale $script:Locale } else { '(set the source root)' }
        }
    }
}

function Update-ModuleField {
    param([string]$Path)
    $r = Resolve-DeployRModule $Path
    if ($r.Ok) {
        $textModule.Text = $r.Path
        $script:ValidModulePath = $r.Path
        $script:ModuleVersion = $r.Version
        Save-Settings
    }
    else {
        $script:ValidModulePath = $null
        Set-Disconnected
    }
    Set-FieldState -Box $textModule -StatusLabel $labelModuleStatus -Ok $r.Ok -Message $r.Message
    $setupStrip.Invalidate($true)
    return $r.Ok
}

function Update-RootField {
    param([string]$Path)
    $r = Test-SourceRoot $Path
    $layoutHint = 'apps are stored as <root>\<App name>\<Version>'
    if ($r.Ok) {
        $textRoot.Text = $r.Path
        $script:ValidRoot = $r.Path
        Save-Settings
        $msg = "$($r.Message)  -  $layoutHint"
    }
    else {
        $script:ValidRoot = $null
        $msg = $r.Message
    }
    Set-FieldState -Box $textRoot -StatusLabel $labelRootStatus -Ok $r.Ok -Message $msg -Info:($r.Ok -and -not $r.Exists)
    Update-TargetColumn
    # The backup folder must stay outside the source root: check it again when the root changes
    if ($textBackup.Text) { [void](Update-BackupField $textBackup.Text) }
    $setupStrip.Invalidate($true)
    return $r
}

function Update-BackupField {
    param([string]$Path)
    $r = Test-BackupFolder $Path
    if ($r.Ok) {
        $textBackup.Text = $r.Path
        $script:ValidBackup = $r.Path
        Save-Settings
    }
    else { $script:ValidBackup = $null }
    Set-FieldState -Box $textBackup -StatusLabel $labelBackupStatus -Ok $r.Ok -Message $r.Message -Info:($r.Ok -and -not $r.Exists)
    $setupStrip.Invalidate($true)
    return $r
}

# --- Setup expand / collapse ---
$script:SetupExpanded = $true
function Set-SetupMode {
    param([bool]$Expanded)
    $script:SetupExpanded = $Expanded
    # The backup folder (bar + setup row) belongs to the Clean up and Restore tabs only
    $withBackup = ($script:Tab -ne 'Import')
    $backupRow = @($labelBackup, $textBackup.Tag, $buttonBackupBrowse, $labelBackupStatus)
    foreach ($ctl in $setupExpandedControls) { $ctl.Visible = $Expanded -and ($withBackup -or $ctl -notin $backupRow) }
    $backupBar.Visible = $withBackup
    $setupBarRoot.Width = if ($withBackup) { $backupBar.Left - 8 - 218 } else { $setupStrip.Width - 218 }   # fills up to the backup bar, or the whole strip
    $setupStrip.Visible = -not $Expanded
    $buttonSetup.Text = if ($Expanded) { 'Done' } else { 'Edit setup' }
    # Expanded: Done sits below the source-root Browse button (10 px gap, no overlap);
    # collapsed: Edit setup sits next to the summary strip
    $buttonSetup.Top = if (-not $Expanded) { 100 } elseif ($withBackup) { 310 } else { 240 }
    # Search row (incl. architecture) and results move down when expanded; results bottom stays fixed
    $offset = if (-not $Expanded) { 0 } elseif ($withBackup) { 208 } else { 138 }
    $labelSearch.Top = 146 + $offset
    $labelArch.Top = 146 + $offset
    $textSearch.Tag.Top = 168 + $offset
    $buttonSearch.Top = 168 + $offset
    $archControl.Top = 168 + $offset
    $labelLang.Top = 146 + $offset
    $buttonLang.Top = 168 + $offset
    foreach ($box in @($resultsBox, $detailsBox)) {
        $box.Top = 212 + $offset
        $box.Height = 260 - $offset
    }
    # Clean up tab: same top as the search row; its bottom (action bar) stays where it is
    $cleanPanel.Top = 146 + $offset
    $cleanPanel.Height = 568 - $offset
    $buttonSetup.Invalidate()
}

# --- DeployR connection ("Connect" button, passcode check, In DeployR column) ---
$script:Connected = $false
$script:ConnectedPass = $null
$script:DeployRNames = @()

function Set-Disconnected {
    param([string]$Message = 'Not connected - enter the passcode and click Connect', $Color = $Theme.Muted)
    $script:Connected = $false
    $script:ConnectedPass = $null
    $script:DeployRNames = @()
    $labelConn.Text = "$Dot  $Message"
    $labelConn.ForeColor = $Color
    Update-InDeployRColumn
    Update-CleanButtons
}

function Connect-AppFetchR {
    <# Connects with the passcode and loads the content item names. Returns $true on success. #>
    if (-not $script:ValidModulePath) {
        Set-Disconnected 'Set up the DeployR.Utility module first (Edit setup)' $Theme.Err
        return $false
    }
    if ([string]::IsNullOrWhiteSpace($textPass.Text)) {
        Set-Disconnected 'Enter the DeployR passcode' $Theme.Err
        return $false
    }
    $labelConn.Text = "$Dot  Connecting..."
    $labelConn.ForeColor = $Theme.Accent
    [System.Windows.Forms.Application]::DoEvents()
    try {
        $null = Connect-DeployR -Passcode $textPass.Text
        $items = @(Get-DeployRContentItem)
        $script:DeployRItems = $items
        $script:DeployRNames = @($items | ForEach-Object { [string]$_.Name })
        $script:Connected = $true
        $script:ConnectedPass = $textPass.Text
        $labelConn.Text = "$Dot  Connected  -  $($items.Count) content item(s) in DeployR"
        $labelConn.ForeColor = $Theme.Ok
        if (-not $script:ConnectLogged) { Write-Log "Connected to DeployR ($($items.Count) content items)." -Level Success; $script:ConnectLogged = $true }
        Update-InDeployRColumn
        return $true
    }
    catch {
        Set-Disconnected "Connection failed: $($_.Exception.Message)" $Theme.Err
        Write-Log "Connect failed: $($_.Exception.Message)" -IsError
        return $false
    }
}

function Get-InDeployRState {
    <# Compares a winget result with DeployR item names "<Name> [arch] <version>". #>
    param([string]$Name, [string]$Version)
    if (-not $script:Connected) { return $null }
    $exact = @("$Name $($script:Arch) $Version", "$Name $Version")
    if ($script:Locale) { $exact += "$Name $($script:Arch) $($script:Locale) $Version"; $exact += "$Name $($script:Locale) $Version" }
    if ($script:DeployRNames | Where-Object { $_ -in $exact }) { return @{ Text = 'Yes'; Color = $Theme.Ok } }
    $pattern = '^' + [regex]::Escape($Name) + '( (x64|x86|arm64|arm))?( [a-z]{2,3}(-[A-Za-z0-9]+)*)? [^ ]+$'
    if ($script:DeployRNames | Where-Object { $_ -match $pattern -or $_ -eq $Name }) { return @{ Text = 'Older version'; Color = $Theme.Warn } }
    return @{ Text = '-'; Color = $Theme.Muted }
}

function Update-InDeployRColumn {
    foreach ($r in $gridResults.Rows) {
        $state = Get-InDeployRState -Name ([string]$r.Cells['Name'].Value) -Version ([string]$r.Cells['Version'].Value)
        $cell = $r.Cells['InDeployR']
        if ($state) { $cell.Value = $state.Text; $cell.Style.ForeColor = $state.Color }
        else { $cell.Value = ''; $cell.Style.ForeColor = $Theme.Muted }
    }
}

# --- Details loading (background thread jobs, so the UI never freezes) ---
# Details are fetched per result in the background (selected row first) with the same architecture and
# scope AppFetchR downloads with, so the TYPE column shows what would actually be imported.
$script:DetailsCache = @{}                                         # key: "<Id>|<arch>"
$script:DetailsQueue = New-Object System.Collections.Generic.List[string]
$script:DetailsFor = $null
$script:DetailsJob = $null
$script:DetailsJobId = $null
$script:DetailsJobKey = $null
$script:CanThread = [bool](Get-Command Start-ThreadJob -ErrorAction SilentlyContinue)
$detailsTimer = New-Object System.Windows.Forms.Timer
$detailsTimer.Interval = 200

function Get-DetailsKey { param([string]$Id) return "$Id|$($script:Arch)|$($script:Locale)" }
function Get-CachedDetails { param([string]$Id) return $script:DetailsCache[(Get-DetailsKey $Id)] }

function Test-ManualOnly {
    # Installer types AppFetchR cannot turn into a silent DeployR install (msix, appx, zip, portable, msstore, ...)
    param([string]$Type)
    return [bool]($Type -and $Type.ToLowerInvariant() -notin 'msi', 'wix', 'inno', 'nullsoft', 'burn', 'exe')
}

function Show-Details {
    param([string]$Name, [string]$Id, $D)
    $detTitle.Text = $Name
    if (-not $D) {
        $detDesc.Text = 'Loading details from winget...'
        foreach ($v in $detValues.Values) { $v.Text = '...'; $v.ForeColor = $Theme.Muted }
        $detLink.Text = '...'; $detLink.Tag = $null
        return
    }
    if (-not $D.Ok) {
        $detDesc.Text = "Details unavailable - no $($script:Arch) installer found, or winget output not readable (non-English Windows display language?)."
        foreach ($v in $detValues.Values) { $v.Text = '-'; $v.ForeColor = $Theme.Muted }
        $detLink.Text = '-'; $detLink.Tag = $null
        return
    }
    $detDesc.Text = if ($D.Description) { $D.Description } else { $Id }
    $detValues['Publisher'].Text = if ($D.Publisher) { $D.Publisher } else { '-' }
    $detValues['Version'].Text = if ($D.Version) { $D.Version } else { '-' }
    $detValues['Installer'].Text = if ($D.InstallerType) { $D.InstallerType } else { '-' }
    $detValues['License'].Text = if ($D.License) { $D.License } else { '-' }
    $pred = Get-SilentPrediction $D.InstallerType
    $detValues['Silent install'].Text = $pred[0]
    $detValues['Silent install'].ForeColor = $pred[1]
    foreach ($k in 'Publisher', 'Version', 'Installer', 'License') { $detValues[$k].ForeColor = $Theme.Text }
    $detLink.Text = if ($D.Homepage) { $D.Homepage } else { '-' }
    $detLink.Tag = $D.Homepage
}

function Update-VendorCell {
    param([string]$Id, $D)
    if (-not ($D -and $D.Publisher)) { return }
    foreach ($r in $gridResults.Rows) { if ($r.Cells['Id'].Value -eq $Id) { $r.Cells['Vendor'].Value = $D.Publisher } }
}

$script:HiddenCount = 0
$script:LangHiddenCount = 0
function Update-HiddenLabel {
    $parts = @(); $tips = @()
    if ($script:HiddenCount) {
        $parts += "$($script:HiddenCount) unsupported"
        $tips += "$($script:HiddenCount) app(s) hidden because their installer type (msix, appx, zip, portable, Store) can't be installed silently."
    }
    if ($script:LangHiddenCount) {
        $parts += "$($script:LangHiddenCount) other language"
        $tips += "$($script:LangHiddenCount) per-language package(s) hidden because they don't match the selected language ($($script:Locale)). Set Language to Default to see them."
    }
    $labelSearch.Text = if ($parts.Count) { "SEARCH WINGET   -   hidden: " + ($parts -join ', ') } else { 'SEARCH WINGET' }
    $statusTip.SetToolTip($labelSearch, ($tips -join "`r`n"))
}

function Update-InstallerMarks {
    <#
      Fills the TYPE column. Apps whose installer AppFetchR cannot install silently (msix, appx, zip,
      portable, Microsoft Store) are removed from the results - and from Selected apps if they were
      ticked before their type was known. They are counted next to the SEARCH WINGET label.
      -Id limits the update to one package; without it, all rows are refreshed.
    #>
    param([string]$Id)
    $remove = @()
    foreach ($r in $gridResults.Rows) {
        $rid = [string]$r.Cells['Id'].Value
        if ($Id -and $rid -ne $Id) { continue }
        $d = Get-CachedDetails $rid
        $type = if ($d -and $d.Ok) { [string]$d.InstallerType } else { '' }
        $cell = $r.Cells['Type']
        if (-not $d) { $cell.Value = '...'; $cell.Style.ForeColor = $Theme.Muted }
        elseif (-not $type) { $cell.Value = '?'; $cell.Style.ForeColor = $Theme.Muted }
        else {
            $cell.Value = $type
            $cell.Style.ForeColor = if ($type -eq 'exe') { $Theme.Warn } else { $Theme.Ok }
        }
        if (Test-ManualOnly $type) { $remove += , @($r, $type) }
    }
    foreach ($item in $remove) {
        $r = $item[0]; $type = $item[1]
        $rid = [string]$r.Cells['Id'].Value
        $name = [string]$r.Cells['Name'].Value
        $q = Find-QueueRow -Id $rid
        if ($q -and $q.Cells['Status'].Value -in 'Pending', 'Failed') {
            $gridQueue.Rows.Remove($q)
            Write-Log "Removed $name from Selected apps: '$type' installers can't be installed silently." -Level Warn
        }
        $gridResults.Rows.Remove($r)
        $script:HiddenCount++
    }
    if ($remove.Count) { Update-HiddenLabel }
    Update-ActionButtons
}

function Start-DetailsJob {
    param([string]$Id)
    $script:DetailsJobId = $Id
    $script:DetailsJobKey = Get-DetailsKey $Id
    $block = {
        param($PackageId, $Arch, $Locale)
        $common = @('show', '--id', $PackageId, '--exact', '--source', 'winget', '--architecture', $Arch,
            '--disable-interactivity', '--accept-source-agreements')
        # Same order as the download: [locale +] machine scope, [locale], machine scope, any
        $attempts = @()
        if ($Locale) { $attempts += , @('--scope', 'machine', '--locale', $Locale); $attempts += , @('--locale', $Locale) }
        $attempts += , @('--scope', 'machine'); $attempts += , @()
        $usedLocale = $false
        foreach ($extra in $attempts) {
            $out = & winget.exe @common @extra 2>&1 | Out-String
            # winget can exit 0 and still show no installer (e.g. none for that language) - then try the next option
            if ($LASTEXITCODE -eq 0 -and $out -match '(?m)^\s+Installer Type:') { $usedLocale = ($extra -contains '--locale'); break }
        }
        [pscustomobject]@{ Text = $out; UsedLocale = $usedLocale; Locale = $Locale }
    }
    if ($script:CanThread) {
        $script:DetailsJob = Start-ThreadJob -ScriptBlock $block -ArgumentList $Id, $script:Arch, $script:Locale
        $detailsTimer.Start()
    }
    else {
        # Fallback without ThreadJob: synchronous, selected row only (UI pauses 1-3 s)
        $res = & $block $Id $script:Arch $script:Locale
        $d = ConvertFrom-WinGetShow $res.Text
        $d.UsedLocale = [bool]$res.UsedLocale
        $script:DetailsCache[$script:DetailsJobKey] = $d
        Update-VendorCell $Id $d
        Update-InstallerMarks -Id $Id
        if ($script:DetailsFor -eq $Id) { Show-Details $detTitle.Text $Id $d }
    }
}

function Start-NextDetailsJob {
    # One job at a time: the selected row first, then the remaining search results in order
    if ($script:DetailsJob -or -not $script:CanThread) { return }
    $next = $null
    if ($script:DetailsFor -and -not (Get-CachedDetails $script:DetailsFor)) { $next = $script:DetailsFor }
    while (-not $next -and $script:DetailsQueue.Count -gt 0) {
        $candidate = $script:DetailsQueue[0]
        $script:DetailsQueue.RemoveAt(0)
        if (-not (Get-CachedDetails $candidate)) { $next = $candidate }
    }
    if ($next) { Start-DetailsJob $next }
    else {
        $detailsTimer.Stop()
        if ($script:CheckPending) { $script:CheckPending = $false; Write-CheckSummary }
    }
}

$script:CheckPending = $false
function Write-CheckSummary {
    <# One line after all results were checked: what is ready, what is hidden, and the language outcome. #>
    $auto = 0; $exe = 0; $unknown = 0; $inLang = 0; $fallback = @()
    foreach ($r in $gridResults.Rows) {
        $d = Get-CachedDetails ([string]$r.Cells['Id'].Value)
        $type = if ($d -and $d.Ok) { [string]$d.InstallerType } else { '' }
        if (-not $type) { $unknown++; continue }
        if ($type -eq 'exe') { $exe++ } else { $auto++ }
        if ($script:Locale) { if ($d.UsedLocale) { $inLang++ } else { $fallback += [string]$r.Cells['Name'].Value } }
    }
    $parts = @("$($auto + $exe) installable ($auto automatic, $exe exe)")
    if ($script:HiddenCount) { $parts += "$($script:HiddenCount) unsupported hidden" }
    if ($script:LangHiddenCount) { $parts += "$($script:LangHiddenCount) other-language packages hidden" }
    if ($unknown) { $parts += "$unknown unknown" }
    Write-Log ("Check finished: " + ($parts -join ', '))
    if ($script:Locale -and ($inLang + $fallback.Count)) {
        $msg = "Language $($script:Locale): $inLang app(s) have an installer in this language, $($fallback.Count) use their default installer"
        if ($fallback.Count) {
            $names = ($fallback | Select-Object -First 4) -join ', '
            if ($fallback.Count -gt 4) { $names += ", +$($fallback.Count - 4) more" }
            $msg += " ($names)"
        }
        Write-Log $msg -Level $(if ($fallback.Count) { 'Warn' } else { 'Success' })
    }
}

function Restart-DetailsPrefetch {
    $script:CheckPending = $gridResults.RowCount -gt 0
    $script:DetailsQueue.Clear()
    foreach ($r in $gridResults.Rows) { $script:DetailsQueue.Add([string]$r.Cells['Id'].Value) }
    Start-NextDetailsJob
}

$detailsTimer.Add_Tick({
    $job = $script:DetailsJob
    if (-not $job) { Start-NextDetailsJob; return }
    if ($job.State -notin 'Completed', 'Failed', 'Stopped') { return }
    $res = try { Receive-Job $job -ErrorAction SilentlyContinue | Select-Object -Last 1 } catch { $null }
    Remove-Job $job -Force -ErrorAction SilentlyContinue
    $id = $script:DetailsJobId
    $key = $script:DetailsJobKey
    $script:DetailsJob = $null
    $text = if ($res -and $res.PSObject.Properties['Text']) { [string]$res.Text } else { [string]$res }
    $d = ConvertFrom-WinGetShow $text
    $d.UsedLocale = [bool]($res -and $res.PSObject.Properties['UsedLocale'] -and $res.UsedLocale)
    $script:DetailsCache[$key] = $d
    if ($key -eq (Get-DetailsKey $id)) {
        # Result still matches the selected architecture
        Update-VendorCell $id $d
        Update-InstallerMarks -Id $id
        if ($script:DetailsFor -eq $id) { Show-Details $detTitle.Text $id $d }
    }
    Start-NextDetailsJob
})

$gridResults.Add_SelectionChanged({
    $row = $gridResults.CurrentRow
    if (-not $row) { return }
    $id = [string]$row.Cells['Id'].Value
    $name = [string]$row.Cells['Name'].Value
    $script:DetailsFor = $id
    $cached = Get-CachedDetails $id
    if ($cached) { Show-Details $name $id $cached; return }
    Show-Details $name $id $null
    if ($script:CanThread) { Start-NextDetailsJob } elseif (-not $script:DetailsJob) { Start-DetailsJob $id }
})

# ---------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------
$buttonModuleBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Select the DeployR.Utility module folder (or the PSModules folder that contains it)'
    $dlg.UseDescriptionForTitle = $true
    $start = Get-CleanPath $textModule.Text
    if ($start -and (Test-Path -LiteralPath $start -PathType Container)) { $dlg.SelectedPath = $start }
    if ($dlg.ShowDialog() -eq 'OK') { [void](Update-ModuleField $dlg.SelectedPath) }
})
$textModule.Add_Leave({ if ((Get-CleanPath $textModule.Text) -ne $script:ValidModulePath) { [void](Update-ModuleField $textModule.Text) } })
$textModule.Add_KeyDown({ if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; [void](Update-ModuleField $textModule.Text) } })

$buttonBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Select the application source root (app and version subfolders are created inside it)'
    $dlg.UseDescriptionForTitle = $true
    $start = Get-CleanPath $textRoot.Text
    if ($start -and (Test-Path -LiteralPath $start -PathType Container)) { $dlg.SelectedPath = $start }
    if ($dlg.ShowDialog() -eq 'OK') { [void](Update-RootField $dlg.SelectedPath) }
})
$textRoot.Add_Leave({ if ((Get-CleanPath $textRoot.Text) -ne $script:ValidRoot) { [void](Update-RootField $textRoot.Text) } })
$textRoot.Add_KeyDown({ if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; [void](Update-RootField $textRoot.Text) } })

$buttonBackupBrowse.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Backup folder: every content item is exported here before Clean up deletes it'
    $dlg.UseDescriptionForTitle = $true
    $start = Get-CleanPath $textBackup.Text
    if ($start -and (Test-Path -LiteralPath $start -PathType Container)) { $dlg.SelectedPath = $start }
    if ($dlg.ShowDialog() -eq 'OK') { [void](Update-BackupField $dlg.SelectedPath) }
})
$textBackup.Add_Leave({ if ((Get-CleanPath $textBackup.Text) -ne $script:ValidBackup) { [void](Update-BackupField $textBackup.Text) } })
$textBackup.Add_KeyDown({ if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; [void](Update-BackupField $textBackup.Text) } })

# --- Search runs in a background thread so the window stays responsive (spinner in the results) ---
$script:SearchJob = $null
$script:SearchQuery = $null
$searchTimer = New-Object System.Windows.Forms.Timer
$searchTimer.Interval = 40

function Set-SearchBusy {
    param([bool]$Busy)
    $gridResults.Tag.Loading = $Busy
    $gridResults.Tag.Angle = 0
    $buttonSearch.Enabled = -not $Busy
    if ($Busy) { $searchTimer.Start() } else { $searchTimer.Stop() }
    $gridResults.Invalidate()
}

$script:CultureCodes = $null
function Test-OtherLanguagePackage {
    <#
      True when a winget Id ends in a language code (e.g. Mozilla.Firefox.de, Mozilla.Firefox.en-GB)
      that does not match the selected language. Only applied when a language is selected.
    #>
    param([string]$Id, $AllIds)
    if (-not $script:Locale -or $Id -notmatch '\.') { return $false }
    if (-not $script:CultureCodes) {
        $script:CultureCodes = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($c in [System.Globalization.CultureInfo]::GetCultures([System.Globalization.CultureTypes]::AllCultures)) {
            if ($c.Name) { [void]$script:CultureCodes.Add($c.Name) }
        }
    }
    $last = ($Id -split '\.')[-1]
    $base = $Id.Substring(0, $Id.Length - $last.Length - 1)
    # A language suffix: a known culture code, or a lowercase code like "ach" / "ca-valencia" next to its base package
    $isLang = $script:CultureCodes.Contains($last) -or
        ($last -cmatch '^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$' -and $AllIds -and $AllIds.Contains($base))
    if (-not $isLang) { return $false }
    $sel = $script:Locale
    return -not ($last -ieq $sel -or $last -ieq $sel.Split('-')[0])
}

function Show-SearchResults {
    param([string]$Query, $Found)
    $Found = @($Found)
    $script:LangHiddenCount = 0
    $kept = @()
    $allIds = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($pkg in $Found) { [void]$allIds.Add([string]$pkg.Id) }
    foreach ($pkg in $Found) {
        if (Test-OtherLanguagePackage $pkg.Id $allIds) { $script:LangHiddenCount++ } else { $kept += $pkg }
    }
    $Found = $kept
    Update-HiddenLabel
    foreach ($pkg in $Found) {
        $isQueued = [bool](Find-QueueRow -Id $pkg.Id)
        # Vendor: real publisher if already loaded, otherwise the publisher part of the winget Id
        $cached = Get-CachedDetails $pkg.Id
        $vendor = if ($cached -and $cached.Publisher) { $cached.Publisher } else { ($pkg.Id -split '\.')[0] }
        [void]$gridResults.Rows.Add($isQueued, $pkg.Name, $vendor, $pkg.Id, $pkg.Version, '...', '')
    }
    Update-InDeployRColumn
    Update-InstallerMarks
    Restart-DetailsPrefetch
    Set-GridHint $gridResults "No apps found for '$Query'"
    $langNote = if ($script:Locale) { ", language $($script:Locale)" } else { '' }
    Write-Log "Search '$Query': $($Found.Count) result(s) ($($script:Arch)$langNote) - checking installer types..."
    # Short on purpose (fits the status line); "not connected" is already shown under the passcode field
    Set-Status "$($Found.Count) result(s) - unsupported types are hidden as they're checked."
}

function Show-SearchError {
    param([string]$Message)
    Set-GridHint $gridResults 'Search failed - see the activity log'
    Set-Status 'Search failed. See log.' $Theme.Err
    Write-Log "Search error: $Message" -IsError
}

$searchTimer.Add_Tick({
    $gridResults.Tag.Angle = ($gridResults.Tag.Angle + 24) % 360
    $gridResults.Invalidate()
    $job = $script:SearchJob
    if (-not $job -or $job.State -notin 'Completed', 'Failed', 'Stopped') { return }
    $query = $script:SearchQuery
    $script:SearchJob = $null
    try {
        $found = Receive-Job $job -ErrorAction Stop
        Set-SearchBusy $false
        Show-SearchResults $query $found
    }
    catch {
        Set-SearchBusy $false
        Show-SearchError $_.Exception.Message
    }
    finally { Remove-Job $job -Force -ErrorAction SilentlyContinue }
})

$doSearch = {
    $query = $textSearch.Text.Trim()
    if (-not $query -or $script:SearchJob) { return }
    Set-Status "Searching winget for '$query'..." $Theme.Accent
    $gridResults.Rows.Clear()
    $script:HiddenCount = 0
    $script:LangHiddenCount = 0
    Update-HiddenLabel
    Set-GridHint $gridResults "Searching winget for '$query'..."
    if ($script:CanThread) {
        $script:SearchQuery = $query
        $script:SearchJob = Start-ThreadJob -ArgumentList $query -ScriptBlock {
            param($Query)
            Import-Module Microsoft.WinGet.Client -ErrorAction Stop
            Find-WinGetPackage -Query $Query -Source winget -Count 100 -ErrorAction Stop |
                ForEach-Object { [pscustomobject]@{ Name = $_.Name; Id = $_.Id; Version = [string]$_.Version } }
        }
        Set-SearchBusy $true
    }
    else {
        # Fallback without ThreadJob: synchronous search (window pauses until done)
        try { Show-SearchResults $query (Find-WinGetPackage -Query $query -Source winget -Count 100) }
        catch { Show-SearchError $_.Exception.Message }
    }
}
$buttonSearch.Add_Click($doSearch)
$textSearch.Add_KeyDown({
    if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; & $doSearch }
})

# --- Custom checkboxes: large rounded box, accent fill + white tick when checked ---
$script:HoverPickRow = -1
$gridResults.Add_CellPainting({
    param($s, $e)
    if ($e.ColumnIndex -ne 0 -or $e.RowIndex -lt 0) { return }
    $e.PaintBackground($e.CellBounds, $true)
    $g = $e.Graphics
    $g.SmoothingMode = 'AntiAlias'
    $size = 18
    $x = $e.CellBounds.X + [int](($e.CellBounds.Width - $size) / 2)
    $y = $e.CellBounds.Y + [int](($e.CellBounds.Height - $size) / 2)
    $rect = New-Object System.Drawing.RectangleF($x, $y, $size, $size)
    $path = New-RoundedPath -Rect $rect -Radius 5
    $checked = ($e.Value -eq $true)
    $hover = ($script:HoverPickRow -eq $e.RowIndex)
    $blocked = ($s.Rows[$e.RowIndex].Tag -eq 'blocked')
    if ($blocked -and -not $checked) {
        # Not selectable: dim box with a dash
        $brush = New-Object System.Drawing.SolidBrush($Theme.Panel)
        $g.FillPath($brush, $path); $brush.Dispose()
        $pen = New-Object System.Drawing.Pen($Theme.Header, 1.5)
        $g.DrawPath($pen, $path); $pen.Dispose()
        $pen = New-Object System.Drawing.Pen($Theme.Border, 2)
        $g.DrawLine($pen, [float]($x + 5), [float]($y + 9), [float]($x + 13), [float]($y + 9)); $pen.Dispose()
    }
    elseif ($checked) {
        $brush = New-Object System.Drawing.SolidBrush($(if ($hover) { $Theme.AccentHov } else { $Theme.Accent }))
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
        $brush = New-Object System.Drawing.SolidBrush($Theme.Bg)
        $g.FillPath($brush, $path); $brush.Dispose()
        $pen = New-Object System.Drawing.Pen($(if ($hover) { $Theme.Muted } else { $Theme.Border }), 1.5)
        $g.DrawPath($pen, $path); $pen.Dispose()
    }
    $path.Dispose()
    $e.Handled = $true
})
$gridResults.Add_CellMouseEnter({
    param($s, $e)
    if ($e.ColumnIndex -eq 0 -and $e.RowIndex -ge 0) {
        $script:HoverPickRow = $e.RowIndex
        $s.InvalidateCell(0, $e.RowIndex)
        $s.Cursor = [System.Windows.Forms.Cursors]::Hand
    }
})
$gridResults.Add_CellMouseLeave({
    param($s, $e)
    if ($e.ColumnIndex -eq 0 -and $e.RowIndex -ge 0) {
        $script:HoverPickRow = -1
        if ($e.RowIndex -lt $s.RowCount) { $s.InvalidateCell(0, $e.RowIndex) }
        $s.Cursor = [System.Windows.Forms.Cursors]::Default
    }
})

function Switch-Pick {
    param([int]$RowIndex)
    if ($RowIndex -lt 0 -or $RowIndex -ge $gridResults.RowCount) { return }
    $row = $gridResults.Rows[$RowIndex]
    $cell = $row.Cells['Pick']
    if ($row.Tag -eq 'blocked' -and -not ($cell.Value -eq $true)) {
        Set-Status "Not selectable: $($row.Cells['Name'].Value) ($($row.Cells['Type'].Value) - no silent install)" $Theme.Warn
        $msg = "$($row.Cells['Name'].Value) uses a '$($row.Cells['Type'].Value)' installer, which AppFetchR cannot install silently, " +
        'so it cannot be selected. Add it to DeployR manually if you need it.'
        if ($msg -ne $script:LastBlockedMessage) { Write-Log $msg; $script:LastBlockedMessage = $msg }   # no repeats on repeated clicks
        return
    }
    $cell.Value = -not ($cell.Value -eq $true)     # fires CellValueChanged -> queue update
}
# Click the box (anywhere in the cell) to toggle; double-click a row or press Space too
$gridResults.Add_CellMouseClick({
    param($s, $e)
    if ($e.Button -eq 'Left' -and $e.ColumnIndex -eq 0 -and $e.RowIndex -ge 0) { Switch-Pick $e.RowIndex }
})
$gridResults.Add_CellDoubleClick({
    param($s, $e)
    if ($e.ColumnIndex -gt 0 -and $e.RowIndex -ge 0) { Switch-Pick $e.RowIndex }
})
$gridResults.Add_KeyDown({
    param($s, $e)
    if ($e.KeyCode -eq 'Space' -and $s.CurrentRow) { $e.SuppressKeyPress = $true; $e.Handled = $true; Switch-Pick $s.CurrentRow.Index }
})
$gridResults.Add_CellValueChanged({
    param($s, $e)
    if ($e.RowIndex -lt 0 -or $e.ColumnIndex -ne 0) { return }
    $row = $gridResults.Rows[$e.RowIndex]
    $id = $row.Cells['Id'].Value
    $existing = Find-QueueRow -Id $id
    if ($row.Cells['Pick'].Value -and -not $existing) {
        $i = $gridQueue.Rows.Add($row.Cells['Name'].Value, $id, $row.Cells['Version'].Value, '', '', '')
        Set-RowStatus $gridQueue.Rows[$i] 'Pending'
        Update-TargetColumn
        Update-InstallerMarks -Id $id
        $gridQueue.ClearSelection()
        Update-ActionButtons
    }
    elseif (-not $row.Cells['Pick'].Value -and $existing) {
        $gridQueue.Rows.Remove($existing)
    }
})

$buttonRemove.Add_Click({
    foreach ($row in @($gridQueue.SelectedRows)) {
        $id = $row.Cells['Id'].Value
        $gridQueue.Rows.Remove($row)
        foreach ($r in $gridResults.Rows) { if ($r.Cells['Id'].Value -eq $id) { $r.Cells['Pick'].Value = $false } }
    }
})

# --- Language picker: dark popup with search box + slim-scrolling list ---
$script:LanguageList = $null
function Get-LanguageList {
    if (-not $script:LanguageList) {
        $list = New-Object System.Collections.Generic.List[object]
        $list.Add([pscustomobject]@{ Code = ''; Name = "Default - the installer's own language (usually multilingual)" })
        [System.Globalization.CultureInfo]::GetCultures([System.Globalization.CultureTypes]::SpecificCultures) |
            Where-Object { $_.Name } | Sort-Object Name |
            ForEach-Object { $list.Add([pscustomobject]@{ Code = $_.Name; Name = $_.EnglishName }) }
        $script:LanguageList = $list
    }
    return $script:LanguageList
}

function Set-AppLanguage {
    param([string]$Code)
    if ($Code -eq $script:Locale) { return }
    $script:Locale = $Code
    Update-LanguageButton
    Save-Settings
    Update-TargetColumn
    Update-InDeployRColumn
    $shown = if ($Code) { $Code } else { 'Default' }
    Write-Log "Language set to $shown."
    # Re-run the current search: the language filter and the installer types depend on the language
    if ($textSearch.Text.Trim() -and -not $script:SearchJob -and ($gridResults.RowCount -or $script:HiddenCount -or $script:LangHiddenCount)) { & $doSearch }
    else { Update-InstallerMarks; Restart-DetailsPrefetch }
}

# The list is drawn entirely by the script on a double-buffered PictureBox (no grid control):
# rounded highlights, no separator lines, own slim scrollbar, mouse wheel and keyboard support.
function Get-LangMetrics {
    $lp = $script:LP
    $visible = [Math]::Max(1, [int][Math]::Floor($lp.Canvas.Height / $lp.RowH))
    $max = [Math]::Max(0, $lp.Items.Count - $visible)
    return @{ Visible = $visible; Max = $max }
}

function Set-LangTop {
    param([int]$Top)
    $m = Get-LangMetrics
    $script:LP.Top = [Math]::Min([Math]::Max(0, $Top), $m.Max)
    $script:LP.Canvas.Invalidate()
}

function Set-LangSelection {
    # Select an item and scroll it into view
    param([int]$Index)
    $lp = $script:LP
    if ($lp.Items.Count -eq 0) { $lp.Sel = -1; $lp.Canvas.Invalidate(); return }
    $lp.Sel = [Math]::Min([Math]::Max(0, $Index), $lp.Items.Count - 1)
    $m = Get-LangMetrics
    if ($lp.Sel -lt $lp.Top) { Set-LangTop $lp.Sel }
    elseif ($lp.Sel -ge $lp.Top + $m.Visible) { Set-LangTop ($lp.Sel - $m.Visible + 1) }
    else { $lp.Canvas.Invalidate() }
}

function Update-LanguageRows {
    # Filters by code or English name; pre-selects the current language (or the first match)
    param([string]$Filter)
    $lp = $script:LP
    $f = $Filter.Trim()
    $lp.Items = @(Get-LanguageList | Where-Object {
            -not $f -or $_.Code -like "*$f*" -or $_.Name -like "*$f*" -or (-not $_.Code -and 'default' -like "*$f*")
        })
    $sel = 0
    for ($i = 0; $i -lt $lp.Items.Count; $i++) { if ($lp.Items[$i].Code -eq $script:Locale) { $sel = $i; break } }
    $lp.Hover = -1
    $lp.Top = 0
    Set-LangSelection $sel
    Set-LangTop ($lp.Sel - 3)
}

function Select-LanguageRow {
    $lp = $script:LP
    if (-not $lp -or $lp.Sel -lt 0 -or $lp.Sel -ge $lp.Items.Count) { return }
    $code = [string]$lp.Items[$lp.Sel].Code
    $lp.Pop.Close()
    Set-AppLanguage $code
}

$script:LangClosedAt = [datetime]::MinValue

function Set-RoundedPopup {
    <#
      Rounded popup that does not depend on Windows' own rounding (which is off in VMs / RDP without a GPU):
      the window is clipped to a rounded shape, and the surface panel paints a smooth 1 px border along it.
    #>
    param([System.Windows.Forms.Form]$Popup, [System.Windows.Forms.Panel]$Surface, [float]$Radius = 10)
    $Popup.BackColor = $Theme.Panel
    $path = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF(0, 0, $Popup.Width, $Popup.Height)) -Radius $Radius
    $Popup.Region = New-Object System.Drawing.Region($path)
    $Surface.Tag = @{ Radius = $Radius }
    $Surface.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $g.SmoothingMode = 'AntiAlias'
        $rect = New-Object System.Drawing.RectangleF(0.5, 0.5, ($s.Width - 1.5), ($s.Height - 1.5))
        $border = New-RoundedPath -Rect $rect -Radius $s.Tag.Radius
        $pen = New-Object System.Drawing.Pen($Theme.Muted, 1)
        $g.DrawPath($pen, $border); $pen.Dispose(); $border.Dispose()
    })
}

function Show-LanguagePicker {
    # Toggle: a click on the button while the picker is open closes it. (That click first deactivates the
    # picker, which closes it - so don't reopen it if it was closed a moment ago.)
    if ($script:LP -and $script:LP.Pop -and -not $script:LP.Pop.IsDisposed) { $script:LP.Pop.Close(); return }
    if (((Get-Date) - $script:LangClosedAt).TotalMilliseconds -lt 300) { return }

    $pop = New-Object System.Windows.Forms.Form
    $pop.FormBorderStyle = 'None'
    $pop.ShowInTaskbar = $false
    $pop.StartPosition = 'Manual'
    $pop.Size = New-Object System.Drawing.Size(320, 360)
    $pop.KeyPreview = $true
    $pop.Font = $FontNormal
    $pop.Location = $buttonLang.PointToScreen((New-Object System.Drawing.Point(($buttonLang.Width - 320), ($buttonLang.Height + 4))))

    $inner = New-Object System.Windows.Forms.Panel
    $inner.Dock = 'Fill'
    $inner.BackColor = $Theme.Panel
    $pop.Controls.Add($inner)
    Set-RoundedPopup -Popup $pop -Surface $inner

    $search = New-ThemedTextBox -X 10 -Y 10 -W 298 -Parent $inner
    $search.PlaceholderText = 'Search language or code, e.g. latv, de-DE'

    $canvas = New-Object System.Windows.Forms.PictureBox      # double-buffered by default - no flicker
    $canvas.Location = New-Object System.Drawing.Point(6, 52)
    $canvas.Size = New-Object System.Drawing.Size(306, 298)
    $canvas.BackColor = $Theme.Panel
    $canvas.Cursor = [System.Windows.Forms.Cursors]::Hand
    $inner.Controls.Add($canvas)

    $script:LP = @{ Pop = $pop; Search = $search; Canvas = $canvas; Items = @(); Sel = -1; Hover = -1; Top = 0;
        RowH = 28; BarW = 12; Drag = $false; DragOffset = 0; ThumbY = 0; ThumbH = 0 }

    $canvas.Add_Paint({
        param($s, $e)
        if (-not $script:LP) { return }   # picker already closed (Windows still sends events while destroying it)
        $lp = $script:LP
        $g = $e.Graphics
        $g.Clear($Theme.Panel)
        $m = Get-LangMetrics
        $listW = $s.Width - $lp.BarW
        $flags = [System.Windows.Forms.TextFormatFlags]'VerticalCenter, SingleLine, EndEllipsis, NoPrefix'
        for ($row = 0; $row -le $m.Visible; $row++) {
            $i = $lp.Top + $row
            if ($i -ge $lp.Items.Count) { break }
            $item = $lp.Items[$i]
            $y = $row * $lp.RowH
            if ($i -eq $lp.Sel -or $i -eq $lp.Hover) {
                $g.SmoothingMode = 'AntiAlias'
                $r = New-Object System.Drawing.RectangleF(2, ($y + 2), ($listW - 4), ($lp.RowH - 4))
                $path = New-RoundedPath -Rect $r -Radius 6
                $fill = if ($i -eq $lp.Sel) { $Theme.Selection } else { $Theme.Header }
                $b = New-Object System.Drawing.SolidBrush($fill); $g.FillPath($b, $path); $b.Dispose(); $path.Dispose()
            }
            $code = if ($item.Code) { $item.Code } else { 'Default' }
            $codeColor = if ($item.Code -eq $script:Locale -and $i -ne $lp.Sel) { $Theme.Accent } else { $Theme.Text }
            [System.Windows.Forms.TextRenderer]::DrawText($g, $code, $FontSmall,
                (New-Object System.Drawing.Rectangle(10, $y, 82, $lp.RowH)), $codeColor, $flags)
            [System.Windows.Forms.TextRenderer]::DrawText($g, $item.Name, $FontSmall,
                (New-Object System.Drawing.Rectangle(96, $y, ($listW - 102), $lp.RowH)), $Theme.Muted, $flags)
        }
        if ($lp.Items.Count -eq 0) {
            [System.Windows.Forms.TextRenderer]::DrawText($g, 'No matching language', $FontNormal,
                (New-Object System.Drawing.Rectangle(0, 0, $listW, 60)), $Theme.Muted, [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter')
        }
        if ($m.Max -gt 0) {
            # Slim scrollbar thumb
            $g.SmoothingMode = 'AntiAlias'
            $thumbH = [Math]::Max(28, [int]($s.Height * $m.Visible / $lp.Items.Count))
            $thumbY = [int](($s.Height - $thumbH) * $lp.Top / $m.Max)
            $color = if ($lp.Drag) { $Theme.Muted } else { $Theme.Border }
            $path = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF(($s.Width - 9), ($thumbY + 1), 6, ($thumbH - 2))) -Radius 3
            $b = New-Object System.Drawing.SolidBrush($color); $g.FillPath($b, $path); $b.Dispose(); $path.Dispose()
            $lp.ThumbY = $thumbY; $lp.ThumbH = $thumbH
        }
    })
    $canvas.Add_MouseMove({
        param($s, $e)
        if (-not $script:LP) { return }   # picker already closed (Windows still sends events while destroying it)
        $lp = $script:LP
        if ($lp.Drag) {
            $m = Get-LangMetrics
            $ratio = ($e.Y - $lp.DragOffset) / [Math]::Max(1, ($s.Height - $lp.ThumbH))
            Set-LangTop ([int][Math]::Round($ratio * $m.Max))
            return
        }
        $hover = if ($e.X -lt $s.Width - $lp.BarW) { $lp.Top + [int][Math]::Floor($e.Y / $lp.RowH) } else { -1 }
        if ($hover -ge $lp.Items.Count) { $hover = -1 }
        if ($hover -ne $lp.Hover) { $lp.Hover = $hover; $s.Invalidate() }
    })
    $canvas.Add_MouseLeave({
        if (-not $script:LP) { return }   # picker already closed (Windows still sends events while destroying it)
        $script:LP.Hover = -1
        $script:LP.Canvas.Invalidate()
    })
    $canvas.Add_MouseDown({
        param($s, $e)
        if (-not $script:LP) { return }   # picker already closed (Windows still sends events while destroying it)
        $lp = $script:LP
        if ($e.X -ge $s.Width - $lp.BarW -and (Get-LangMetrics).Max -gt 0) {
            # Scrollbar: drag the thumb, or jump when clicking the track
            if ($e.Y -lt $lp.ThumbY -or $e.Y -gt $lp.ThumbY + $lp.ThumbH) {
                $m = Get-LangMetrics
                $ratio = ($e.Y - $lp.ThumbH / 2) / [Math]::Max(1, ($s.Height - $lp.ThumbH))
                Set-LangTop ([int][Math]::Round($ratio * $m.Max))
                $lp.DragOffset = [int]($lp.ThumbH / 2)
            }
            else { $lp.DragOffset = $e.Y - $lp.ThumbY }
            $lp.Drag = $true
            $s.Invalidate()
        }
    })
    $canvas.Add_MouseUp({
        param($s, $e)
        if (-not $script:LP) { return }   # picker already closed (Windows still sends events while destroying it)
        $lp = $script:LP
        if ($lp.Drag) { $lp.Drag = $false; $s.Invalidate(); return }
        if ($e.Button -eq 'Left' -and $lp.Hover -ge 0) { $lp.Sel = $lp.Hover; Select-LanguageRow }
    })
    $wheel = {
        param($s, $e)
        if (-not $script:LP) { return }   # picker already closed (Windows still sends events while destroying it)
        if ($e -is [System.Windows.Forms.HandledMouseEventArgs]) { $e.Handled = $true }
        $step = if ($e.Delta -gt 0) { -3 } else { 3 }
        Set-LangTop ($script:LP.Top + $step)
    }
    $canvas.Add_MouseWheel($wheel)
    $search.Add_MouseWheel($wheel)

    $search.Add_TextChanged({
        if (-not $script:LP) { return }   # picker already closed (Windows still sends events while destroying it)
        Update-LanguageRows $script:LP.Search.Text
    })
    $pop.Add_KeyDown({
        param($s, $e)
        if (-not $script:LP) { return }   # picker already closed (Windows still sends events while destroying it)
        $lp = $script:LP
        $m = Get-LangMetrics
        switch ($e.KeyCode) {
            'Escape' { $e.Handled = $true; $lp.Pop.Close() }
            'Enter' { $e.Handled = $true; $e.SuppressKeyPress = $true; Select-LanguageRow }
            'Down' { $e.Handled = $true; Set-LangSelection ($lp.Sel + 1) }
            'Up' { $e.Handled = $true; Set-LangSelection ($lp.Sel - 1) }
            'PageDown' { $e.Handled = $true; Set-LangSelection ($lp.Sel + $m.Visible) }
            'PageUp' { $e.Handled = $true; Set-LangSelection ($lp.Sel - $m.Visible) }
        }
    })
    # Non-modal: clicking anywhere else (main window included) deactivates the picker and closes it
    $pop.Add_Deactivate({ if ($script:LP -and $script:LP.Pop -and -not $script:LP.Pop.IsDisposed) { $script:LP.Pop.Close() } })
    $pop.Add_FormClosed({
        param($s, $e)
        $script:LangClosedAt = Get-Date
        $script:LP = $null          # clear state first; handlers check it and stop
        $s.Dispose()
    })
    $pop.Add_Shown({
        if (-not $script:LP) { return }   # picker already closed (Windows still sends events while destroying it)
        Update-LanguageRows ''
        $script:LP.Search.Focus()
    })
    $pop.Show($form)
}
$buttonLang.Add_Click({ Show-LanguagePicker })

# Connect / passcode
$buttonConnect.Add_Click({ if (-not $script:Busy -and (Connect-AppFetchR) -and $script:Tab -ne 'Import') { Invoke-CleanRefresh } })
$textPass.Add_KeyDown({
    if ($_.KeyCode -eq 'Enter') {
        $_.SuppressKeyPress = $true
        if (-not $script:Busy -and (Connect-AppFetchR) -and $script:Tab -ne 'Import') { Invoke-CleanRefresh }
    }
})
$textPass.Add_TextChanged({
    if ($script:Connected -and $textPass.Text -ne $script:ConnectedPass) { Set-Disconnected 'Passcode changed - click Connect' $Theme.Warn }
})

# Setup: Edit expands; Done validates both fields and collapses only when both are valid
$buttonSetup.Add_Click({
    if (-not $script:SetupExpanded) { Set-SetupMode $true; $textModule.Focus(); return }
    $okModule = Update-ModuleField $textModule.Text
    $okRoot = (Update-RootField $textRoot.Text).Ok
    [void](Update-BackupField $textBackup.Text)      # only needed for Clean up, so it doesn't block "Done"
    if ($okModule -and $okRoot) { Set-SetupMode $false }
})

# Ctrl+F jumps to the search box
$form.Add_KeyDown({
    if ($_.Control -and $_.KeyCode -eq 'F' -and $script:Tab -eq 'Import') { $_.SuppressKeyPress = $true; $textSearch.Focus(); $textSearch.SelectAll() }
})

$form.Add_FormClosing({
    Save-Settings
    if ($script:DetailsJob) { Remove-Job $script:DetailsJob -Force -ErrorAction SilentlyContinue }
    if ($script:SearchJob) { Remove-Job $script:SearchJob -Force -ErrorAction SilentlyContinue }
})

$buttonRun.Add_Click({
    if ($gridQueue.Rows.Count -eq 0) {
        [void](Show-AppFetchRDialog -Title 'Nothing selected' -Message 'Tick at least one app first.' -Kind Warning)
        return
    }
    if ([string]::IsNullOrWhiteSpace($textPass.Text)) {
        [void](Show-AppFetchRDialog -Title 'Passcode required' -Message 'Enter the DeployR passcode.' -Kind Warning)
        $textPass.Focus(); return
    }
    if (-not (Update-ModuleField $textModule.Text)) {
        Set-SetupMode $true
        [void](Show-AppFetchRDialog -Title 'DeployR.Utility module' -Kind Warning -Message ("The DeployR.Utility module is not usable:`r`n`r`n" + $labelModuleStatus.Text))
        $textModule.Focus(); return
    }
    $rootCheck = Update-RootField $textRoot.Text
    if (-not $rootCheck.Ok) {
        Set-SetupMode $true
        [void](Show-AppFetchRDialog -Title 'Application source root' -Kind Warning -Message $rootCheck.Message)
        $textRoot.Focus(); return
    }
    if (-not $rootCheck.Exists) {
        $answer = Show-AppFetchRDialog -Title 'Create source root?' -Kind Question -Buttons YesNo -YesText 'Create folder' -NoText 'Cancel' `
            -Message "This folder does not exist yet:`r`n`r`n$($rootCheck.Path)`r`n`r`nCreate it now?"
        if ($answer -ne 'Yes') { return }
        try { New-Item -ItemType Directory -Path $rootCheck.Path -Force | Out-Null }
        catch {
            [void](Show-AppFetchRDialog -Title 'Could not create folder' -Kind Error -Message $_.Exception.Message)
            return
        }
        $rootCheck = Update-RootField $rootCheck.Path
        if (-not $rootCheck.Ok) {
            [void](Show-AppFetchRDialog -Title 'Application source root' -Kind Warning -Message $rootCheck.Message)
            return
        }
    }
    $arch = $script:Arch
    $locale = $script:Locale

    $controls = @($buttonRun, $buttonSearch, $buttonRemove, $buttonBrowse, $buttonModuleBrowse, $buttonSetup, $buttonConnect, $archControl, $buttonLang)
    foreach ($ctl in $controls) { $ctl.Enabled = $false }
    $script:Busy = $true
    try {
        Set-Status 'Connecting to DeployR...' $Theme.Accent
        Write-Log "Import started: $(Get-PendingCount) app(s), $arch$(if ($locale) { ", language $locale" })"
        if (-not (Connect-AppFetchR)) { throw "Could not connect to DeployR. $($labelConn.Text.TrimStart($Dot).Trim())" }
        $allItems = @($script:DeployRItems)

        $work = @($gridQueue.Rows | Where-Object { $_.Cells['Status'].Value -notin 'Done', 'Skipped', 'Manual' })
        $total = [Math]::Max(1, $work.Count)
        $index = 0
        $failed = 0
        $added = 0
        Show-ProgressBar $true
        Set-Progress 0 $Theme.Accent
        if ($work.Count -eq 0) { Write-Log 'Nothing left to do - all selected apps are already Done, Skipped or Manual.' }

        foreach ($row in $work) {
            $name = [string]$row.Cells['Name'].Value
            $id = [string]$row.Cells['Id'].Value
            $version = [string]$row.Cells['Version'].Value
            $pkgDir = [string]$row.Cells['Target'].Value
            $counter = "[$($index + 1)/$($work.Count)]"

            try {
                # 1. Download installer + manifest into <root>\<App>\<Version>
                Set-RowStatus $row 'Downloading'
                Set-Status "$counter Downloading $name $version..." $Theme.Accent
                Set-Progress (($index + 0.05) / $total)
                $haveFiles = (Test-Path -LiteralPath $pkgDir) -and (Get-ChildItem -LiteralPath $pkgDir -File | Where-Object Extension -ne '.yaml')
                $notes = @()
                if ($haveFiles) { $notes += 'reused earlier download' }
                else {
                    New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null
                    $dlBase = @('download', '--id', $id, '--exact', '--version', $version, '--source', 'winget',
                        '--architecture', $arch, '--download-directory', $pkgDir,
                        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
                    # Order: [language +] machine scope, [language], machine scope, any scope
                    $attempts = @()
                    if ($locale) {
                        $attempts += , @{ Args = @('--scope', 'machine', '--locale', $locale); Text = "$locale, machine scope" }
                        $attempts += , @{ Args = @('--locale', $locale); Text = "$locale, any scope" }
                    }
                    $attempts += , @{ Args = @('--scope', 'machine'); Text = 'default language, machine scope' }
                    $attempts += , @{ Args = @(); Text = 'default language, any scope' }
                    $ok = $false
                    foreach ($attempt in $attempts) {
                        $extra = $attempt.Args
                        $out = & winget.exe @dlBase @extra 2>&1 | Out-String
                        if ($LASTEXITCODE -eq 0) { $ok = $true; break }
                    }
                    if (-not $ok) { throw "winget download failed (exit $LASTEXITCODE): $out" }
                }

                $manifestFile = Get-ChildItem -LiteralPath $pkgDir -File -Filter '*.yaml' | Select-Object -First 1
                $installerFile = Get-ChildItem -LiteralPath $pkgDir -File | Where-Object Extension -ne '.yaml' | Select-Object -First 1
                if (-not $manifestFile -or -not $installerFile) { throw "Installer or manifest missing in $pkgDir" }

                # 2. Parse manifest and verify hash
                $manifest = Get-Content -LiteralPath $manifestFile.FullName -Raw | ConvertFrom-Yaml
                $hash = (Get-FileHash -LiteralPath $installerFile.FullName -Algorithm SHA256).Hash
                $installer = @($manifest['Installers']) | Where-Object { $_['InstallerSha256'] -eq $hash } | Select-Object -First 1
                if (-not $installer) { throw "SHA256 of $($installerFile.Name) does not match any installer in the manifest. Not uploading." }
                $instArch = [string](Get-ManifestValue -Installer $installer -Manifest $manifest -Key 'Architecture')
                if ($haveFiles -and $instArch -and $instArch -ne 'neutral' -and $instArch -ne $arch) {
                    throw "Version folder already holds the $instArch download, but $arch is selected. Select $instArch, or move that folder away and retry."
                }
                Set-Progress (($index + 0.5) / $total)

                # 3. Build silent install command
                $type = [string](Get-ManifestValue -Installer $installer -Manifest $manifest -Key 'InstallerType')
                $switches = Get-ManifestValue -Installer $installer -Manifest $manifest -Key 'InstallerSwitches'
                $result = Get-SilentInstallCommand -InstallerType $type -Switches $switches -FileName $installerFile.Name
                if (-not $result.Command) {
                    Set-RowStatus $row 'Manual'
                    $row.Cells['Command'].Value = $result.Reason
                    Write-Log "$counter $name ${version}: skipped - $($result.Reason). Files kept in $pkgDir" -Level Warn
                    continue
                }
                $row.Cells['Command'].Value = $result.Command

                # 4. DeployR - one Content Item per "<Name> <arch> <version>"; never overwrite
                $instLocale = [string](Get-ManifestValue -Installer $installer -Manifest $manifest -Key 'InstallerLocale')
                $nameLocale = ''
                if ($locale) {
                    if ($instLocale -and ($instLocale -eq $locale -or $instLocale.Split('-')[0] -eq $locale.Split('-')[0])) { $nameLocale = $instLocale }
                    else { $notes += "default installer, no $locale version" }
                }
                $info = Get-DeployRAppInfo -Name $name -Version $version -Id $id -Manifest $manifest -Installer $installer -InstallerType $type -Locale $nameLocale
                $appName = $info.DisplayName
                Set-RowStatus $row 'Uploading'
                Set-Status "$counter Uploading $appName to DeployR..." $Theme.Accent
                Set-Progress (($index + 0.65) / $total)
                $existing = $allItems | Where-Object { $_.Name -eq $appName } | Select-Object -First 1
                if ($existing) {
                    $answer = Show-AppFetchRDialog -Title 'Already in DeployR' -Kind Question -Buttons YesNo `
                        -YesText 'Upload again' -NoText 'Skip' -Message (
                        "'$appName' already exists in DeployR - this exact app, architecture and version was imported before.`r`n`r`n" +
                        'Upload it again as an additional content version of that item? Existing versions stay untouched.')
                    if ($answer -ne 'Yes') {
                        Set-RowStatus $row 'Skipped'
                        Write-Log "$counter ${appName}: skipped - already in DeployR"
                        continue
                    }
                    $contentId = $existing.Id
                    $notes += 'uploaded again as new content version'
                }
                else {
                    $newItem = New-DeployRContentItem -Name $appName -Type Folder -Purpose Application -Description $info.ItemDescription
                    $contentId = $newItem.Id
                    if ([string]::IsNullOrWhiteSpace([string]$contentId)) { throw 'DeployR returned an empty Content Item ID.' }
                    $allItems += $newItem
                }

                # "Source: <folder>" lets DeployR KeepR find this source folder later (it still verifies the files)
                $newVersion = New-DeployRContentItemVersion -ContentItemId $contentId -Status 'Active' `
                    -Description "$($info.VersionDescription). Source: $pkgDir" -SourceFolder $pkgDir -InstallationCommandLine $result.Command
                Set-RowStatus $row 'Done'
                $added++
                $notes = @("$type installer, SHA256 verified") + $notes
                Write-Log "$counter ${appName}: added to DeployR ($($notes -join '; '))" -Level Success
            }
            catch {
                Set-RowStatus $row 'Failed'
                $failed++
                Write-Log "$counter $name ${version}: failed - $($_.Exception.Message)" -IsError
            }
            finally {
                $index++
                Set-Progress ($index / $total)
            }
        }
        $summary = "Finished: $added of $($work.Count) added"
        if ($failed) { $summary += ", $failed failed" }
        $other = $work.Count - $added - $failed
        if ($other) { $summary += ", $other skipped/manual" }
        if ($failed) {
            Set-Status "$summary. Check the log." $Theme.Warn
            Set-Progress 1 $Theme.Warn
        }
        else {
            Set-Status "$summary." $Theme.Ok
            Set-Progress 1 $Theme.Ok
        }
        Write-Log $summary -Level $(if ($failed) { 'Warn' } else { 'Success' })
        # Refresh what DeployR now contains (In DeployR column + connection line)
        $script:DeployRItems = $allItems
        $script:DeployRNames = @($allItems | ForEach-Object { [string]$_.Name })
        $labelConn.Text = "$Dot  Connected  -  $($allItems.Count) content item(s) in DeployR"
        Update-InDeployRColumn
    }
    catch {
        Set-Status 'Import stopped with an error. Check the activity log.' $Theme.Err
        Set-Progress $progressBar.Tag.Value $Theme.Err
        Write-Log "ERROR: $($_.Exception.Message)" -IsError
    }
    finally {
        $script:Busy = $false
        foreach ($ctl in $controls) { $ctl.Enabled = $true }
        Update-ActionButtons
    }
})

# ===========================================================================
# Clean up: helpers
# ===========================================================================
function Format-Size {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return '{0:N2} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N1} MB' -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return '{0:N0} KB' -f ($Bytes / 1KB) }
    return '{0:N0} B' -f $Bytes
}

function Format-UnixDate {
    param($Seconds)
    try { if ([long]$Seconds -gt 0) { return [DateTimeOffset]::FromUnixTimeSeconds([long]$Seconds).LocalDateTime.ToString('yyyy-MM-dd HH:mm') } } catch {}
    return '-'
}

function Get-SafeName {
    param([string]$Name)
    $invalid = [regex]::Escape(-join [System.IO.Path]::GetInvalidFileNameChars())
    $n = ($Name -replace "[$invalid]", '_' -replace '[\[\]*?]', '_').Trim().TrimEnd('.')      # no wildcard characters: DeployR's import cmdlets use -Path
    if ($n.Length -gt 60) { $n = $n.Substring(0, 60).Trim() }
    if (-not $n) { $n = 'item' }
    return $n
}

if (-not ('AppFetchRDisk' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AppFetchRDisk {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    public static extern bool GetDiskFreeSpaceEx(string lpDirectoryName, out ulong lpFreeBytesAvailable,
        out ulong lpTotalNumberOfBytes, out ulong lpTotalNumberOfFreeBytes);
}
'@
}

function Get-FreeSpace {
    <# Free bytes available at Path (drive letter or \\server\share), from its nearest existing folder. $null if unknown. #>
    param([string]$Path)
    $probe = $Path
    while ($probe -and -not (Test-Path -LiteralPath $probe -PathType Container)) { $probe = Split-Path $probe -Parent }
    if (-not $probe) { return $null }
    $free = [uint64]0; $total = [uint64]0; $totalFree = [uint64]0
    try {
        if ([AppFetchRDisk]::GetDiskFreeSpaceEx($probe.TrimEnd('\') + '\', [ref]$free, [ref]$total, [ref]$totalFree)) { return [long]$free }
    }
    catch {}
    return $null
}

function Test-BackupFolder {
    <#
      Backup folder for the exports made before each delete (drive letter or \\server\share).
      Returns @{ Ok; Path; Exists; Message }
    #>
    param([string]$InputPath)
    $p = Get-CleanPath $InputPath
    $fail = { param($m) return @{ Ok = $false; Message = $m } }
    $example = 'e.g. D:\DeployR Backup\AppFetchR or \\server\share\DeployR Backup'
    if (-not $p) { return & $fail "Enter a folder for the exports made before each delete, $example." }
    $isDrive = $p -match '^[A-Za-z]:\\'
    $isUnc = $p -match '^\\\\[^\\]+\\[^\\]+'
    if (-not ($isDrive -or $isUnc)) { return & $fail "Use a full path, $example." }
    if ($p.Substring(2) -match '[<>:"|?*]') { return & $fail 'Path contains a character Windows does not allow in folder names: < > : " | ? *' }
    try { $full = [System.IO.Path]::GetFullPath($p).TrimEnd('\') } catch { return & $fail "Not a valid path: $($_.Exception.Message)" }
    $root = [System.IO.Path]::GetPathRoot($full)
    if ($full -eq $root.TrimEnd('\')) {
        return & $fail "Don't use the root of a drive or share. Use a subfolder, e.g. $($root.TrimEnd('\'))\DeployR Backup\AppFetchR"
    }
    if (-not (Test-Path -LiteralPath $root)) { return & $fail "Drive or share '$root' is not available on this machine." }
    foreach ($protected in @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData)) {
        if (-not $protected) { continue }
        $prot = $protected.TrimEnd('\')
        if ($full -eq $prot -or $full.StartsWith("$prot\", [System.StringComparison]::OrdinalIgnoreCase)) {
            return & $fail "That is inside a system folder ($prot). Use a dedicated folder instead."
        }
    }
    if ($script:ValidRoot) {
        # Source folders are searched in the source root, so backups must not live there (and vice versa)
        $src = $script:ValidRoot.TrimEnd('\')
        if ($full -eq $src -or $full.StartsWith("$src\", [System.StringComparison]::OrdinalIgnoreCase) -or
            $src.StartsWith("$full\", [System.StringComparison]::OrdinalIgnoreCase)) {
            return & $fail 'Keep the backup folder separate from the application source root (not inside it, not around it).'
        }
    }
    if (Test-Path -LiteralPath $full -PathType Leaf) { return & $fail 'That is a file, not a folder.' }
    $exists = Test-Path -LiteralPath $full -PathType Container
    if ($exists) {
        $probe = Join-Path $full ('.appfetchr-write-test-' + [guid]::NewGuid().ToString('N'))
        try { [System.IO.File]::WriteAllText($probe, 'test'); Remove-Item -LiteralPath $probe -Force }
        catch { return & $fail "No write permission in this folder: $($_.Exception.Message)" }
    }
    $msg = if ($exists) { 'Writable' } else { 'Does not exist yet - will be created before the first delete' }
    return @{ Ok = $true; Path = $full; Exists = $exists; Message = $msg }
}

# ===========================================================================
# Analysis (no UI): where is each content item version used?
# ===========================================================================
# References are stored as "<content item id>:<version>" (task sequence steps, boot images).
# A bare id without ":<version>" counts as "every version is used" (conservative).
$GuidRefPattern = '(?i)\b([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(?::(\d+))?'

function Test-ProtectedItem {
    <# DeployR's own content: readOnly, or a DeployR system id (00000000-0000-0000-...). #>
    param($Item)
    return ([bool]$Item.readOnly) -or ([string]$Item.id -match '^00000000-0000-0000-')
}

function Add-Reference {
    param([hashtable]$Refs, [string]$Text, [string]$Source)
    foreach ($m in [regex]::Matches($Text, $GuidRefPattern)) {
        $id = $m.Groups[1].Value.ToLowerInvariant()
        if (-not $Refs.ContainsKey($id)) {
            $Refs[$id] = @{ All = $false; Versions = @{}; By = [System.Collections.Generic.List[string]]::new() }
        }
        $r = $Refs[$id]
        $label = $Source
        if ($m.Groups[2].Success) {
            $r.Versions[[int]$m.Groups[2].Value] = $true
            $label = "$Source  ->  v$($m.Groups[2].Value)"
        }
        else { $r.All = $true }
        if (-not $r.By.Contains($label)) { $r.By.Add($label) }
    }
}

function ConvertTo-FlatJson {
    param($Object)
    return ($Object | ConvertTo-Json -Depth 40 -Compress -WarningAction SilentlyContinue)
}

function Get-CleanupAnalysis {
    <#
      Reads content items, task sequence versions (any status), boot images and step definitions
      and classifies every content item version. Throws if any source can't be read, so nothing
      is ever classified as "Unused" from incomplete data.
    #>
    param([int]$KeepVersions = 2)

    $need = 'Get-DeployRTaskSequence', 'Get-DeployRTaskSequenceVersion', 'Get-DeployRMetadata',
        'Export-DeployRContentItem', 'Remove-DeployRMetadata', 'Get-DeployRContentItemVersionContentInfo'
    $missing = @($need | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
    if ($missing.Count) { throw "This DeployR.Utility module has no $($missing -join ', '). Clean up needs a newer DeployR.Utility." }

    $items = @(Get-DeployRContentItem)
    $refs = @{}

    # Task sequences: every version, whatever its status
    $taskSequences = @(Get-DeployRTaskSequence)
    $tsVersions = @(Get-DeployRTaskSequenceVersion -Status Any)
    if ($taskSequences.Count -gt 0 -and $tsVersions.Count -eq 0) {
        throw 'DeployR returned task sequences but no task sequence versions. Stopping so nothing is wrongly marked as unused.'
    }
    $tsNames = @{}
    foreach ($t in $taskSequences) { $tsNames[([string]$t.id).ToLowerInvariant()] = [string]$t.name }
    # Every task sequence must come back with at least one version (guards against a partial list)
    $tsWithVersions = @{}
    foreach ($tv in $tsVersions) { $tsWithVersions[([string]$tv.taskSequenceId).ToLowerInvariant()] = $true }
    $missing = @($tsNames.Keys | Where-Object { -not $tsWithVersions.ContainsKey($_) })
    if ($missing.Count) {
        throw "No versions returned for task sequence(s): $(($missing | ForEach-Object { $tsNames[$_] }) -join ', '). Stopping so nothing is wrongly marked as unused."
    }
    foreach ($tv in $tsVersions) {
        $name = [string]$tv.name
        if (-not $name) { $name = $tsNames[([string]$tv.taskSequenceId).ToLowerInvariant()] }
        if (-not $name) { $name = [string]$tv.taskSequenceId }
        Add-Reference -Refs $refs -Text (ConvertTo-FlatJson $tv) -Source "Task sequence '$name' v$($tv.versionNo) ($($tv.status -replace '_', ' '))"
    }

    # Boot images (certificate, drivers, StifleR client, WinRE, extra files)
    $bootImages = @(Get-DeployRMetadata -Type BootImage -PageSize 5000)
    foreach ($b in $bootImages) {
        Add-Reference -Refs $refs -Text (ConvertTo-FlatJson $b) -Source "Boot image '$($b.name)'"
    }

    # Step definitions (e.g. a script stored in a content item)
    $stepDefinitions = @(Get-DeployRMetadata -Type StepDefinition -PageSize 5000)
    foreach ($s in $stepDefinitions) {
        Add-Reference -Refs $refs -Text (ConvertTo-FlatJson $s) -Source "Step definition '$($s.name)'"
    }

    # Duplicates (item level, unprotected items of the same purpose)
    $userItems = @($items | Where-Object { -not (Test-ProtectedItem $_) })
    $dupOf = @{}
    foreach ($a in $userItems) {
        foreach ($b in $userItems) {
            if ($a.id -eq $b.id -or [string]$a.contentItemPurpose -ne [string]$b.contentItemPurpose) { continue }
            # "Name 2", "Name (2)", "Name copy", "Name - Copy" next to an item called exactly "Name"
            $pattern = '^' + [regex]::Escape(([string]$b.name).Trim()) + '\s*(-\s*)?(\(copy\)|copy|\(\d+\)|\d+)$'
            if (([string]$a.name).Trim() -match $pattern) { $dupOf[[string]$a.id] = "same name as '$($b.name)'"; break }
        }
    }
    $byHash = @{}
    foreach ($it in $userItems) {
        foreach ($v in @($it.versions)) {
            $h = [string]$v.hash
            if (-not $h) { continue }
            if (-not $byHash.ContainsKey($h)) { $byHash[$h] = [System.Collections.Generic.List[object]]::new() }
            if (-not $byHash[$h].Contains($it)) { $byHash[$h].Add($it) }
        }
    }
    foreach ($h in @($byHash.Keys)) {
        $group = @($byHash[$h])
        if ($group.Count -lt 2) { continue }
        # Keep a referenced one, otherwise the oldest; the others are duplicates of it
        $keep = $group | Where-Object { $refs.ContainsKey(([string]$_.id).ToLowerInvariant()) } | Select-Object -First 1
        if (-not $keep) { $keep = $group | Sort-Object { [long]$_.createdDate } | Select-Object -First 1 }
        foreach ($g in $group) {
            if ([string]$g.id -ne [string]$keep.id -and -not $dupOf.ContainsKey([string]$g.id)) {
                $dupOf[[string]$g.id] = "same content (hash) as '$($keep.name)'"
            }
        }
    }

    # One row per content item version
    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($it in $items) {
        $id = ([string]$it.id).ToLowerInvariant()
        $protected = Test-ProtectedItem $it
        $ref = if ($refs.ContainsKey($id)) { $refs[$id] } else { $null }
        $versions = @($it.versions | Sort-Object { [int]$_.versionNo } -Descending)
        $rank = 0
        foreach ($v in $versions) {
            $rank++
            $vn = [int]$v.versionNo
            $inUse = ($null -ne $ref) -and ($ref.All -or $ref.Versions.ContainsKey($vn))
            if ($protected) {
                $finding = 'Protected'; $reason = 'DeployR system content. AppFetchR never deletes it.'
            }
            elseif ($inUse) {
                $finding = 'In use'; $reason = 'This version is referenced (see Used by).'
            }
            elseif ($null -eq $ref) {
                if ($dupOf.ContainsKey([string]$it.id)) {
                    $finding = 'Duplicate'; $reason = "Not referenced anywhere; $($dupOf[[string]$it.id])."
                }
                else {
                    $finding = 'Unused'; $reason = 'Not referenced by any task sequence, boot image or step definition.'
                }
            }
            elseif ($rank -gt $KeepVersions) {
                $finding = 'Old version'; $reason = "Not referenced, and older than the newest $KeepVersions version(s) of this item."
            }
            else {
                $finding = 'Kept'; $reason = "Not referenced itself, but one of the newest $KeepVersions version(s) of an item that is in use."
            }
            $info = if ([string]$v.status -eq 'In_Development' -and $inUse) { 'Status is In development, but a task sequence uses it.' } else { '' }
            $rows.Add([pscustomobject]@{
                Key              = "$id|$vn"
                ItemId           = [string]$it.id
                Name             = [string]$it.name
                Version          = $vn
                Status           = [string]$v.status
                Purpose          = [string]$it.contentItemPurpose
                Type             = [string]$it.contentItemType
                Size             = [long]$v.contentSize
                Hash             = [string]$v.hash
                Command          = [string]$v.installationCommandLine
                Path             = [string]$v.relativePath
                Created          = $v.createdDate
                Description      = [string]$v.description
                Protected        = [bool]$protected
                InUse            = [bool]$inUse
                UsedBy           = @(if ($null -ne $ref) { $ref.By })
                Finding          = $finding
                Reason           = $reason
                Info             = $info
                Deletable        = ($finding -in 'Unused', 'Old version', 'Duplicate')
                ItemVersionCount = $versions.Count
                ItemObject       = $it
                VersionObject    = $v
            })
        }
    }

    return [pscustomobject]@{
        Rows                 = $rows
        Items                = $items
        ItemCount            = $items.Count
        TaskSequenceVersions = $tsVersions.Count
        BootImages           = $bootImages.Count
        StepDefinitions      = $stepDefinitions.Count
    }
}

function Test-UnderRoot {
    <# True when Path is strictly inside one of the roots (never a root itself). #>
    param([string]$Path, [string[]]$Roots)
    try { $full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\') } catch { return $false }
    foreach ($r in $Roots) {
        $root = [System.IO.Path]::GetFullPath($r).TrimEnd('\')
        if ($full.StartsWith($root + '\', [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Get-VersionFileList {
    <# Files DeployR holds for one content version: @{ Rel = 'sub\file.msi'; Length = 123 } #>
    param([string]$ItemId, [int]$Version)
    $info = @(Get-DeployRContentItemVersionContentInfo -ContentId $ItemId -ContentVersion "$Version")
    $files = foreach ($f in $info) {
        if ([string]$f.attributes -match 'Directory') { continue }
        $rel = (([string]$f.fullName) -replace '^\.[\\/]', '') -replace '/', '\'
        if ($rel) { [pscustomobject]@{ Rel = $rel; Length = [long]$f.length } }
    }
    return @($files)
}

function Test-FolderMatchesFiles {
    <# Exact match: same number of files, same relative paths, same sizes. Nothing extra, nothing missing. #>
    param([string]$Folder, [object[]]$Files)
    $actual = @(Get-ChildItem -LiteralPath $Folder -Recurse -File -Force -ErrorAction Stop)
    if ($actual.Count -ne $Files.Count) { return $false }
    $want = @{}
    foreach ($f in $Files) { $want[$f.Rel.ToLowerInvariant()] = [long]$f.Length }
    $prefix = $Folder.TrimEnd('\') + '\'
    foreach ($a in $actual) {
        $rel = $a.FullName.Substring($prefix.Length).ToLowerInvariant()
        if (-not $want.ContainsKey($rel) -or $want[$rel] -ne [long]$a.Length) { return $false }
    }
    return $true
}

function Find-SourceFolder {
    <#
      Returns @{ Path; Reason }. Path is set only when exactly ONE folder inside the source roots
      holds exactly the files DeployR has for this version.
      Candidates: the "Source: <folder>" that AppFetchR 1.5+ writes into the version description,
      plus folders found by searching the roots for the version's largest file.
    #>
    param([object[]]$Files, [string[]]$Roots, [string]$Description)
    if (-not $Roots.Count) { return @{ Path = $null; Reason = 'no source roots set' } }
    if (-not $Files.Count) { return @{ Path = $null; Reason = 'DeployR returned no file list' } }
    $candidates = [System.Collections.Generic.List[string]]::new()
    if ($Description -match '(?i)Source:\s*(.+?)\s*$') { $candidates.Add($Matches[1].Trim()) }
    $anchor = $Files | Sort-Object Length -Descending | Select-Object -First 1
    $anchorName = Split-Path $anchor.Rel -Leaf
    $levelsUp = ($anchor.Rel -split '\\').Count - 1          # sub-folders inside the version folder
    foreach ($root in $Roots) {
        foreach ($hit in @(Get-ChildItem -LiteralPath $root -Recurse -Depth 6 -File -Filter $anchorName -ErrorAction SilentlyContinue)) {
            if ([long]$hit.Length -ne [long]$anchor.Length) { continue }
            $dir = $hit.Directory
            for ($i = 0; $i -lt $levelsUp -and $dir; $i++) { $dir = $dir.Parent }
            if ($dir) { $candidates.Add($dir.FullName) }
        }
    }
    $matched = @($candidates | Sort-Object -Unique | Where-Object {
        $c = $_
        try {
            (Test-UnderRoot -Path $c -Roots $Roots) -and (Test-Path -LiteralPath $c -PathType Container) -and (Test-FolderMatchesFiles -Folder $c -Files $Files)
        }
        catch { $false }
    })
    if ($matched.Count -eq 1) { return @{ Path = $matched[0]; Reason = 'files match DeployR exactly' } }
    if ($matched.Count -gt 1) { return @{ Path = $null; Reason = "$($matched.Count) folders match - left alone" } }
    return @{ Path = $null; Reason = 'no folder with exactly these files' }
}

function Remove-SourceFolder {
    <#
      Moves the folder into $BackupFolder (when given) or deletes it permanently.
      Afterwards removes the parent folder too if it is now empty and still inside a source root.
    #>
    param([string]$Path, [string[]]$Roots, [string]$BackupFolder)
    if (-not (Test-UnderRoot -Path $Path -Roots $Roots)) { throw 'folder is not inside a source root' }
    if ($BackupFolder) {
        New-Item -ItemType Directory -Path $BackupFolder -Force | Out-Null
        $dest = Join-Path $BackupFolder (Split-Path $Path -Leaf)
        if (Test-Path -LiteralPath $dest) { $dest = "$dest-$(Get-Date -Format 'HHmmss')" }
        if ([System.IO.Path]::GetPathRoot($Path) -eq [System.IO.Path]::GetPathRoot($BackupFolder)) {
            Move-Item -LiteralPath $Path -Destination $dest
        }
        else {
            # Different drives: copy, verify, then delete the original
            Copy-Item -LiteralPath $Path -Destination $dest -Recurse
            $src = @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force)
            $dst = @(Get-ChildItem -LiteralPath $dest -Recurse -File -Force)
            if ($src.Count -ne $dst.Count -or ($src | Measure-Object Length -Sum).Sum -ne ($dst | Measure-Object Length -Sum).Sum) {
                throw 'the copy in the backup folder does not match - the source folder was left in place'
            }
            Remove-Item -LiteralPath $Path -Recurse -Force
        }
    }
    else {
        Remove-Item -LiteralPath $Path -Recurse -Force
    }
    if (Test-Path -LiteralPath $Path) { throw 'folder still exists' }
    $parent = Split-Path $Path -Parent
    if ($parent -and (Test-UnderRoot -Path $parent -Roots $Roots) -and -not (Get-ChildItem -LiteralPath $parent -Force | Select-Object -First 1)) {
        Remove-Item -LiteralPath $parent -Force
    }
    return $dest
}


# ===========================================================================
# Clean up tab: same area as the Import controls (search row down to the action bar)
# ===========================================================================
$script:ValidBackup = $null
$script:CleanRoots = @()
$script:KeepVersions = 2
try { if ([int]$settings.KeepVersions -in 1, 2, 3) { $script:KeepVersions = [int]$settings.KeepVersions } } catch {}

$cleanPanel = New-Object System.Windows.Forms.Panel
$cleanPanel.Location = New-Object System.Drawing.Point(0, 146)
$cleanPanel.Size = New-Object System.Drawing.Size(1100, 568)
$cleanPanel.Anchor = $anchorTLR
$cleanPanel.BackColor = $Theme.Bg
$cleanPanel.Visible = $false
$form.Controls.Add($cleanPanel)

# Summary: one bordered box, four cells with thin dividers; "could be freed" gets a faint amber tint
$script:CleanStats = @{}
$script:CleanMode = 'Content'          # 'Content' (analysis) or 'Backups' (restore)
$SummaryPartsContent = @(@('Total', 'ALL CONTENT', 0.25), @('Yours', 'YOUR CONTENT', 0.21), @('Protected', 'DEPLOYR (PROTECTED)', 0.24), @('Findings', 'COULD BE FREED', 0.30))
$SummaryPartsBackups = @(@('Runs', 'BACKUP RUNS', 0.20), @('Exports', 'EXPORTS', 0.24), @('Present', 'ALREADY IN DEPLOYR', 0.26), @('Restorable', 'RESTORABLE', 0.30))
$summaryBox = New-Object System.Windows.Forms.Panel
$summaryBox.Location = New-Object System.Drawing.Point(28, 490)      # sits just above the Refresh / Delete row
$summaryBox.Size = New-Object System.Drawing.Size(1044, 34)
$summaryBox.Anchor = $anchorBLR
$summaryBox.BackColor = $Theme.Bg
$summaryBox.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    Invoke-RoundedFill -G $g -Control $s -Fill $Theme.Panel -Border $null -Radius 8
    $h = $s.Height
    $flags = [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, NoPadding, EndEllipsis'
    $parts = $SummaryPartsContent
    $emptyText = 'Connect to see how much space your content uses.'
    if ($script:CleanMode -eq 'Backups') { $parts = $SummaryPartsBackups; $emptyText = 'Connect to see what the backup folder holds.' }
    if (-not $script:CleanStats.Count) {
        [System.Windows.Forms.TextRenderer]::DrawText($g, $emptyText, $FontNormal,
            (New-Object System.Drawing.Rectangle(14, 0, ($s.Width - 28), $h)), $Theme.Muted, $flags)
    }
    else {
        $x = 0
        for ($i = 0; $i -lt $parts.Count; $i++) {
            $part = $parts[$i]
            $w = if ($i -eq $parts.Count - 1) { $s.Width - $x } else { [int]($s.Width * $part[2]) }
            $stat = $script:CleanStats[$part[0]]
            $color = if ($stat -and $stat.Color) { $stat.Color } else { $Theme.Text }
            if ($part[0] -eq 'Findings' -and $stat -and $stat.Color -eq $Theme.Warn) {
                # faint amber tint, clipped to the rounded box so the right corners stay round
                $clip = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF(0.5, 0.5, ($s.Width - 1.5), ($h - 1.5))) -Radius 8
                $g.SetClip($clip)
                $tint = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(28, $Theme.Warn))
                $g.FillRectangle($tint, $x, 0, $w, $h)
                $tint.Dispose(); $g.ResetClip(); $clip.Dispose()
            }
            if ($i -gt 0) {
                $pen = New-Object System.Drawing.Pen($Theme.Border, 1)
                $g.DrawLine($pen, [float]($x + 0.5), [float]7, [float]($x + 0.5), [float]($h - 7)); $pen.Dispose()
            }
            # Measure without EndEllipsis (with it and no width limit the caption is shortened to "A...")
            $measureFlags = [System.Windows.Forms.TextFormatFlags]'SingleLine, NoPadding'
            $capW = [System.Windows.Forms.TextRenderer]::MeasureText($g, $part[1], $FontLabel, (New-Object System.Drawing.Size(0, 0)), $measureFlags).Width
            [System.Windows.Forms.TextRenderer]::DrawText($g, $part[1], $FontLabel,
                (New-Object System.Drawing.Rectangle(($x + 14), 0, ($capW + 2), $h)), $Theme.Muted, $flags)
            $valX = $x + 14 + $capW + 8
            $text = if ($stat) { $stat.Text } else { '-' }
            [System.Windows.Forms.TextRenderer]::DrawText($g, $text, $FontButtonPrimary,
                (New-Object System.Drawing.Rectangle($valX, 0, [Math]::Max(0, $x + $w - $valX - 10), $h)), $color, $flags)
            $x += $w
        }
    }
    # border last, so the tint never covers it
    $g.SmoothingMode = 'AntiAlias'
    $outline = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF(0.5, 0.5, ($s.Width - 1.5), ($h - 1.5))) -Radius 8
    $pen = New-Object System.Drawing.Pen($Theme.Border, 1); $g.DrawPath($pen, $outline); $pen.Dispose(); $outline.Dispose()
})
$summaryBox.Add_Resize({ $this.Invalidate() })
$cleanPanel.Controls.Add($summaryBox)

# Filters (row 2, left)
$script:CleanFilter = 'Findings'
$filterDefs = [ordered]@{
    'Findings'  = 'Findings'
    'All'       = 'All'
    'Unused'    = 'Unused'
    'Duplicate' = 'Duplicates'
    'In use'    = 'In use'
    'Protected' = 'Protected'
}
$filterButtons = @()
$fx = 28
foreach ($key in $filterDefs.Keys) {
    $fb = New-ThemedButton -Text $filterDefs[$key] -X $fx -Y 0 -W 120
    $fb.Tag.FilterKey = $key
    $fb.Tag.Selected = ($key -eq $script:CleanFilter)
    $fb.Add_Click({
        $script:CleanFilter = $this.Tag.FilterKey
        foreach ($b in $filterButtons) { $b.Tag.Selected = ($b.Tag.FilterKey -eq $script:CleanFilter); $b.Invalidate() }
        Update-CleanGrid
    })
    $cleanPanel.Controls.Add($fb)
    $filterButtons += $fb
    $fx += 120 + 8
}

# Keep newest N versions (row 2, right end): small label + 1 / 2 / 3
$labelKeep = New-ThemedLabel -Text 'KEEP NEWEST' -X 800 -Y 0 -W 136 -H 34
$labelKeep.TextAlign = 'MiddleRight'
$labelKeep.Anchor = $anchorTR
$cleanPanel.Controls.Add($labelKeep)
$keepButtons = @()
$keepX = 944
foreach ($n in 1, 2, 3) {
    $kb = New-ThemedButton -Text "$n" -X $keepX -Y 0 -W 40
    $kb.Anchor = $anchorTR
    $kb.Tag.Selected = ($n -eq $script:KeepVersions)
    $kb.Add_Click({
        if ($script:Busy) { return }
        $script:KeepVersions = [int]$this.Text
        foreach ($b in $keepButtons) { $b.Tag.Selected = ($b.Text -eq $this.Text); $b.Invalidate() }
        Save-Settings
        Invoke-CleanAnalysis
    })
    $cleanPanel.Controls.Add($kb)
    $keepButtons += $kb
    $keepX += 44
}

# Backups mode: one line instead of the filters / keep buttons
$labelBackupsInfo = New-ThemedLabel -Text '' -X 28 -Y 0 -W 1044 -H 34 -Font $FontNormal -Color $Theme.Muted
$labelBackupsInfo.TextAlign = 'MiddleLeft'
$labelBackupsInfo.Anchor = $anchorTLR
$labelBackupsInfo.AutoEllipsis = $true
$labelBackupsInfo.Visible = $false
$cleanPanel.Controls.Add($labelBackupsInfo)

# --- Content grid (left) ---
$gridClean = New-Object System.Windows.Forms.DataGridView
Set-GridTheme $gridClean
$gridClean.ReadOnly = $true
$gridClean.MultiSelect = $false
$pickCol = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$pickCol.Name = 'Pick'; $pickCol.HeaderText = ''; $pickCol.AutoSizeMode = 'None'; $pickCol.Width = 40
[void]$gridClean.Columns.Add($pickCol)
foreach ($c in @(@('Name', 36), @('Ver', 7), @('Status', 13), @('Purpose', 14), @('Size', 11), @('Finding', 15), @('Key', 1))) {
    $col = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
    $col.Name = $c[0]; $col.HeaderText = $c[0].ToUpper(); $col.FillWeight = $c[1]
    $col.SortMode = 'NotSortable'
    [void]$gridClean.Columns.Add($col)
}
$gridClean.Columns['Key'].Visible = $false
$gridClean.Columns['Size'].DefaultCellStyle.Alignment = 'MiddleRight'
$gridClean.Columns['Size'].HeaderCell.Style.Alignment = 'MiddleRight'
$cleanPanel.Controls.Add((New-RoundedContainer -Child $gridClean -X 28 -Y 44 -W 700 -H 438 -Anchor $anchorAll))
Add-SlimScrollBar $gridClean
Add-EmptyHint $gridClean 'Enter the DeployR passcode and click Connect to analyse the content'

# --- Details (right): a one-column grid, so it gets the same slim scrollbar as the other grids ---
$gridCleanDetails = New-Object System.Windows.Forms.DataGridView
Set-GridTheme $gridCleanDetails
$gridCleanDetails.ColumnHeadersVisible = $false
$gridCleanDetails.ReadOnly = $true
$gridCleanDetails.CellBorderStyle = 'None'
$gridCleanDetails.ClipboardCopyMode = 'EnableWithoutHeaderText'
$gridCleanDetails.AutoSizeRowsMode = 'AllCells'
$gridCleanDetails.DefaultCellStyle.WrapMode = [System.Windows.Forms.DataGridViewTriState]::True
$gridCleanDetails.DefaultCellStyle.Padding = New-Object System.Windows.Forms.Padding(2, 1, 8, 1)
$gridCleanDetails.DefaultCellStyle.SelectionBackColor = $Theme.Panel        # no visible selection
$gridCleanDetails.DefaultCellStyle.SelectionForeColor = $Theme.Text
$gridCleanDetails.AlternatingRowsDefaultCellStyle.BackColor = $Theme.Panel
$cleanDetailsCol = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$cleanDetailsCol.Name = 'Line'
[void]$gridCleanDetails.Columns.Add($cleanDetailsCol)
$cleanDetailsBox = New-RoundedContainer -Child $gridCleanDetails -X 736 -Y 44 -W 336 -H 438 -Anchor $anchorTRB
$cleanDetailsBox.Padding = New-Object System.Windows.Forms.Padding(10, 10, 8, 10)
$cleanPanel.Controls.Add($cleanDetailsBox)
Add-SlimScrollBar $gridCleanDetails

function Set-CleanDetails {
    <# Fills the details panel. -Lines: list of @{ Text; Color; Font } (Color/Font optional). #>
    param([object[]]$Lines)
    $gridCleanDetails.Rows.Clear()
    foreach ($l in $Lines) {
        $i = $gridCleanDetails.Rows.Add([string]$l.Text)
        $style = $gridCleanDetails.Rows[$i].DefaultCellStyle
        if ($l.Color) { $style.ForeColor = $l.Color; $style.SelectionForeColor = $l.Color }
        if ($l.Font) { $style.Font = $l.Font }
    }
    $gridCleanDetails.ClearSelection()
    Set-GridFirstRow -Grid $gridCleanDetails -Index 0
}

function Get-FindingColor {
    param([string]$Finding)
    switch ($Finding) {
        'Unused' { $Theme.Warn }
        'Duplicate' { $Theme.Warn }
        'Old version' { $Theme.Accent }
        'In use' { $Theme.Ok }
        'Restore item' { $Theme.Accent }
        'Add version' { $Theme.Accent }
        default { $Theme.Muted }      # Protected, Kept
    }
}

# Finding as a coloured pill
$gridClean.Add_CellPainting({
    param($s, $e)
    if ($e.RowIndex -lt 0 -or $s.Columns[$e.ColumnIndex].Name -ne 'Finding') { return }
    $e.PaintBackground($e.CellBounds, $true)
    $text = [string]$e.Value
    if ($text) {
        $g = $e.Graphics
        $g.SmoothingMode = 'AntiAlias'
        $color = Get-FindingColor $text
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

# Custom checkbox: accent box + tick when ticked, dim box with a dash when the row can't be ticked
$script:CleanHoverRow = -1
$gridClean.Add_CellPainting({
    param($s, $e)
    if ($e.ColumnIndex -ne 0 -or $e.RowIndex -lt 0) { return }
    $e.PaintBackground($e.CellBounds, $true)
    $g = $e.Graphics
    $g.SmoothingMode = 'AntiAlias'
    $size = 18
    $x = $e.CellBounds.X + [int](($e.CellBounds.Width - $size) / 2)
    $y = $e.CellBounds.Y + [int](($e.CellBounds.Height - $size) / 2)
    $rect = New-Object System.Drawing.RectangleF($x, $y, $size, $size)
    $path = New-RoundedPath -Rect $rect -Radius 5
    $checked = ($e.Value -eq $true)
    $hover = ($script:CleanHoverRow -eq $e.RowIndex)
    $r = $script:CleanRowByKey[[string]$s.Rows[$e.RowIndex].Tag]
    $blocked = -not ($r -and $r.Deletable)
    if ($blocked) {
        $brush = New-Object System.Drawing.SolidBrush($Theme.Panel)
        $g.FillPath($brush, $path); $brush.Dispose()
        $pen = New-Object System.Drawing.Pen($Theme.Header, 1.5)
        $g.DrawPath($pen, $path); $pen.Dispose()
        $pen = New-Object System.Drawing.Pen($Theme.Border, 2)
        $g.DrawLine($pen, [float]($x + 5), [float]($y + 9), [float]($x + 13), [float]($y + 9)); $pen.Dispose()
    }
    elseif ($checked) {
        $tick = if ($script:CleanMode -eq 'Backups') { if ($hover) { $Theme.AccentHov } else { $Theme.Accent } } elseif ($hover) { $Theme.ErrHov } else { $Theme.Err }
        $brush = New-Object System.Drawing.SolidBrush($tick)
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
        $brush = New-Object System.Drawing.SolidBrush($Theme.Bg)
        $g.FillPath($brush, $path); $brush.Dispose()
        $pen = New-Object System.Drawing.Pen($(if ($hover) { $Theme.Muted } else { $Theme.Border }), 1.5)
        $g.DrawPath($pen, $path); $pen.Dispose()
    }
    $path.Dispose()
    $e.Handled = $true
})
$gridClean.Add_CellMouseEnter({
    param($s, $e)
    if ($e.ColumnIndex -eq 0 -and $e.RowIndex -ge 0) {
        $script:CleanHoverRow = $e.RowIndex
        $s.InvalidateCell(0, $e.RowIndex)
        $s.Cursor = [System.Windows.Forms.Cursors]::Hand
    }
})
$gridClean.Add_CellMouseLeave({
    param($s, $e)
    if ($e.ColumnIndex -eq 0 -and $e.RowIndex -ge 0) {
        $script:CleanHoverRow = -1
        if ($e.RowIndex -lt $s.RowCount) { $s.InvalidateCell(0, $e.RowIndex) }
        $s.Cursor = [System.Windows.Forms.Cursors]::Default
    }
})

# --- Action bar (bottom): status + progress left, buttons right ---
$labelCleanStatus = New-ThemedLabel -Text 'Enter the DeployR passcode and click Connect to analyse the content.' -X 28 -Y 534 -W 700 -H 34 -Font $FontNormal -Color $Theme.Muted
$labelCleanStatus.TextAlign = 'MiddleLeft'
$labelCleanStatus.Anchor = $anchorBLR
$labelCleanStatus.AutoEllipsis = $true
$buttonRefresh = New-ThemedButton -Text 'Refresh' -X 744 -Y 534 -W 150
$buttonRefresh.Anchor = $anchorBR
$buttonRefresh.Enabled = $false
$cleanPanel.Controls.Add($buttonRefresh)
$buttonDelete = New-ThemedButton -Text 'Delete selected' -X 902 -Y 534 -W 170 -Danger
$buttonDelete.Anchor = $anchorBR
$buttonDelete.Enabled = $false
$cleanPanel.Controls.Add($buttonDelete)

$progressClean = New-Object System.Windows.Forms.Panel
$progressClean.Location = New-Object System.Drawing.Point(388, 548)
$progressClean.Size = New-Object System.Drawing.Size(340, 6)
$progressClean.Anchor = $anchorBLR
$progressClean.BackColor = $Theme.Bg
$progressClean.Visible = $false
$progressClean.Tag = @{ Value = 0.0; Color = $Theme.Accent }
$progressClean.Add_Paint({
    param($s, $e)
    $g = $e.Graphics
    $g.Clear($Theme.Bg)
    $g.SmoothingMode = 'AntiAlias'
    $track = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF(0, 0, ($s.Width - 1), ($s.Height - 1))) -Radius 3
    $b = New-Object System.Drawing.SolidBrush($Theme.Header); $g.FillPath($b, $track); $b.Dispose(); $track.Dispose()
    $w = [float](($s.Width - 1) * $s.Tag.Value)
    if ($w -ge 1) {
        $w = [Math]::Max($w, [float]($s.Height - 1))
        $fill = New-RoundedPath -Rect (New-Object System.Drawing.RectangleF(0, 0, $w, ($s.Height - 1))) -Radius 3
        $b = New-Object System.Drawing.SolidBrush($s.Tag.Color); $g.FillPath($b, $fill); $b.Dispose(); $fill.Dispose()
    }
})
$progressClean.Add_Resize({ $this.Invalidate() })
$cleanPanel.Controls.Add($progressClean)
$cleanPanel.Controls.Add($labelCleanStatus)

function Write-DeleteLog {
    # One CSV row per action in <backup folder>\AppFetchR-DeleteLog.csv. Never stops the run.
    param([string]$Action, [string]$Name, [string]$ItemId, [string]$Version = '', $Size = $null,
          [string]$Backup = '', [string]$Result = 'OK', [string]$SourceFolder = '')
    if (-not $script:DeleteLogPath) { return }
    try {
        [pscustomobject][ordered]@{
            Time         = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
            User         = "$env:USERDOMAIN\$env:USERNAME"
            Computer     = $env:COMPUTERNAME
            Action       = $Action
            Name         = $Name
            ItemId       = $ItemId
            Version      = $Version
            SizeBytes    = $(if ($null -ne $Size) { [long]$Size } else { '' })
            Backup       = $Backup
            SourceFolder = $SourceFolder
            Result       = $Result
            Tool         = "AppFetchR $AppVersion"
        } | Export-Csv -LiteralPath $script:DeleteLogPath -Append -NoTypeInformation -Encoding utf8
    }
    catch { Write-Log "Could not write to the delete log ($($script:DeleteLogPath)): $($_.Exception.Message)" -Level Warn }
}

function Write-BackupManifest {
    # backup.json next to each export: what was deleted from it, so a restore knows what to bring back
    param([string]$Folder, $Plan)
    $manifest = [ordered]@{
        Tool            = "AppFetchR $AppVersion"
        ExportedAt      = (Get-Date).ToString('o')
        Computer        = $env:COMPUTERNAME
        User            = "$env:USERDOMAIN\$env:USERNAME"
        ItemId          = $Plan.ItemId
        Name            = $Plan.Name
        WholeItem       = [bool]$Plan.Whole
        DeletedVersions = @($Plan.Rows | ForEach-Object { [ordered]@{ Version = $_.Version; SizeBytes = [long]$_.Size; Description = $_.Description } })
    }
    $manifest | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $Folder 'backup.json') -Encoding utf8
}

function Set-CleanStatus {
    param([string]$Text, $Color = $Theme.Muted, [switch]$Log)
    $labelCleanStatus.Text = $Text
    $labelCleanStatus.ForeColor = $Color
    $statusTip.SetToolTip($labelCleanStatus, $Text)
    if ($Log) {
        $lvl = if ($Color -eq $Theme.Err) { 'Error' } elseif ($Color -eq $Theme.Warn) { 'Warn' } elseif ($Color -eq $Theme.Ok) { 'Success' } else { 'Info' }
        Write-Log $Text -Level $lvl
    }
    [System.Windows.Forms.Application]::DoEvents()
}

function Show-CleanProgress {
    param([bool]$Visible)
    $right = $buttonRefresh.Left - 16
    if ($Visible) {
        $labelCleanStatus.Anchor = [System.Windows.Forms.AnchorStyles]'Bottom, Left'
        $labelCleanStatus.Width = 344
        $progressClean.Left = 28 + 344 + 16
        $progressClean.Width = [Math]::Max(60, $right - $progressClean.Left)
    }
    else {
        $labelCleanStatus.Anchor = $anchorBLR
        $labelCleanStatus.Width = $right - 28
    }
    $progressClean.Visible = $Visible
}

function Set-CleanProgress {
    param([double]$Value, $Color)
    $progressClean.Tag.Value = [Math]::Min(1.0, [Math]::Max(0.0, $Value))
    if ($Color) { $progressClean.Tag.Color = $Color }
    $progressClean.Invalidate()
    [System.Windows.Forms.Application]::DoEvents()
}


# ===========================================================================
# State, grid and details
# ===========================================================================
$script:CleanAnalysis = $null
$script:CleanPicked = [System.Collections.Generic.HashSet[string]]::new()
$script:CleanRowByKey = @{}

$FindingOrder = @{ 'Unused' = 0; 'Duplicate' = 1; 'Old version' = 2; 'Kept' = 3; 'In use' = 4; 'Protected' = 5 }

function Test-FilterMatch {
    param($Row)
    switch ($script:CleanFilter) {
        'All' { return $true }
        'Findings' { return [bool]$Row.Deletable }
        default { return ($Row.Finding -eq $script:CleanFilter) }
    }
}

function Update-CleanSummary {
    if ($script:CleanMode -eq 'Backups') { Update-BackupSummary; return }
    $rows = if ($script:CleanAnalysis) { @($script:CleanAnalysis.Rows) } else { @() }
    if (-not $rows.Count) {
        $script:CleanStats = @{}
    }
    else {
        $all = ($rows | Measure-Object Size -Sum).Sum
        $prot = ($rows | Where-Object Protected | Measure-Object Size -Sum).Sum
        $find = @($rows | Where-Object Deletable)
        $findSize = ($find | Measure-Object Size -Sum).Sum
        $script:CleanStats = @{
            Total     = @{ Text = "$(Format-Size $all) ($($script:CleanAnalysis.ItemCount) items)" }
            Yours     = @{ Text = Format-Size ($all - $prot) }
            Protected = @{ Text = Format-Size $prot; Color = $Theme.Muted }
            Findings  = @{ Text = $(if ($find.Count) { "$(Format-Size $findSize) ($($find.Count) version$(if ($find.Count -ne 1) { 's' }))" } else { 'nothing' })
                           Color = $(if ($find.Count) { $Theme.Warn } else { $Theme.Ok }) }
        }
    }
    $summaryBox.Invalidate()
    # Filter buttons show their counts
    foreach ($b in $filterButtons) {
        $key = $b.Tag.FilterKey
        $n = switch ($key) {
            'All' { $rows.Count }
            'Findings' { @($rows | Where-Object Deletable).Count }
            default { @($rows | Where-Object { $_.Finding -eq $key }).Count }
        }
        $b.Text = if ($rows.Count) { "$($filterDefs[$key])  ($n)" } else { $filterDefs[$key] }
        $b.Invalidate()
    }
}

function Update-CleanButtons {
    if ($script:Busy) { $buttonDelete.Enabled = $false; $buttonRefresh.Enabled = $false; return }
    $set = $script:CleanPicked
    if ($script:CleanMode -eq 'Backups') { $set = $script:BackupPicked }
    $n = $set.Count
    $verb = if ($script:CleanMode -eq 'Backups') { 'Restore' } else { 'Delete' }
    $buttonDelete.Text = if ($n) { "$verb $n selected" } else { "$verb selected" }
    $buttonDelete.Enabled = ($n -gt 0)
    $buttonDelete.Invalidate()
    $buttonRefresh.Enabled = $script:Connected
}

function Update-CleanGrid {
    if ($script:CleanMode -eq 'Backups') { Update-BackupGrid; return }
    $selectedKey = if ($gridClean.CurrentRow) { [string]$gridClean.CurrentRow.Tag } else { $null }
    $gridClean.Rows.Clear()
    $script:CleanRowByKey = @{}
    if ($script:CleanAnalysis) {
        foreach ($r in $script:CleanAnalysis.Rows) { $script:CleanRowByKey[$r.Key] = $r }
        $rows = @($script:CleanAnalysis.Rows | Where-Object { Test-FilterMatch $_ } |
            Sort-Object @{ Expression = { $FindingOrder[$_.Finding] } }, @{ Expression = { $_.Name } }, @{ Expression = { $_.Version }; Descending = $true })
        foreach ($r in $rows) {
            $i = $gridClean.Rows.Add($script:CleanPicked.Contains($r.Key), $r.Name, "v$($r.Version)", ($r.Status -replace '_', ' '),
                $r.Purpose, (Format-Size $r.Size), $r.Finding, $r.Key)
            $gridClean.Rows[$i].Tag = $r.Key
            if ($r.Protected) { $gridClean.Rows[$i].DefaultCellStyle.ForeColor = $Theme.Muted }
        }
        $hint = switch ($script:CleanFilter) {
            'Findings' { 'Nothing to clean up: every version is in use, kept or protected.' }
            default { 'No rows for this filter.' }
        }
        Set-GridHint $gridClean $hint
        $restore = $false
        if ($selectedKey) {
            foreach ($gr in $gridClean.Rows) {
                if ([string]$gr.Tag -eq $selectedKey) { $gr.Selected = $true; $gridClean.CurrentCell = $gr.Cells['Name']; $restore = $true; break }
            }
        }
        if (-not $restore -and $gridClean.RowCount) { $gridClean.ClearSelection() }
    }
    Update-CleanSummary
    Update-CleanButtons
    Show-CleanDetails
}

function Show-CleanDetails {
    if ($script:CleanMode -eq 'Backups') { Show-BackupDetails; return }
    $gr = $gridClean.CurrentRow
    $r = if ($gr -and $gr.Selected) { $script:CleanRowByKey[[string]$gr.Tag] } else { $null }
    if (-not $r) {
        $msg = if ($script:CleanAnalysis) { 'Select a row to see where it is used and why it was flagged.' } else { 'Connect to analyse the content.' }
        Set-CleanDetails @(@{ Text = $msg; Color = $Theme.Muted })
        return
    }
    $lines = [System.Collections.Generic.List[object]]::new()
    $lines.Add(@{ Text = "$($r.Name)  -  v$($r.Version)"; Font = $FontLabel })
    $lines.Add(@{ Text = '' })
    $lines.Add(@{ Text = "$($r.Finding.ToUpper()):  $($r.Reason)"; Color = (Get-FindingColor $r.Finding) })
    if ($r.Info) { $lines.Add(@{ Text = "Note:  $($r.Info)"; Color = $Theme.Warn }) }
    $lines.Add(@{ Text = '' })
    $lines.Add(@{ Text = "Status:  $($r.Status -replace '_', ' ')" })
    $lines.Add(@{ Text = "Purpose:  $($r.Purpose) ($($r.Type))" })
    $lines.Add(@{ Text = "Size:  $(Format-Size $r.Size)" })
    $lines.Add(@{ Text = "Created:  $(Format-UnixDate $r.Created)" })
    $lines.Add(@{ Text = "Versions of this item:  $($r.ItemVersionCount)" })
    if ($r.Description) { $lines.Add(@{ Text = "Description:  $($r.Description)" }) }
    if ($r.Command) { $lines.Add(@{ Text = "Command:  $($r.Command)" }) }
    if ($r.Path) { $lines.Add(@{ Text = "Path:  $($r.Path)"; Color = $Theme.Muted }) }
    if ($r.Hash) { $lines.Add(@{ Text = "Hash:  $($r.Hash)"; Color = $Theme.Muted }) }
    $lines.Add(@{ Text = '' })
    if ($r.UsedBy.Count) {
        $lines.Add(@{ Text = 'USED BY (this item)'; Color = $Theme.Muted; Font = $FontLabel })
        foreach ($u in $r.UsedBy) { $lines.Add(@{ Text = "-  $u" }) }
    }
    else {
        $lines.Add(@{ Text = 'USED BY:  nothing found'; Color = $Theme.Muted; Font = $FontLabel })
        $lines.Add(@{ Text = 'Not referenced by task sequences, boot images or step definitions. Content requested at runtime by a script or a list variable cannot be seen here.'; Color = $Theme.Muted })
    }
    Set-CleanDetails $lines.ToArray()
}

function Switch-CleanPick {
    param([int]$RowIndex)
    if ($script:Busy -or $RowIndex -lt 0 -or $RowIndex -ge $gridClean.RowCount) { return }
    $gr = $gridClean.Rows[$RowIndex]
    $r = $script:CleanRowByKey[[string]$gr.Tag]
    if (-not $r) { return }
    $set = $script:CleanPicked
    if ($script:CleanMode -eq 'Backups') { $set = $script:BackupPicked }
    if (-not $r.Deletable) {
        $why = switch ($r.Finding) {
            'Protected' { 'DeployR system content is protected.' }
            'In use' { 'this version is in use.' }
            default { "it is one of the newest $($script:KeepVersions) version(s), which are kept." }
        }
        Set-CleanStatus "Can't tick $($r.Name) v$($r.Version): $why" $Theme.Warn
        return
    }
    if ($set.Contains($r.Key)) { [void]$set.Remove($r.Key); $gr.Cells['Pick'].Value = $false }
    else { [void]$set.Add($r.Key); $gr.Cells['Pick'].Value = $true }
    $gridClean.InvalidateCell(0, $RowIndex)
    Update-CleanButtons
}


function Invoke-CleanAnalysis {
    if (-not $script:Connected) { return }
    Set-CleanStatus 'Reading content items, task sequences, boot images and step definitions...' $Theme.Accent
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $a = Get-CleanupAnalysis -KeepVersions $script:KeepVersions
        $script:CleanAnalysis = $a
        # Drop ticks that no longer qualify
        $valid = @{}
        foreach ($r in $a.Rows) { if ($r.Deletable) { $valid[$r.Key] = $true } }
        foreach ($k in @($script:CleanPicked)) { if (-not $valid.ContainsKey($k)) { [void]$script:CleanPicked.Remove($k) } }
        Update-CleanGrid
        # Keep the Import tab's "In DeployR" column in step with what DeployR now contains
        $script:DeployRItems = @($a.Items)
        $script:DeployRNames = @($a.Items | ForEach-Object { [string]$_.Name })
        Update-InDeployRColumn
        $labelConn.Text = "$Dot  Connected  -  $($a.ItemCount) content item(s) in DeployR"
        $find = @($a.Rows | Where-Object Deletable)
        Write-Log ("Analysed $($a.ItemCount) content item(s) against $($a.TaskSequenceVersions) task sequence version(s), " +
            "$($a.BootImages) boot image(s) and $($a.StepDefinitions) step definition(s).")
        if ($find.Count) {
            Set-CleanStatus "$($find.Count) version(s) could be cleaned up ($(Format-Size (($find | Measure-Object Size -Sum).Sum))). Tick the ones you want to delete." $Theme.Warn
        }
        else { Set-CleanStatus 'Nothing to clean up.' $Theme.Ok }
    }
    catch {
        $script:CleanAnalysis = $null
        $script:CleanPicked.Clear()
        Update-CleanGrid
        Set-GridHint $gridClean 'Analysis failed - see the activity log. Nothing can be deleted.'
        Set-CleanStatus "Analysis failed - nothing can be deleted: $($_.Exception.Message)" $Theme.Err -Log
    }
    finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
}


$gridClean.Add_SelectionChanged({ Show-CleanDetails })
$gridClean.Add_CellMouseClick({
    param($s, $e)
    if ($e.RowIndex -ge 0 -and $e.ColumnIndex -eq 0 -and $e.Button -eq 'Left') { Switch-CleanPick $e.RowIndex }
})
$gridClean.Add_CellDoubleClick({
    param($s, $e)
    if ($e.RowIndex -ge 0 -and $e.ColumnIndex -gt 0) { Switch-CleanPick $e.RowIndex }
})
$gridClean.Add_KeyDown({
    if ($_.KeyCode -eq 'Space' -and $gridClean.CurrentRow) { $_.SuppressKeyPress = $true; Switch-CleanPick $gridClean.CurrentRow.Index }
})


# ===========================================================================
# Backups mode: list what the backup folder can bring back, and restore it
# ===========================================================================
$script:BackupCatalog = $null
$script:BackupPicked = [System.Collections.Generic.HashSet[string]]::new()

function Read-JsonFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding utf8 | ConvertFrom-Json) } catch { return $null }
}

function Add-ManifestSourceFolder {
    # backup.json gets SourceFolders: where a source folder came from and where the delete moved it
    param([string]$Folder, [string]$Version, [string]$Original, [string]$Moved)
    $path = Join-Path $Folder 'backup.json'
    $m = Read-JsonFile $path
    if (-not $m) { return }
    $list = @($m.SourceFolders | Where-Object { $_ })
    $list += [pscustomobject][ordered]@{ Version = [string]$Version; Original = $Original; Moved = $Moved }
    $m | Add-Member -NotePropertyName SourceFolders -NotePropertyValue @($list) -Force
    $m | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $path -Encoding utf8
}

function Get-SourceMoves {
    <# Source folders the delete moved for one exported version: from backup.json, else from the delete log (same run). #>
    param($Manifest, [object[]]$LogRows, [string]$RunFolder, [string]$ItemId, [string]$Version)
    $moves = @($Manifest.SourceFolders | Where-Object { $_ -and [string]$_.Version -eq $Version } |
        ForEach-Object { [pscustomobject]@{ Original = [string]$_.Original; Moved = [string]$_.Moved } })
    if ($moves.Count) { return $moves }
    $prefix = $RunFolder.TrimEnd('\') + '\'
    return @($LogRows | Where-Object {
            $_.Action -eq 'Source folder moved' -and $_.ItemId -eq $ItemId -and [string]$_.Version -eq $Version -and
            ([string]$_.Backup).StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
        } | ForEach-Object { [pscustomobject]@{ Original = [string]$_.SourceFolder; Moved = [string]$_.Backup } })
}

function Restore-SourceFolder {
    <#
      Puts a moved source folder back where it came from. Only inside the current application source root,
      and only when nothing exists at that path now (never overwrites). Returns a short result text.
    #>
    param([string]$Original, [string]$Moved)
    if (-not (Test-Path -LiteralPath $Moved)) { throw "not in the backup any more ($Moved)" }
    if (-not $script:ValidRoot -or -not (Test-UnderRoot -Path $Original -Roots @($script:ValidRoot))) {
        throw "its original place is not inside the current source root - left in the backup ($Moved)"
    }
    if (Test-Path -LiteralPath $Original) { throw "a folder already exists at $Original - left in the backup" }
    $parent = Split-Path $Original -Parent
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
    if ([System.IO.Path]::GetPathRoot($Moved) -eq [System.IO.Path]::GetPathRoot($Original)) {
        Move-Item -LiteralPath $Moved -Destination $Original
    }
    else {
        # Different drives: copy, verify, then remove the copy in the backup
        Copy-Item -LiteralPath $Moved -Destination $Original -Recurse
        $src = @(Get-ChildItem -LiteralPath $Moved -Recurse -File -Force)
        $dst = @(Get-ChildItem -LiteralPath $Original -Recurse -File -Force)
        if ($src.Count -ne $dst.Count -or ($src | Measure-Object Length -Sum).Sum -ne ($dst | Measure-Object Length -Sum).Sum) {
            Remove-Item -LiteralPath $Original -Recurse -Force -ErrorAction SilentlyContinue
            throw 'the copy does not match - left in the backup'
        }
        Remove-Item -LiteralPath $Moved -Recurse -Force
    }
    # The run's "Source folders" folder goes when it is empty
    $holder = Split-Path $Moved -Parent
    if ((Split-Path $holder -Leaf) -eq 'Source folders' -and -not (Get-ChildItem -LiteralPath $holder -Force | Select-Object -First 1)) {
        Remove-Item -LiteralPath $holder -Force -ErrorAction SilentlyContinue
    }
}

function Get-RunFolderDate {
    # Run folder name -> date, or $null if it isn't a run folder. Current: dd.MM.yyyy-HH.mm.ss; earlier: yyyyMMdd-HHmmss
    param([string]$Name)
    $inv = [System.Globalization.CultureInfo]::InvariantCulture
    foreach ($fmt in 'dd.MM.yyyy-HH.mm.ss', 'yyyyMMdd-HHmmss') {
        $d = [datetime]::MinValue
        if ([datetime]::TryParseExact($Name, $fmt, $inv, [System.Globalization.DateTimeStyles]::None, [ref]$d)) { return $d }
    }
    return $null
}

function Get-BackupCatalog {
    <#
      Reads every AppFetchR export under <backup folder>\<dd.MM.yyyy-HH.mm.ss>\<name> (<id>)\ and compares it with DeployR.
      Run folders from earlier test builds (yyyyMMdd-HHmmss) are read too.
      Export layout (Export-DeployRContentItem): <id>.json + <id>\<versionNo>\<files>.
      Returns only versions that are NOT in DeployR now. A version exported in several runs is listed once (newest run).
    #>
    param([string]$Root)
    $stats = @{ Runs = 0; Exports = 0; Size = 0L; Present = 0; NoContent = 0; Unreadable = 0 }
    $rows = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-Path -LiteralPath $Root)) { return @{ Rows = @(); Stats = $stats } }

    $live = @{}
    foreach ($ci in @(Get-DeployRContentItem)) { $live[([string]$ci.id).ToLowerInvariant()] = $ci }
    $logRows = @()
    $logPath = Join-Path $Root 'AppFetchR-DeleteLog.csv'
    if (Test-Path -LiteralPath $logPath) { try { $logRows = @(Import-Csv -LiteralPath $logPath -Encoding utf8) } catch { } }

    $seen = @{}
    # Newest run first, by the date in the name (dd.MM.yyyy does not sort by name)
    $runs = @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            $when = Get-RunFolderDate $_.Name
            if ($when) { $_ | Add-Member -NotePropertyName RunDate -NotePropertyValue $when -PassThru -Force }
        } | Sort-Object RunDate -Descending)
    $stats.Runs = $runs.Count
    foreach ($run in $runs) {
        $itemDirs = @(Get-ChildItem -LiteralPath $run.FullName -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'Source folders' })
        foreach ($dir in $itemDirs) {
            $jsonFile = Get-ChildItem -LiteralPath $dir.FullName -File -Filter '*.json' -ErrorAction SilentlyContinue |
                Where-Object { $_.BaseName -match '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$' } | Select-Object -First 1
            if (-not $jsonFile) { continue }
            $ci = Read-JsonFile $jsonFile.FullName
            if (-not $ci -or -not $ci.id) { $stats.Unreadable++; continue }
            $stats.Exports++
            $manifest = Read-JsonFile (Join-Path $dir.FullName 'backup.json')
            $restored = @{}
            foreach ($x in @(Read-JsonFile (Join-Path $dir.FullName 'restored.json'))) { if ($x) { $restored[[string]$x.Version] = $x } }
            $id = [string]$ci.id
            $liveItem = $live[$id.ToLowerInvariant()]
            $liveVersions = @{}
            if ($liveItem) { foreach ($v in @($liveItem.versions)) { $liveVersions[[string]$v.versionNo] = $true } }
            $exportedAt = try { if ($manifest.ExportedAt) { [datetime]$manifest.ExportedAt } else { $run.RunDate } } catch { $run.RunDate }
            $deletedList = $null
            if ($manifest) { $deletedList = @($manifest.DeletedVersions | ForEach-Object { [string]$_.Version }) }

            foreach ($v in @($ci.versions)) {
                $no = [string]$v.versionNo
                $folder = Join-Path (Join-Path $dir.FullName $id) $no
                $files = @(if (Test-Path -LiteralPath $folder) { Get-ChildItem -LiteralPath $folder -Recurse -File -ErrorAction SilentlyContinue })
                $size = [long](($files | Measure-Object Length -Sum).Sum)
                $stats.Size += $size
                $key = "$($id.ToLowerInvariant())|$no"
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true
                if ($liveVersions.ContainsKey($no) -or $restored.ContainsKey($no)) { $stats.Present++; continue }
                if (-not $files.Count) { $stats.NoContent++; continue }
                $rows.Add([pscustomobject]@{
                    Key           = "$($run.Name)|$key"
                    Name          = [string]$ci.name
                    Version       = [int]$v.versionNo
                    Status        = [string]$v.status
                    Purpose       = [string]$ci.contentItemPurpose
                    Type          = [string]$ci.contentItemType
                    Size          = $size
                    FileCount     = $files.Count
                    Finding       = $(if ($liveItem) { 'Add version' } else { 'Restore item' })
                    Deletable     = $true            # = can be ticked
                    ItemId        = $id
                    ItemExists    = [bool]$liveItem
                    Run           = $run.Name
                    ItemFolder    = $dir.FullName
                    JsonPath      = $jsonFile.FullName
                    ContentFolder = $folder
                    ExportedAt    = $exportedAt
                    ExportedBy    = $(if ($manifest) { [string]$manifest.User } else { '' })
                    WasDeleted    = $(if ($null -eq $deletedList) { $null } else { $deletedList -contains $no })
                    Description   = [string]$v.description
                    Command       = [string]$v.installationCommandLine
                    VersionObject = $v
                    SourceMoves   = @(Get-SourceMoves -Manifest $manifest -LogRows $logRows -RunFolder $run.FullName -ItemId $id -Version $no)
                })
            }
        }
    }
    return @{ Rows = $rows.ToArray(); Stats = $stats }
}

function Update-BackupSummary {
    $c = $script:BackupCatalog
    if (-not $c) { $script:CleanStats = @{} }
    else {
        $rows = @($c.Rows)
        $restSize = [long](($rows | Measure-Object Size -Sum).Sum)
        $script:CleanStats = @{
            Runs       = @{ Text = "$($c.Stats.Runs)" }
            Exports    = @{ Text = "$($c.Stats.Exports) ($(Format-Size $c.Stats.Size))" }
            Present    = @{ Text = "$($c.Stats.Present) version$(if ($c.Stats.Present -ne 1) { 's' })"; Color = $Theme.Muted }
            Restorable = @{ Text = $(if ($rows.Count) { "$($rows.Count) version$(if ($rows.Count -ne 1) { 's' }) ($(Format-Size $restSize))" } else { 'nothing' })
                            Color = $(if ($rows.Count) { $Theme.Accent } else { $Theme.Muted }) }
        }
    }
    $summaryBox.Invalidate()
}

function Update-BackupGrid {
    $selectedKey = if ($gridClean.CurrentRow) { [string]$gridClean.CurrentRow.Tag } else { $null }
    $gridClean.Rows.Clear()
    $script:CleanRowByKey = @{}
    if ($script:BackupCatalog) {
        $rows = @($script:BackupCatalog.Rows | Sort-Object Name, @{ Expression = { $_.Version }; Descending = $true })
        foreach ($r in $rows) {
            $script:CleanRowByKey[$r.Key] = $r
            $i = $gridClean.Rows.Add($script:BackupPicked.Contains($r.Key), $r.Name, "v$($r.Version)", ($r.Status -replace '_', ' '),
                $r.Purpose, (Format-Size $r.Size), $r.Finding, $r.Key)
            $gridClean.Rows[$i].Tag = $r.Key
        }
        Set-GridHint $gridClean 'Nothing to restore: every exported version is in DeployR.'
        $found = $false
        if ($selectedKey) {
            foreach ($gr in $gridClean.Rows) {
                if ([string]$gr.Tag -eq $selectedKey) { $gr.Selected = $true; $gridClean.CurrentCell = $gr.Cells['Name']; $found = $true; break }
            }
        }
        if (-not $found -and $gridClean.RowCount) { $gridClean.ClearSelection() }
    }
    else { Set-GridHint $gridClean 'Connect to list what can be restored from the backup folder.' }
    Update-BackupSummary
    Update-CleanButtons
    Show-BackupDetails
}

function Show-BackupDetails {
    $gr = $gridClean.CurrentRow
    $r = if ($gr -and $gr.Selected) { $script:CleanRowByKey[[string]$gr.Tag] } else { $null }
    if (-not $r) {
        $msg = if ($script:BackupCatalog) { 'Select a row to see what a restore will do.' } else { 'Connect to list what can be restored.' }
        Set-CleanDetails @(@{ Text = $msg; Color = $Theme.Muted })
        return
    }
    $lines = [System.Collections.Generic.List[object]]::new()
    $lines.Add(@{ Text = "$($r.Name)  -  v$($r.Version)"; Font = $FontLabel })
    $lines.Add(@{ Text = '' })
    if ($r.ItemExists) {
        $lines.Add(@{ Text = "ADD VERSION:  the item is still in DeployR, so this version is added to it as a new version. DeployR gives it the next free number - it will not be v$($r.Version) again."; Color = $Theme.Accent })
    }
    else {
        $lines.Add(@{ Text = 'RESTORE ITEM:  the item is not in DeployR. It is imported again with its original ID and version number(s), so existing references to it work again.'; Color = $Theme.Accent })
    }
    if ($r.Type -eq 'Folder') {
        $c = if ($isAdmin) { $Theme.Muted } else { $Theme.Warn }
        $lines.Add(@{ Text = 'Folder item: the files are packed into a WIM again during the restore, which needs AppFetchR to run as administrator.'; Color = $c })
    }
    $lines.Add(@{ Text = '' })
    $lines.Add(@{ Text = "Status:  $($r.Status -replace '_', ' ')" })
    $lines.Add(@{ Text = "Purpose:  $($r.Purpose) ($($r.Type))" })
    $lines.Add(@{ Text = "Export:  $(Format-Size $r.Size), $($r.FileCount) file(s)" })
    $when = if ($r.ExportedAt) { $r.ExportedAt.ToString('yyyy-MM-dd HH:mm') } else { $r.Run }
    $who = if ($r.ExportedBy) { " by $($r.ExportedBy)" } else { '' }
    $lines.Add(@{ Text = "Exported:  $when$who" })
    $del = if ($null -eq $r.WasDeleted) { 'unknown (export made before backup.json existed)' } elseif ($r.WasDeleted) { 'yes' } else { 'no - it was kept then and removed from DeployR later' }
    $lines.Add(@{ Text = "Deleted by AppFetchR:  $del" })
    if ($r.Description) { $lines.Add(@{ Text = "Description:  $($r.Description)" }) }
    if ($r.Command) { $lines.Add(@{ Text = "Command:  $($r.Command)" }) }
    $lines.Add(@{ Text = "Folder:  $($r.ContentFolder)"; Color = $Theme.Muted })
    $lines.Add(@{ Text = '' })
    if ($r.SourceMoves.Count) {
        foreach ($m in $r.SourceMoves) {
            $lines.Add(@{ Text = "Source folder:  put back to $($m.Original) (if that place is free)" })
        }
    }
    else { $lines.Add(@{ Text = 'Source folder:  none was moved during the delete, so there is nothing to put back.'; Color = $Theme.Muted }) }
    Set-CleanDetails $lines.ToArray()
}

function Invoke-BackupScan {
    $script:BackupCatalog = $null
    $backup = Update-BackupField $textBackup.Text
    $labelBackupsInfo.Text = "BACKUPS IN   $($textBackup.Text)     -     only versions that are not in DeployR are listed"
    if (-not $backup.Ok) {
        Update-BackupGrid
        Set-GridHint $gridClean 'Set a valid backup folder in Edit setup.'
        Set-CleanStatus "Backup folder: $($backup.Message)" $Theme.Warn
        return
    }
    if (-not $script:Connected) {
        Update-BackupGrid
        Set-CleanStatus 'Enter the DeployR passcode and click Connect to list what can be restored.'
        return
    }
    Set-CleanStatus 'Reading the backup folder and comparing it with DeployR...' $Theme.Accent
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        $c = Get-BackupCatalog -Root $backup.Path
        $script:BackupCatalog = $c
        $valid = @{}
        foreach ($r in $c.Rows) { $valid[$r.Key] = $true }
        foreach ($k in @($script:BackupPicked)) { if (-not $valid.ContainsKey($k)) { [void]$script:BackupPicked.Remove($k) } }
        Update-BackupGrid
        $notes = @()
        if ($c.Stats.NoContent) { $notes += "$($c.Stats.NoContent) without content skipped" }
        if ($c.Stats.Unreadable) { $notes += "$($c.Stats.Unreadable) unreadable export(s) skipped" }
        $noteText = if ($notes.Count) { " ($($notes -join ', '))" } else { '' }
        if (-not $c.Stats.Exports) { Set-CleanStatus "No AppFetchR exports found in $($backup.Path)." $Theme.Muted }
        elseif ($c.Rows.Count) { Set-CleanStatus "$($c.Rows.Count) version(s) can be restored$noteText. Tick the ones you want back." $Theme.Accent }
        else { Set-CleanStatus "Nothing to restore: every exported version is in DeployR$noteText." $Theme.Ok }
    }
    catch {
        $script:BackupCatalog = $null
        $script:BackupPicked.Clear()
        Update-BackupGrid
        Set-CleanStatus "Reading the backups failed: $($_.Exception.Message)" $Theme.Err -Log
    }
    finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function Invoke-CleanRefresh {
    if ($script:CleanMode -eq 'Backups') { Invoke-BackupScan } else { Invoke-CleanAnalysis }
}

function Set-CleanMode {
    param([string]$Mode)
    if ($script:Busy -or $Mode -eq $script:CleanMode) { return }
    $script:CleanMode = $Mode
    $backups = ($Mode -eq 'Backups')
    foreach ($c in @($filterButtons + $keepButtons + @($labelKeep))) { $c.Visible = -not $backups }
    $labelBackupsInfo.Visible = $backups
    $buttonDelete.Tag.Danger = -not $backups
    $buttonDelete.Tag.Primary = $backups
    $buttonDelete.Invalidate()
    $script:CleanStats = @{}
    $gridClean.Rows.Clear()
    $labelBackupsInfo.Text = "BACKUPS IN   $($textBackup.Text)     -     only versions that are not in DeployR are listed"
    Update-CleanGrid
}

function Add-RestoreRecord {
    # restored.json in the export folder: versions added back under a new number are not offered again
    param([string]$Folder, [string]$Version, [string]$RestoredAs)
    $path = Join-Path $Folder 'restored.json'
    $list = @(Read-JsonFile $path | Where-Object { $_ })
    $list += [pscustomobject][ordered]@{ Version = $Version; RestoredAs = $RestoredAs; Time = (Get-Date).ToString('o'); User = "$env:USERDOMAIN\$env:USERNAME" }
    ConvertTo-Json -InputObject @($list) -Depth 5 | Set-Content -LiteralPath $path -Encoding utf8
}

function Get-LiveContentItem {
    # $null when DeployR has no item with this ID (or can't be asked - the import then fails safely, it never overwrites)
    param([string]$Id)
    try {
        $item = @(Get-DeployRContentItem -Id $Id -ErrorAction Stop) | Where-Object { [string]$_.id -eq $Id } | Select-Object -First 1
        return $item
    }
    catch { return $null }
}

function Restore-BackupItem {
    <# Item is not in DeployR: Import-DeployRContentItem with only the ticked versions (same ID and version numbers). #>
    param([object[]]$Rows)
    $first = $Rows[0]
    $wanted = @($Rows | ForEach-Object { [string]$_.Version })
    $ci = Read-JsonFile $first.JsonPath
    if (-not $ci) { throw "can't read $($first.JsonPath)" }
    $allVersions = @($ci.versions | ForEach-Object { [string]$_.versionNo })
    $folder = $first.ItemFolder
    $renamed = $null
    # DeployR's import uses -Path, which treats [ ] * ? as wildcards: work from a plain folder name if needed
    if ($folder -match '[\[\]\*\?]') {
        $plain = Join-Path (Split-Path $folder -Parent) "restore-$($first.ItemId)"
        Rename-Item -LiteralPath $folder -NewName (Split-Path $plain -Leaf)
        $renamed = $folder; $folder = $plain
    }
    $tmp = $null
    try {
        $source = Join-Path $folder (Split-Path $first.JsonPath -Leaf)
        if (@($allVersions | Where-Object { $wanted -notcontains $_ }).Count) {
            # Only some versions: a copy of the metadata next to the original, with just those versions
            $ci.versions = @($ci.versions | Where-Object { $wanted -contains [string]$_.versionNo })
            $tmp = Join-Path $folder "appfetchr-restore-$($first.ItemId).json"
            $ci | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath $tmp -Encoding utf8
            $source = $tmp
        }
        $null = Import-DeployRContentItem -SourceFile $source        # no -Force: never overwrites an existing item
    }
    finally {
        if ($tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        if ($renamed) { Rename-Item -LiteralPath $folder -NewName (Split-Path $renamed -Leaf) -ErrorAction SilentlyContinue }
    }
    $after = Get-LiveContentItem $first.ItemId
    if (-not $after) { throw 'the import finished, but DeployR does not list the item' }
    $missing = @($wanted | Where-Object { @($after.versions | ForEach-Object { [string]$_.versionNo }) -notcontains $_ })
    if ($missing.Count) { throw "the item is back, but version(s) $($missing -join ', ') are missing" }
}

function Restore-BackupVersion {
    <# Item still in DeployR: add a new version with the backed-up settings, then upload the backed-up files. Returns the new number. #>
    param($Row)
    $v = $Row.VersionObject
    $body = [ordered]@{
        contentItemId                = $Row.ItemId
        status                       = $v.status
        description                  = $v.description
        externalURL                  = $v.externalURL
        installationCommandLine      = $v.installationCommandLine
        installationWorkingDirectory = $v.installationWorkingDirectory
        installationSuccessCodes     = $v.installationSuccessCodes
        installationDependencies     = $v.installationDependencies
        driverManufacturer           = $v.driverManufacturer
        driverModel                  = $v.driverModel
        tags                         = @($v.tags)
    } | ConvertTo-Json -Depth 20
    $new = Add-DeployRContentItemVersion -ContentId $Row.ItemId -VersionDefinition $body
    $newNo = [string]$new.versionNo
    if (-not $newNo) { throw 'DeployR did not return the number of the new version' }
    $folder = $Row.ContentFolder
    $staged = $null
    try {
        if ($folder -match '[\[\]\*\?]') {
            # Update-DeployRContentItemContent uses -Path: upload from a copy with a plain name
            $staged = Join-Path ([System.IO.Path]::GetTempPath()) "AppFetchR-restore-$($Row.ItemId)-$($Row.Version)"
            if (Test-Path -LiteralPath $staged) { Remove-Item -LiteralPath $staged -Recurse -Force }
            Copy-Item -LiteralPath $folder -Destination $staged -Recurse
            $folder = $staged
        }
        $null = Update-DeployRContentItemContent -ContentId $Row.ItemId -ContentVersion $newNo -SourceFolder $folder
    }
    catch {
        $err = $_.Exception.Message
        # Don't leave an empty version behind: remove the one just created (looked up from DeployR, as the delete does)
        try {
            $empty = @((Get-LiveContentItem $Row.ItemId).versions) | Where-Object { [string]$_.versionNo -eq $newNo } | Select-Object -First 1
            if ($empty) { $null = Remove-DeployRMetadata -Type ContentItemVersion -Object $empty }
        }
        catch { $err += " (the empty version v$newNo could not be removed - delete it in DeployR)" }
        throw "upload failed: $err"
    }
    finally { if ($staged) { Remove-Item -LiteralPath $staged -Recurse -Force -ErrorAction SilentlyContinue } }
    return $newNo
}

function Invoke-SourceFolderRestore {
    # Runs after a version is back in DeployR; a problem here is a warning, the restore itself stays OK
    param($Row)
    foreach ($m in @($Row.SourceMoves)) {
        try {
            Restore-SourceFolder -Original $m.Original -Moved $m.Moved
            Write-Log "$($Row.Name) v$($Row.Version): source folder put back to $($m.Original)" -Level Success
            Write-DeleteLog -Action 'Source folder restored' -Name $Row.Name -ItemId $Row.ItemId -Version $Row.Version -SourceFolder $m.Original -Backup $m.Moved
        }
        catch {
            Write-Log "$($Row.Name) v$($Row.Version): source folder not put back: $($_.Exception.Message)" -Level Warn
            Write-DeleteLog -Action 'Source folder restored' -Name $Row.Name -ItemId $Row.ItemId -Version $Row.Version -SourceFolder $m.Original -Backup $m.Moved -Result "Skipped: $($_.Exception.Message)"
        }
    }
}

function Invoke-BackupRestore {
    if ($script:Busy -or $script:BackupPicked.Count -eq 0) { return }
    $backup = Update-BackupField $textBackup.Text
    if (-not $backup.Ok) {
        Set-SetupMode $true
        [void](Show-AppFetchRDialog -Title 'Backup folder' -Kind Warning -Message "Set a valid backup folder first.`r`n`r`n$($backup.Message)")
        $textBackup.Focus(); return
    }
    if (-not $script:Connected -and -not (Connect-AppFetchR)) { return }
    $need = 'Import-DeployRContentItem', 'Add-DeployRContentItemVersion', 'Update-DeployRContentItemContent', 'Remove-DeployRMetadata'
    $missing = @($need | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
    if ($missing.Count) {
        [void](Show-AppFetchRDialog -Title 'Restore not available' -Kind Error -Message "This DeployR.Utility module has no $($missing -join ', ').")
        return
    }
    $picked = @($script:BackupPicked | ForEach-Object { $script:CleanRowByKey[$_] } | Where-Object { $_ })
    if (-not $picked.Count) { return }
    if (-not $isAdmin -and @($picked | Where-Object { $_.Type -eq 'Folder' }).Count) {
        [void](Show-AppFetchRDialog -Title 'Administrator rights needed' -Kind Warning -Message (
            "Folder items are packed into a WIM (DISM) during the restore, and that needs administrator rights.`r`n`r`n" +
            "Start AppFetchR as administrator, or untick the folder items:`r`n" +
            (($picked | Where-Object { $_.Type -eq 'Folder' } | ForEach-Object { "  -  $($_.Name) v$($_.Version)" }) -join "`r`n")))
        return
    }

    $groups = @($picked | Group-Object { "$($_.ItemFolder)|$($_.ItemId)" })
    $lines = @(foreach ($g in ($groups | Select-Object -First 10)) {
        $r0 = $g.Group[0]
        $vers = ($g.Group | Sort-Object Version | ForEach-Object { "v$($_.Version)" }) -join ', '
        if ($r0.ItemExists) { "  -  $($r0.Name)  ($vers, added as new version$(if ($g.Count -gt 1) { 's' }))" }
        else { "  -  $($r0.Name)  (whole item with $vers, original ID)" }
    })
    if ($groups.Count -gt 10) { $lines += "  ...and $($groups.Count - 10) more (see the grid)" }
    $total = [long](($picked | Measure-Object Size -Sum).Sum)
    $answer = Show-AppFetchRDialog -Title "Restore $($picked.Count) version(s) to DeployR?" -Kind Question -Buttons YesNo -YesText 'Restore' -NoText 'Cancel' -Message (
        ($lines -join "`r`n") + "`r`n`r`nUpload: $(Format-Size $total).`r`n`r`n" +
        "Nothing in DeployR is overwritten or deleted. Items that are gone come back with their original ID and version numbers. " +
        "Versions of items that still exist are added as new versions with the next free number.`r`n" +
        "Source folders that the delete moved into the backup are put back to their original place, if nothing is there now.")
    if ($answer -ne 'Yes') { Set-CleanStatus 'Cancelled. Nothing was restored.' $Theme.Muted; return }

    $script:Busy = $true
    $controls = @($buttonConnect, $buttonSetup, $buttonRefresh, $buttonDelete, $backupBar) + $tabButtons
    foreach ($ctl in $controls) { $ctl.Enabled = $false }
    $script:DeleteLogPath = $null
    try {
        New-Item -ItemType Directory -Path $backup.Path -Force | Out-Null
        $script:DeleteLogPath = Join-Path $backup.Path 'AppFetchR-DeleteLog.csv'
    }
    catch { Write-Log "Log not available: $($_.Exception.Message)" -Level Warn }
    Show-CleanProgress $true
    Set-CleanProgress 0 $Theme.Accent
    $ok = 0; $failed = 0; $n = 0
    try {
        foreach ($g in $groups) {
            $n++
            Set-CleanProgress (($n - 1) / $groups.Count)
            $rows = @($g.Group | Sort-Object Version)
            $r0 = $rows[0]
            # Check again right before: the item may have been created or removed since the list was read
            $exists = [bool](Get-LiveContentItem $r0.ItemId)
            if (-not $exists) {
                Set-CleanStatus "[$n/$($groups.Count)] Importing $($r0.Name)..." $Theme.Accent
                try {
                    Restore-BackupItem -Rows $rows
                    foreach ($r in $rows) {
                        Write-Log "$($r.Name): v$($r.Version) restored (original ID $($r.ItemId))." -Level Success
                        Write-DeleteLog -Action 'Restore item' -Name $r.Name -ItemId $r.ItemId -Version $r.Version -Size $r.Size -Backup $r.ItemFolder -Result 'OK'
                        Invoke-SourceFolderRestore -Row $r
                        $ok++
                    }
                }
                catch {
                    $failed += $rows.Count
                    Write-Log "$($r0.Name): restore failed: $($_.Exception.Message)" -IsError
                    Write-DeleteLog -Action 'Restore item' -Name $r0.Name -ItemId $r0.ItemId -Version (($rows | ForEach-Object { $_.Version }) -join ', ') -Backup $r0.ItemFolder -Result "Failed: $($_.Exception.Message)"
                }
            }
            else {
                foreach ($r in $rows) {
                    Set-CleanStatus "[$n/$($groups.Count)] Adding $($r.Name) v$($r.Version) back..." $Theme.Accent
                    try {
                        $newNo = Restore-BackupVersion -Row $r
                        try { Add-RestoreRecord -Folder $r.ItemFolder -Version $r.Version -RestoredAs $newNo }
                        catch { Write-Log "$($r.Name): restored, but restored.json could not be written, so it may be offered again: $($_.Exception.Message)" -Level Warn }
                        Write-Log "$($r.Name): v$($r.Version) restored as v$newNo." -Level Success
                        Write-DeleteLog -Action 'Restore version' -Name $r.Name -ItemId $r.ItemId -Version $r.Version -Size $r.Size -Backup $r.ItemFolder -Result "OK, restored as v$newNo"
                        Invoke-SourceFolderRestore -Row $r
                        $ok++
                    }
                    catch {
                        $failed++
                        Write-Log "$($r.Name) v$($r.Version): restore failed: $($_.Exception.Message)" -IsError
                        Write-DeleteLog -Action 'Restore version' -Name $r.Name -ItemId $r.ItemId -Version $r.Version -Backup $r.ItemFolder -Result "Failed: $($_.Exception.Message)"
                    }
                }
            }
        }
        Set-CleanProgress 1 $(if ($failed) { $Theme.Warn } else { $Theme.Ok })
        $script:BackupPicked.Clear()
        Invoke-BackupScan
        if ($script:DeleteLogPath) { Write-Log "Log: $($script:DeleteLogPath)" }
        $color = if ($failed) { $Theme.Warn } else { $Theme.Ok }
        Set-CleanStatus "Finished: $ok version(s) restored, $failed failed." $color -Log
    }
    catch {
        Set-CleanStatus "Stopped with an error - check the activity log: $($_.Exception.Message)" $Theme.Err -Log
    }
    finally {
        $script:Busy = $false
        foreach ($ctl in $controls) { $ctl.Enabled = $true }
        Update-CleanButtons
    }
}

$buttonRefresh.Add_Click({ if (-not $script:Busy) { Invoke-CleanRefresh } })


# --- Delete: re-check, confirm, export each item, then delete ---
$buttonDelete.Add_Click({
    if ($script:CleanMode -eq 'Backups') { Invoke-BackupRestore; return }
    if ($script:Busy -or $script:CleanPicked.Count -eq 0) { return }
    $backup = Update-BackupField $textBackup.Text
    if (-not $backup.Ok) {
        Set-SetupMode $true
        [void](Show-AppFetchRDialog -Title 'Backup folder' -Kind Warning -Message "Every item is exported before it is deleted (unless you skip the backup), so set a valid backup folder first.`r`n`r`n$($backup.Message)")
        $textBackup.Focus(); return
    }
    if (-not $script:Connected -and -not (Connect-AppFetchR)) { return }
    # Source folders are only ever looked for inside the application source root
    $script:CleanRoots = @(if ($script:ValidRoot) { $script:ValidRoot })

    $script:Busy = $true
    $controls = @($buttonConnect, $buttonSetup, $buttonRefresh, $buttonDelete, $backupBar) + $keepButtons + $filterButtons + $tabButtons
    foreach ($ctl in $controls) { $ctl.Enabled = $false }
    try {
        # 1. Validate: read DeployR again and keep only ticks that still qualify
        Set-CleanStatus 'Checking the ticked versions against DeployR again...' $Theme.Accent -Log
        $fresh = Get-CleanupAnalysis -KeepVersions $script:KeepVersions
        $byKey = @{}
        foreach ($r in $fresh.Rows) { $byKey[$r.Key] = $r }
        $ok = [System.Collections.Generic.List[object]]::new()
        $dropped = [System.Collections.Generic.List[string]]::new()
        foreach ($k in @($script:CleanPicked)) {
            $r = $byKey[$k]
            if ($r -and $r.Deletable -and -not $r.Protected -and -not $r.InUse) { $ok.Add($r) } else { $dropped.Add($k) }
        }
        $script:CleanAnalysis = $fresh
        foreach ($k in $dropped) { [void]$script:CleanPicked.Remove($k) }
        Update-CleanGrid
        if ($dropped.Count) { Write-Log "$($dropped.Count) ticked version(s) no longer qualify (now in use, protected or gone) and were unticked." -Level Warn }
        if ($ok.Count -eq 0) { Set-CleanStatus 'Nothing left to delete after the check. Nothing was changed.' $Theme.Warn -Log; return }

        # 2. Plan: whole item when every version of it is ticked, otherwise single versions
        $plan = @(foreach ($grp in ($ok | Group-Object ItemId)) {
            $first = $grp.Group[0]
            [pscustomobject]@{
                ItemId     = $grp.Name
                Name       = $first.Name
                Whole      = ($grp.Count -eq $first.ItemVersionCount)
                Rows       = @($grp.Group | Sort-Object Version)
                Item       = $first.ItemObject
                Size       = [long](($grp.Group | Measure-Object Size -Sum).Sum)
                ExportSize = [long]((@($first.ItemObject.versions) | Measure-Object contentSize -Sum).Sum)
            }
        })
        # 2b. Source folders (only when source roots are set): find and verify them BEFORE anything is deleted,
        #     because DeployR can't list a version's files any more once it is gone
        $sourceCount = 0
        foreach ($r in $ok) {
            $r | Add-Member -NotePropertyName SourceFolder -NotePropertyValue $null -Force
            $r | Add-Member -NotePropertyName SourceFiles -NotePropertyValue @() -Force
            $r | Add-Member -NotePropertyName SourceReason -NotePropertyValue '' -Force
        }
        if ($script:CleanRoots.Count) {
            Set-CleanStatus 'Looking for matching source folders...' $Theme.Accent
            $okKeys = @{}
            foreach ($r in $ok) { $okKeys[$r.Key] = $true }
            # Folders named as "Source:" by versions that stay in DeployR are never touched
            $keptSources = @{}
            foreach ($r in $fresh.Rows) {
                if (-not $okKeys.ContainsKey($r.Key) -and $r.Description -match '(?i)Source:\s*(.+?)\s*$') {
                    $keptSources[$Matches[1].Trim().TrimEnd('\').ToLowerInvariant()] = "$($r.Name) v$($r.Version)"
                }
            }
            $claimed = @{}
            foreach ($r in $ok) {
                try {
                    $files = Get-VersionFileList -ItemId $r.ItemId -Version $r.Version
                    $src = Find-SourceFolder -Files $files -Roots $script:CleanRoots -Description $r.Description
                }
                catch { $files = @(); $src = @{ Path = $null; Reason = "file list not available: $($_.Exception.Message)" } }
                if ($src.Path) {
                    $k = $src.Path.TrimEnd('\').ToLowerInvariant()
                    if ($keptSources.ContainsKey($k)) { $src = @{ Path = $null; Reason = "also the source of $($keptSources[$k]) - left alone" } }
                    elseif ($claimed.ContainsKey($k)) { $src = @{ Path = $null; Reason = "same folder as $($claimed[$k]) - handled there" } }
                    else { $claimed[$k] = "$($r.Name) v$($r.Version)" }
                }
                $r.SourceFolder = $src.Path
                $r.SourceFiles = $files
                $r.SourceReason = $src.Reason
                if ($src.Path) { $sourceCount++ }
            }
        }

        $total = [long](($ok | Measure-Object Size -Sum).Sum)
        $listLines = [System.Collections.Generic.List[string]]::new()
        foreach ($p in ($plan | Select-Object -First 10)) {
            if ($p.Whole) { $listLines.Add("  -  $($p.Name)  (whole item, $(Format-Size $p.Size))") }
            else { $listLines.Add("  -  $($p.Name)  (version $(($p.Rows | ForEach-Object { $_.Version }) -join ', '), $(Format-Size $p.Size))") }
            if ($script:CleanRoots.Count) {
                foreach ($r in $p.Rows) {
                    $srcText = if ($r.SourceFolder) { $r.SourceFolder } else { "none ($($r.SourceReason))" }
                    $listLines.Add("        source v$($r.Version): $srcText")
                }
            }
        }
        if ($plan.Count -gt 10) { $listLines.Add("  ...and $($plan.Count - 10) more (see the grid)") }
        $runFolder = Join-Path $backup.Path ((Get-Date).ToString('dd.MM.yyyy-HH.mm.ss', [System.Globalization.CultureInfo]::InvariantCulture))
        $checks = @(@{ Text = 'Skip backup - delete without exporting first'; CheckedYesText = 'Delete without backup' })
        $sourceNote = ''
        if ($sourceCount) {
            $checks += @{ Text = "Also clean up $sourceCount matching source folder(s)" }
            $sourceNote = "Source folders (if ticked) are moved into the backup folder, or deleted permanently when the backup is skipped.`r`n"
        }
        $answer = Show-AppFetchRDialog -Title "Delete $($ok.Count) version(s) from DeployR?" -Kind Warning -Buttons YesNo `
            -YesText 'Export and delete' -NoText 'Cancel' -Checks $checks -Message (
            ($listLines -join "`r`n") + "`r`n`r`n" +
            "Total: $(Format-Size $total).`r`n" +
            "Each item is exported to $runFolder first. If its export fails, it is not deleted.`r`n" +
            $sourceNote +
            "`r`nDeleting cannot be undone in DeployR. Exported items can be brought back on the Restore tab; with Skip backup they can't.")
        $skipBackup = [bool]$script:DialogChecks[0]
        $cleanSources = ($sourceCount -gt 0) -and [bool]$script:DialogChecks[1]
        if ($answer -ne 'Yes') { Set-CleanStatus 'Cancelled. Nothing was deleted.' $Theme.Muted -Log; return }
        if ($skipBackup) { Write-Log 'Backup skipped at your request: items are deleted without an export and cannot be restored.' -Level Warn }
        # The delete log lives in the backup folder - also when the backup itself is skipped
        $script:DeleteLogPath = $null
        try {
            New-Item -ItemType Directory -Path $backup.Path -Force | Out-Null
            $script:DeleteLogPath = Join-Path $backup.Path 'AppFetchR-DeleteLog.csv'
        }
        catch { Write-Log "Delete log not available - the backup folder could not be created: $($_.Exception.Message)" -Level Warn }

        # 3. Export (unless skipped), verify, delete - one item at a time
        if (-not $skipBackup) { New-Item -ItemType Directory -Path $runFolder -Force | Out-Null }
        Show-CleanProgress $true
        Set-CleanProgress 0 $Theme.Accent
        $done = 0; $failed = 0; $n = 0
        foreach ($p in $plan) {
            $n++
            Set-CleanProgress (($n - 1) / $plan.Count)
            $dest = Join-Path $runFolder ("$(Get-SafeName $p.Name) ($($p.ItemId))")
            if (-not $skipBackup) { try {
                Set-CleanStatus "[$n/$($plan.Count)] Exporting $($p.Name)..." $Theme.Accent
                $free = Get-FreeSpace $runFolder
                $needed = [long]($p.ExportSize * 1.1) + 100MB
                if ($null -ne $free -and $free -lt $needed) { throw "not enough free space for the export ($(Format-Size $needed) needed, $(Format-Size $free) free)" }
                New-Item -ItemType Directory -Path $dest -Force | Out-Null
                $null = Export-DeployRContentItem -Id $p.ItemId -DestinationFolder $dest
                $files = @(Get-ChildItem -LiteralPath $dest -Recurse -File -ErrorAction SilentlyContinue)
                if ($files.Count -eq 0) { throw 'the export folder is empty' }
                Write-BackupManifest -Folder $dest -Plan $p
                Write-Log "$($p.Name): exported $($files.Count) file(s), $(Format-Size (($files | Measure-Object Length -Sum).Sum)), to $dest"
            }
            catch {
                $failed++
                Write-Log "$($p.Name): NOT deleted - export failed: $($_.Exception.Message)" -IsError
                Write-DeleteLog -Action 'Export' -Name $p.Name -ItemId $p.ItemId -Size $p.Size -Backup $dest -Result "Failed, not deleted: $($_.Exception.Message)"
                continue
            } }
            $backupText = if ($skipBackup) { 'Skipped' } else { $dest }
            try {
                Set-CleanStatus "[$n/$($plan.Count)] Deleting $($p.Name)..." $Theme.Accent
                if ($p.Whole) {
                    $null = Remove-DeployRMetadata -Type ContentItem -Object $p.Item
                    Write-Log "$($p.Name): content item deleted ($(Format-Size $p.Size))." -Level Success
                    Write-DeleteLog -Action 'Delete item' -Name $p.Name -ItemId $p.ItemId -Version (($p.Rows | ForEach-Object { $_.Version }) -join ', ') -Size $p.Size -Backup $backupText
                }
                else {
                    foreach ($r in $p.Rows) {
                        $null = Remove-DeployRMetadata -Type ContentItemVersion -Object $r.VersionObject
                        Write-Log "$($p.Name): version $($r.Version) deleted ($(Format-Size $r.Size))." -Level Success
                        Write-DeleteLog -Action 'Delete version' -Name $p.Name -ItemId $p.ItemId -Version $r.Version -Size $r.Size -Backup $backupText
                    }
                }
                $done++
                if ($cleanSources) {
                    foreach ($r in $p.Rows) {
                        if (-not $r.SourceFolder) { continue }
                        try {
                            # Check again right before touching it: the folder must still match exactly
                            if (-not (Test-FolderMatchesFiles -Folder $r.SourceFolder -Files $r.SourceFiles)) { throw 'its files changed since the check' }
                            $target = if ($skipBackup) { $null } else { Join-Path $runFolder 'Source folders' }
                            $moved = Remove-SourceFolder -Path $r.SourceFolder -Roots $script:CleanRoots -BackupFolder $target
                            if ($moved) {
                                Write-Log "$($p.Name) v$($r.Version): source folder moved to $moved" -Level Success
                                Write-DeleteLog -Action 'Source folder moved' -Name $p.Name -ItemId $p.ItemId -Version $r.Version -SourceFolder $r.SourceFolder -Backup $moved
                                try { Add-ManifestSourceFolder -Folder $dest -Version $r.Version -Original $r.SourceFolder -Moved $moved }
                                catch { Write-Log "$($p.Name) v$($r.Version): could not note the moved source folder in backup.json (the delete log has it): $($_.Exception.Message)" -Level Warn }
                            }
                            else {
                                Write-Log "$($p.Name) v$($r.Version): source folder deleted ($($r.SourceFolder))" -Level Success
                                Write-DeleteLog -Action 'Source folder deleted' -Name $p.Name -ItemId $p.ItemId -Version $r.Version -SourceFolder $r.SourceFolder -Backup 'Skipped'
                            }
                        }
                        catch {
                            Write-Log "$($p.Name) v$($r.Version): source folder left in place ($($r.SourceFolder)): $($_.Exception.Message)" -Level Warn
                            Write-DeleteLog -Action 'Source folder' -Name $p.Name -ItemId $p.ItemId -Version $r.Version -SourceFolder $r.SourceFolder -Result "Left in place: $($_.Exception.Message)"
                        }
                    }
                }
            }
            catch {
                $failed++
                $kept = if ($skipBackup) { '' } else { " The export stays in $dest." }
                Write-Log "$($p.Name): delete failed: $($_.Exception.Message).$kept" -IsError
                Write-DeleteLog -Action 'Delete' -Name $p.Name -ItemId $p.ItemId -Size $p.Size -Backup $backupText -Result "Failed: $($_.Exception.Message)"
            }
        }
        Set-CleanProgress 1 $(if ($failed) { $Theme.Warn } else { $Theme.Ok })
        $script:CleanPicked.Clear()
        Invoke-CleanAnalysis
        $color = if ($failed) { $Theme.Warn } else { $Theme.Ok }
        $where = if ($skipBackup) { 'No backup was made.' } else { "Exports: $runFolder" }
        if ($script:DeleteLogPath) { Write-Log "Delete log: $($script:DeleteLogPath)" }
        Set-CleanStatus "Finished: $done of $($plan.Count) item(s) cleaned up, $failed failed. $where" $color -Log
    }
    catch {
        Set-CleanStatus "Stopped with an error - check the activity log: $($_.Exception.Message)" $Theme.Err -Log
    }
    finally {
        $script:Busy = $false
        foreach ($ctl in $controls) { $ctl.Enabled = $true }
        Update-CleanButtons
    }
})


# ===========================================================================
# Tabs: Import | Clean up | Restore (in the header, between the title and the passcode)
# ===========================================================================
$importControls = @($labelSearch, $textSearch.Tag, $buttonSearch, $labelLang, $buttonLang, $labelArch, $archControl,
    $resultsBox, $detailsBox, $labelQueue, $queueBox, $labelStatus, $progressBar, $buttonRemove, $buttonRun)
$script:ImportVisible = @{}
$script:Tab = 'Import'
$tabButtons = @()
$tabX = 384
foreach ($t in 'Import', 'Clean up', 'Restore') {
    $tb = New-ThemedButton -Text $t -X $tabX -Y 36 -W 96
    $tb.Tag.Selected = ($t -eq 'Import')
    $tb.Add_Click({ Set-Tab $this.Text })
    $form.Controls.Add($tb)
    $tb.BringToFront()
    $tabButtons += $tb
    $tabX += 104
}

function Set-Tab {
    param([string]$Name)
    if ($script:Busy -or $Name -eq $script:Tab) { return }
    $fromImport = ($script:Tab -eq 'Import')
    $script:Tab = $Name
    foreach ($b in $tabButtons) { $b.Tag.Selected = ($b.Text -eq $Name); $b.Invalidate() }
    Set-SetupMode $script:SetupExpanded      # backup bar / row only on Clean up and Restore
    if ($Name -eq 'Import') {
        $cleanPanel.Visible = $false
        foreach ($c in $importControls) { $c.Visible = [bool]$script:ImportVisible[$c] }
    }
    else {
        # Remember what was visible (e.g. the import progress bar) so switching back restores it
        # Only when leaving Import: from Clean up to Restore they are already hidden, and saving that would blank Import
        if ($fromImport) { foreach ($c in $importControls) { $script:ImportVisible[$c] = $c.Visible; $c.Visible = $false } }
        # Clean up and Restore share one panel: the mode decides what the grid, details and buttons show
        Set-CleanMode $(if ($Name -eq 'Restore') { 'Backups' } else { 'Content' })
        $cleanPanel.Visible = $true
        $cleanPanel.BringToFront()
        if ($script:Connected) { Invoke-CleanRefresh }
        elseif ($Name -eq 'Restore') { Set-CleanStatus 'Enter the DeployR passcode and click Connect to list what can be restored.' }
        else { Set-CleanStatus 'Enter the DeployR passcode and click Connect to analyse the content.' }
    }
}

# ---------------------------------------------------------------------------
# Startup: restore + validate saved paths, auto-discover DeployR.Utility
# ---------------------------------------------------------------------------
$moduleCandidates = @($settings.DeployRModulePath, $DefaultDeployRModulePath) | Where-Object { $_ }
$moduleFound = $false
foreach ($candidate in $moduleCandidates) {
    if (Test-Path -LiteralPath (Get-CleanPath $candidate)) {
        if (Update-ModuleField $candidate) { $moduleFound = $true; break }
    }
}
if (-not $moduleFound) {
    $searchRoot = Join-Path $env:ProgramFiles '2Pint Software'
    $hit = if (Test-Path -LiteralPath $searchRoot) {
        Get-ChildItem -LiteralPath $searchRoot -Recurse -Depth 6 -File -Filter 'DeployR.Utility.psd1' -ErrorAction SilentlyContinue | Select-Object -First 1
    }
    if ($hit -and (Update-ModuleField $hit.DirectoryName)) {
        Write-Log "DeployR.Utility found automatically: $($hit.DirectoryName)"
    }
    elseif (-not $moduleFound) {
        $textModule.Text = Get-CleanPath ($moduleCandidates | Select-Object -First 1)
        Set-FieldState -Box $textModule -StatusLabel $labelModuleStatus -Ok $false `
            -Message 'DeployR.Utility not found automatically. Click Browse and select its folder (installed with the DeployR client).'
    }
}

$rootStart = if ($settings.SourceRoot) { $settings.SourceRoot } else { $DefaultSourceRoot }
[void](Update-RootField $rootStart)

$backupStart = if ($settings.BackupFolder) { $settings.BackupFolder } else { $DefaultBackupFolder }
[void](Update-BackupField $backupStart)
Update-CleanGrid

# Collapse the setup when both paths are valid; otherwise open it so the user can fix them
Set-SetupMode (-not ($script:ValidModulePath -and $script:ValidRoot))
Update-ActionButtons

[void]$form.ShowDialog()
