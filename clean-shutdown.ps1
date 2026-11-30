<#
.SYNOPSIS
    Closes every open app, then does a full shutdown or restart so Windows comes back from cold.

.DESCRIPTION
    A Start menu shutdown is often not a real shutdown. With Fast Startup on (the default on most
    PCs), Windows hibernates the kernel to disk and loads it back at power-on, and apps that
    registered for restart can reopen at sign-in. This script gets round both.

    A small panel in the bottom right corner lists every app it will close and counts down
    (-Countdown). Then every app window is asked to close, the same as clicking its X, so apps
    save their own state on the way out. OneDrive and Steam get their own exit commands.

    Anything still open after -Grace seconds is probably asking to save. Click it in the list to
    bring it forward. Whatever is left -SaveWait seconds later is force-closed, unless you press
    Wait for me, in which case the shutdown waits until you have dealt with them.

    The end is shutdown.exe /f /t 0 without /hybrid or /g: Fast Startup skipped, stragglers
    force-closed, nothing relaunched at sign-in. RAM loses power at a full shutdown, so there is
    nothing left in memory to purge.

    One copy runs at a time: starting it again brings the open panel forward. If Windows starts
    shutting down some other way, the panel quits rather than hold it up. Every run writes
    %LOCALAPPDATA%\clean-shutdown\last-run.log.

.EXAMPLE
    clean-shutdown.ps1
    Panel, close everything, full shutdown.

.EXAMPLE
    clean-shutdown.ps1 -Restart -SaveWait 0
    Full restart, and never force-close anything that is asking to save.

.EXAMPLE
    clean-shutdown.ps1 -DryRun
    Lists what would be closed in the console and stops there.

.EXAMPLE
    clean-shutdown.ps1 -Only notepad -NoShutdown
    Test run: closes Notepad windows only and stops short of shutting down.
#>
[CmdletBinding()]
param(
    [switch]$Restart,

    # Seconds to look at the list before anything is closed
    [ValidateRange(1, 600)]
    [int]$Countdown = 15,

    # Seconds apps get to close themselves before what is left is treated as a save prompt
    [ValidateRange(1, 300)]
    [int]$Grace = 15,

    # Seconds to answer save prompts before they are force-closed. 0 waits for you, however long.
    [ValidateRange(0, 3600)]
    [int]$SaveWait = 60,

    # List what would close in the console, touch nothing
    [switch]$DryRun,

    # Do everything except the shutdown itself
    [switch]$NoShutdown,

    # Only touch these processes, by name. For testing.
    [string[]]$Only
)

$Version = '1.1.4'
$ErrorActionPreference = 'Stop'
$action = if ($Restart) { 'restart' } else { 'shutdown' }
$Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
$logFile = Join-Path $env:LOCALAPPDATA 'clean-shutdown\last-run.log'
# What the panel shows: shorter, pastes straight into Explorer, and keeps the username off screen
$logShown = '%LOCALAPPDATA%\clean-shutdown\last-run.log'

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

if (-not ('CleanShutdown.Native' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace CleanShutdown {
    public class AppWindow {
        public IntPtr Handle;
        public int ProcessId;
        public string Title;
        public string ClassName;
    }

    public static class Native {
        delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential)]
        struct FLASHWINFO { public uint cbSize; public IntPtr hwnd; public uint dwFlags; public uint uCount; public uint dwTimeout; }

        [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hWnd, uint cmd);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int max);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hWnd, StringBuilder text, int max);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hWnd);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hWnd, int cmd);
        [DllImport("user32.dll")] static extern IntPtr GetLastActivePopup(IntPtr hWnd);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hWnd);
        [DllImport("user32.dll")] static extern bool FlashWindowEx(ref FLASHWINFO info);
        [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int pid);
        [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hWnd, int attribute, out int value, int size);
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hWnd, int attribute, ref int value, int size);
        [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] static extern int SetWindowTheme(IntPtr hWnd, string app, string idList);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
        [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
        [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern uint ExtractIconEx(string file, int index, out IntPtr large, IntPtr small, uint count);

        const uint GW_OWNER = 4;
        const int DWMWA_CLOAKED = 14;
        const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
        public const uint WM_CLOSE = 0x0010;

        static string Text(IntPtr hWnd) { var sb = new StringBuilder(512); GetWindowText(hWnd, sb, sb.Capacity); return sb.ToString(); }
        static string Class(IntPtr hWnd) { var sb = new StringBuilder(256); GetClassName(hWnd, sb, sb.Capacity); return sb.ToString(); }

        // Visible, unowned, uncloaked windows with a title: near enough what Alt+Tab shows.
        public static List<AppWindow> AppWindows() {
            var found = new List<AppWindow>();
            EnumWindows(delegate (IntPtr hWnd, IntPtr lParam) {
                if (!IsWindowVisible(hWnd) || GetWindow(hWnd, GW_OWNER) != IntPtr.Zero) return true;
                int cloaked;
                if (DwmGetWindowAttribute(hWnd, DWMWA_CLOAKED, out cloaked, sizeof(int)) == 0 && cloaked != 0) return true;
                string title = Text(hWnd);
                if (title.Length == 0) return true;
                uint pid;
                GetWindowThreadProcessId(hWnd, out pid);
                found.Add(new AppWindow { Handle = hWnd, ProcessId = (int)pid, Title = title, ClassName = Class(hWnd) });
                return true;
            }, IntPtr.Zero);
            return found;
        }

        // The panel of a copy that is already running
        public static IntPtr FindPanel() {
            IntPtr hit = IntPtr.Zero;
            EnumWindows(delegate (IntPtr hWnd, IntPtr lParam) {
                string t = Text(hWnd);
                if ((t == "Clean Shutdown" || t == "Clean Restart") && Class(hWnd).StartsWith("WindowsForms10.")) { hit = hWnd; return false; }
                return true;
            }, IntPtr.Zero);
            return hit;
        }

        // Restores the window and brings forward whatever it is showing, usually a save prompt
        public static void BringForward(IntPtr hWnd) {
            if (IsIconic(hWnd)) ShowWindow(hWnd, 9);
            IntPtr popup = GetLastActivePopup(hWnd);
            SetForegroundWindow(popup != IntPtr.Zero && IsWindowVisible(popup) ? popup : hWnd);
        }

        // Taskbar button flashes orange until the window is brought forward
        public static void Flash(IntPtr hWnd) {
            var info = new FLASHWINFO { hwnd = hWnd, dwFlags = 2 | 12 };
            info.cbSize = (uint)Marshal.SizeOf(info);
            FlashWindowEx(ref info);
        }

        // Lets apps that pop a save prompt take the foreground instead of hiding behind
        public static void LetOthersTakeFocus() { AllowSetForegroundWindow(-1); }

        public static void DarkTitleBar(IntPtr hWnd) { int on = 1; DwmSetWindowAttribute(hWnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref on, sizeof(int)); }
        public static void DarkControl(IntPtr hWnd) { SetWindowTheme(hWnd, "DarkMode_Explorer", null); }
    }
}
'@
}

# ---------------------------------------------------------------------------------------------
# Helpers

function Write-Log([string]$Message) {
    if ($DryRun) { return }
    try { Add-Content -LiteralPath $logFile -Value ('{0:HH:mm:ss} {1}' -f (Get-Date), $Message) -Encoding UTF8 } catch { }
}

function Show-Error($Problem) {
    Write-Log "ERROR: $Problem"
    if ($DryRun) { Write-Host "clean-shutdown stopped: $Problem" -ForegroundColor Red; return }
    [void][System.Windows.Forms.MessageBox]::Show("clean-shutdown stopped:`n`n$Problem`n`nLog: $logShown", 'Clean Shutdown', 'OK', 'Error')
}

trap { Show-Error $_; exit 1 }

function Test-Target($Window, [string]$Name) {
    if ($Window.Handle -eq $console) { return $false }
    if ($Only.Count -and $Only -notcontains $Name) { return $false }
    # Explorer is also the desktop and taskbar: only its folder windows are app windows
    if ($Name -eq 'explorer') { return $Window.ClassName -eq 'CabinetWClass' }
    -not $spare.ContainsKey($Window.ProcessId)
}

$labels = @{}
function Get-AppLabel([int]$Id, [string]$Name) {
    if (-not $labels.ContainsKey($Id)) {
        $description = $null
        try { $description = (Get-Process -Id $Id -ErrorAction Stop).Description } catch { }
        $labels[$Id] = if ($description) { $description } elseif ($Name) { $Name } else { "PID $Id" }
    }
    $labels[$Id]
}

# Tray apps with their own clean exit. The rest of the tray is left to shutdown.exe.
$trayExits = [ordered]@{ OneDrive = '/shutdown'; steam = '-shutdown' }

function Update-Targets {
    $procs = @{}
    Get-Process | ForEach-Object { $procs[$_.Id] = $_.ProcessName }
    $script:targets = @(foreach ($w in [CleanShutdown.Native]::AppWindows()) {
        $name = $procs[$w.ProcessId]
        if (-not (Test-Target $w $name)) { continue }
        [pscustomobject]@{ Handle = $w.Handle; ProcessId = $w.ProcessId; ProcessName = $name; App = (Get-AppLabel $w.ProcessId $name); Title = $w.Title }
    })
    $script:tray = @(foreach ($name in $trayExits.Keys) {
        if ($Only.Count -and $Only -notcontains $name) { continue }
        $p = Get-Process $name -ErrorAction SilentlyContinue | Where-Object Path | Select-Object -First 1
        if ($p) { [pscustomobject]@{ Name = $name; ProcessId = $p.Id; Path = $p.Path; Args = $trayExits[$name] } }
    })
}

# This process, and whatever launched it, must stay open until the end
$spare = @{}
$proc = Get-CimInstance Win32_Process -Filter "ProcessId = $PID"
while ($proc -and -not $spare.ContainsKey([int]$proc.ProcessId)) {
    $spare[[int]$proc.ProcessId] = $true
    $parent = Get-CimInstance Win32_Process -Filter "ProcessId = $($proc.ParentProcessId)"
    # A dead parent's PID can be reused by a younger process, which is not our parent
    if ($parent -and $parent.CreationDate -gt $proc.CreationDate) { break }
    $proc = $parent
}
$console = [CleanShutdown.Native]::GetConsoleWindow()

# ---------------------------------------------------------------------------------------------
# Dry run: console only

if ($DryRun) {
    Update-Targets
    Write-Host "clean-shutdown $Version, dry run" -ForegroundColor Cyan
    Write-Host 'Would close:'
    foreach ($w in $targets) { Write-Host ('  {0,-24} {1}' -f $w.App, $w.Title) }
    foreach ($t in $tray) { Write-Host ('  {0,-24} tray app, exits with {1}' -f $t.Name, $t.Args) }
    if (-not ($targets.Count + $tray.Count)) { Write-Host '  nothing open' }
    Write-Host "Then a full $action. Nothing touched."
    return
}

# ---------------------------------------------------------------------------------------------
# One copy at a time. A second double-click used to start a second run, which closed the first
# run's window as if it were any other app.

$firstCopy = $false
$mutex = [System.Threading.Mutex]::new($true, 'Local\CleanShutdown', [ref]$firstCopy)
if (-not $firstCopy) {
    $panel = [CleanShutdown.Native]::FindPanel()
    if ($panel -ne [IntPtr]::Zero) { [CleanShutdown.Native]::BringForward($panel) }
    return
}

[void](New-Item -ItemType Directory -Force -Path (Split-Path $logFile))
Set-Content -LiteralPath $logFile -Encoding UTF8 -Value ("clean-shutdown {0} {1}, started {2:yyyy-MM-dd HH:mm:ss}" -f $Version, $action, (Get-Date))
Write-Log "Countdown=$Countdown Grace=$Grace SaveWait=$SaveWait NoShutdown=$NoShutdown Only=$($Only -join ',')"

# ---------------------------------------------------------------------------------------------
# Panel

[void][CleanShutdown.Native]::SetProcessDPIAware()
[System.Windows.Forms.Application]::EnableVisualStyles()
$screenDc = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$scale = $screenDc.DpiX / 96
$screenDc.Dispose()
function Px([double]$Size) { [int][Math]::Round($Size * $scale) }

function Color([string]$Hex) { [System.Drawing.ColorTranslator]::FromHtml($Hex) }
$bg = Color '#1C1C1E'
$surface = Color '#26262A'
$surfaceHover = Color '#303035'
$fg = Color '#E9E9EB'
$muted = Color '#A1A1A6'
$border = Color '#3A3A3F'
$accent = Color '#F56400'
$accentHover = Color '#FF7A1F'
$warn = Color '#F0A13A'

$panelTitle = if ($Restart) { 'Clean Restart' } else { 'Clean Shutdown' }
$verb = if ($Restart) { 'Restart' } else { 'Shut down' }

$form = New-Object System.Windows.Forms.Form
$form.Text = $panelTitle
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.StartPosition = 'Manual'
$form.TopMost = $true
$form.KeyPreview = $true
$form.BackColor = $bg
$form.ForeColor = $fg
$form.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$form.ClientSize = New-Object System.Drawing.Size((Px 500), (Px 380))
$workArea = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$form.Location = New-Object System.Drawing.Point(($workArea.Right - $form.Width - (Px 16)), ($workArea.Bottom - $form.Height - (Px 16)))
$hIcon = [IntPtr]::Zero
$iconIndex = if ($Restart) { 238 } else { 27 }
if ([CleanShutdown.Native]::ExtractIconEx("$env:SystemRoot\System32\shell32.dll", $iconIndex, [ref]$hIcon, [IntPtr]::Zero, 1) -and $hIcon -ne [IntPtr]::Zero) {
    $form.Icon = [System.Drawing.Icon]::FromHandle($hIcon)
}

$layout = New-Object System.Windows.Forms.TableLayoutPanel
$layout.Dock = 'Fill'
$layout.Padding = New-Object System.Windows.Forms.Padding((Px 16), (Px 12), (Px 16), (Px 14))
$layout.ColumnCount = 1
$layout.RowCount = 4
[void]$layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', (Px 62))))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))

$headline = New-Object System.Windows.Forms.Label
$headline.AutoSize = $true
$headline.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 14)
$headline.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, (Px 4))

$detail = New-Object System.Windows.Forms.Label
$detail.Dock = 'Fill'
$detail.ForeColor = $muted
$detail.Margin = New-Object System.Windows.Forms.Padding(0)

$list = New-Object System.Windows.Forms.ListView
$list.View = 'Details'
$list.HeaderStyle = 'None'
$list.FullRowSelect = $true
$list.MultiSelect = $false
$list.BorderStyle = 'None'
$list.BackColor = $surface
$list.ForeColor = $fg
$list.Dock = 'Fill'
$list.Margin = New-Object System.Windows.Forms.Padding(0, (Px 6), 0, (Px 14))
[void]$list.Columns.Add('App', (Px 150))
[void]$list.Columns.Add('Window', (Px 300))

$buttons = New-Object System.Windows.Forms.FlowLayoutPanel
$buttons.FlowDirection = 'RightToLeft'
$buttons.WrapContents = $false
$buttons.AutoSize = $true
$buttons.Dock = 'Fill'
$buttons.Margin = New-Object System.Windows.Forms.Padding(0)

function New-Button([string]$Text) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.AutoSize = $true
    $b.MinimumSize = New-Object System.Drawing.Size((Px 96), (Px 34))
    $b.Padding = New-Object System.Windows.Forms.Padding((Px 10), 0, (Px 10), 0)
    $b.Margin = New-Object System.Windows.Forms.Padding((Px 8), 0, 0, 0)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.UseVisualStyleBackColor = $false
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b
}

function Set-Style($Button, [bool]$Primary) {
    if ($Primary) {
        $Button.BackColor = $accent
        $Button.ForeColor = [System.Drawing.Color]::White
        $Button.FlatAppearance.BorderColor = $accent
        $Button.FlatAppearance.MouseOverBackColor = $accentHover
    } else {
        $Button.BackColor = $surface
        $Button.ForeColor = $fg
        $Button.FlatAppearance.BorderColor = $border
        $Button.FlatAppearance.MouseOverBackColor = $surfaceHover
    }
}

$goBtn = New-Button "$verb now"
$waitBtn = New-Button 'Wait for me'
$cancelBtn = New-Button 'Cancel'
Set-Style $cancelBtn $false
$buttons.Controls.AddRange(@($goBtn, $waitBtn, $cancelBtn))

$layout.Controls.Add($headline, 0, 0)
$layout.Controls.Add($detail, 0, 1)
$layout.Controls.Add($list, 0, 2)
$layout.Controls.Add($buttons, 0, 3)
$form.Controls.Add($layout)

# ---------------------------------------------------------------------------------------------
# What the panel is doing: confirm -> closing -> waiting -> done

$phase = 'confirm'
$deadline = (Get-Date).AddSeconds($Countdown)
$paused = $false
$closedPids = @{}
$trayPids = @()
$openCount = 0
$shown = $null
$closeAt = $null

function Set-Text($Label, [string]$Text) { if ($Label.Text -ne $Text) { $Label.Text = $Text } }

function Get-SecondsLeft { [Math]::Max(0, [int][Math]::Ceiling(($script:deadline - (Get-Date)).TotalSeconds)) }

function Show-Rows($Rows) {
    $Rows = @($Rows)
    $signature = ($Rows | ForEach-Object { '{0}' -f $_.Handle }) -join ','
    if ($signature -eq $script:shown) { return }
    $script:shown = $signature
    $list.BeginUpdate()
    $list.Items.Clear()
    foreach ($r in $Rows) {
        $item = [System.Windows.Forms.ListViewItem]::new([string]$r.App)
        [void]$item.SubItems.Add([string]$r.Title)
        $item.Tag = $r.Handle
        [void]$list.Items.Add($item)
    }
    if (-not $Rows.Count) {
        $item = [System.Windows.Forms.ListViewItem]::new('Nothing open')
        $item.ForeColor = $muted
        [void]$list.Items.Add($item)
    }
    $list.EndUpdate()
}

function Show-Targets {
    Show-Rows (@($script:targets) + @($script:tray | ForEach-Object {
        [pscustomobject]@{ Handle = $null; App = $_.Name; Title = "tray app, exits with $($_.Args)" }
    }))
}

# Windows still showing from the apps that were asked to close. Re-read every time, so an app
# that answers with a brand new window (an unowned save prompt) still counts as open.
function Get-StillOpen {
    @([CleanShutdown.Native]::AppWindows() | Where-Object {
        $name = $script:closedPids[$_.ProcessId]
        $name -and ($name -ne 'explorer' -or $_.ClassName -eq 'CabinetWClass')
    } | ForEach-Object {
        [pscustomobject]@{ Handle = $_.Handle; ProcessId = $_.ProcessId; App = (Get-AppLabel $_.ProcessId $script:closedPids[$_.ProcessId]); Title = $_.Title }
    })
}

function Set-Buttons([string]$Mode) {
    switch ($Mode) {
        'confirm' {
            $goBtn.Text = "$verb now"
            Set-Style $goBtn $true
            $waitBtn.Visible = $false
            $form.AcceptButton = $goBtn
            $form.ActiveControl = $goBtn
        }
        'closing' {
            # Enter no longer does anything: the only forward move left loses unsaved work
            $form.AcceptButton = $null
            $goBtn.Text = "$verb anyway"
            Set-Style $goBtn $false
            $waitBtn.Visible = $SaveWait -gt 0
            Set-Style $waitBtn $true
            $form.ActiveControl = $cancelBtn
        }
        'done' {
            $goBtn.Visible = $false
            $waitBtn.Visible = $false
            $cancelBtn.Text = 'Close'
        }
    }
}

function Update-Text {
    $n = $script:openCount
    switch ($script:phase) {
        'confirm' {
            Set-Text $headline "Full $action in $(Get-SecondsLeft) s"
        }
        'closing' {
            Set-Text $headline $(if ($n) { "Closing apps, $n still open" } else { 'Waiting for tray apps to exit' })
        }
        'waiting' {
            if ($script:paused -or -not $SaveWait) {
                $headline.ForeColor = $fg
                Set-Text $headline 'Waiting for you'
                Set-Text $detail "$n still open. Save or close them and the $action carries on by itself."
            } else {
                $headline.ForeColor = $warn
                Set-Text $headline "Force-closing in $(Get-SecondsLeft) s"
                Set-Text $detail "$n still open, probably asking to save. Click one to bring it forward. Whatever is left then gets force-closed, unsaved changes and all."
            }
        }
    }
}

function Start-Closing {
    Update-Targets
    Show-Targets
    $script:phase = 'closing'
    $script:closingStarted = Get-Date
    $script:graceEnds = $script:closingStarted.AddSeconds($Grace)
    Set-Buttons 'closing'
    Set-Text $detail 'Asked everything to close, as if you clicked its X. If something asks to save, click it here to bring it forward.'
    Write-Log "Closing $($script:targets.Count) window(s) and $($script:tray.Count) tray app(s):"
    [CleanShutdown.Native]::LetOthersTakeFocus()
    foreach ($w in $script:targets) {
        $script:closedPids[$w.ProcessId] = $w.ProcessName
        $sent = [CleanShutdown.Native]::PostMessage($w.Handle, [CleanShutdown.Native]::WM_CLOSE, [IntPtr]::Zero, [IntPtr]::Zero)
        $note = if ($sent) { '' } else { '  (refused, probably running as admin: shutdown.exe will close it)' }
        Write-Log ('  {0} [{1}] {2}{3}' -f $w.App, $w.ProcessId, $w.Title, $note)
    }
    foreach ($t in $script:tray) {
        try {
            Start-Process -FilePath $t.Path -ArgumentList $t.Args
            $script:trayPids += $t.ProcessId
            Write-Log "  $($t.Name) $($t.Args)"
        } catch { Write-Log "  $($t.Name) $($t.Args) failed: $_" }
    }
    Update-Text
}

function Enter-Waiting($Open) {
    $script:phase = 'waiting'
    $script:deadline = (Get-Date).AddSeconds($SaveWait)
    Write-Log "Grace over, $($Open.Count) still open:"
    foreach ($w in $Open) {
        Write-Log ('  {0} [{1}] {2}' -f $w.App, $w.ProcessId, $w.Title)
        [CleanShutdown.Native]::Flash($w.Handle)
    }
    [CleanShutdown.Native]::BringForward($Open[0].Handle)
    Update-Text
}

function Finish([string]$Why) {
    $leftOpen = @()
    if ($script:phase -eq 'closing' -or $script:phase -eq 'waiting') { $leftOpen = @(Get-StillOpen) }
    $script:phase = 'done'
    Write-Log "Finish: $Why"
    foreach ($w in $leftOpen) { Write-Log ('  left for shutdown.exe to force-close: {0} [{1}] {2}' -f $w.App, $w.ProcessId, $w.Title) }
    Set-Buttons 'done'
    $headline.ForeColor = $fg

    if ($NoShutdown) {
        Set-Text $headline "Test run: would $($verb.ToLower()) now"
        Set-Text $detail "-NoShutdown is set, so nothing was shut down. This closes in 10 s.`nLog: $logShown"
        $script:closeAt = (Get-Date).AddSeconds(10)
        Write-Log 'NoShutdown: shutdown.exe skipped'
        return
    }

    $timer.Stop()
    Set-Text $headline $(if ($Restart) { 'Restarting' } else { 'Shutting down' })
    $form.Refresh()
    $flag = if ($Restart) { '/r' } else { '/s' }
    Write-Log "Running shutdown.exe $flag /f /t 0"
    & "$env:SystemRoot\System32\shutdown.exe" $flag /f /t 0
    if ($LASTEXITCODE) { throw "shutdown.exe exited with code $LASTEXITCODE" }
    Write-Log 'shutdown.exe accepted it, panel exiting'
    $form.Close()
}

function Step {
    $now = Get-Date
    switch ($script:phase) {
        'confirm' {
            if ($now -ge $script:deadline) { Start-Closing } else { Update-Text }
        }
        'closing' {
            $open = @(Get-StillOpen)
            Show-Rows $open
            $script:openCount = $open.Count
            # OneDrive and Steam get a few seconds to finish exiting before the power goes
            $trayBusy = $now -lt $script:closingStarted.AddSeconds(10) -and
                @($script:trayPids | Where-Object { Get-Process -Id $_ -ErrorAction SilentlyContinue }).Count
            if (-not $open.Count -and -not $trayBusy) { Finish 'everything closed'; return }
            if ($open.Count -and $now -ge $script:graceEnds) { Enter-Waiting $open; return }
            Update-Text
        }
        'waiting' {
            $open = @(Get-StillOpen)
            Show-Rows $open
            $script:openCount = $open.Count
            if (-not $open.Count) { Finish 'everything closed'; return }
            if (-not $script:paused -and $SaveWait -and $now -ge $script:deadline) { Finish "SaveWait ran out with $($open.Count) still open"; return }
            Update-Text
        }
        'done' {
            if ($script:closeAt -and $now -ge $script:closeAt) { $form.Close() }
        }
    }
}

# An error inside the panel shows a message and stops, never a half-finished shutdown
function Invoke-Safe([scriptblock]$Body) {
    try { & $Body }
    catch {
        $script:phase = 'done'
        $timer.Stop()
        $form.TopMost = $false
        Show-Error $_
        $form.Close()
    }
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 250
$timer.Add_Tick({ Invoke-Safe { Step } })

$goBtn.Add_Click({ Invoke-Safe {
    if ($script:phase -eq 'confirm') { Write-Log "$verb now pressed"; Start-Closing }
    else { Finish "$verb anyway pressed" }
} })

$waitBtn.Add_Click({ Invoke-Safe {
    $script:paused = -not $script:paused
    if (-not $script:paused) { $script:deadline = (Get-Date).AddSeconds($SaveWait) }
    $waitBtn.Text = if ($script:paused) { 'Resume countdown' } else { 'Wait for me' }
    Write-Log $(if ($script:paused) { 'Wait for me pressed' } else { 'Countdown resumed' })
    Update-Text
} })

$cancelBtn.Add_Click({ $form.Close() })

$form.Add_KeyDown({ if ($_.KeyCode -eq 'Escape') { $form.Close() } })

$list.Add_MouseClick({
    $click = $_
    Invoke-Safe {
        $item = $list.GetItemAt($click.X, $click.Y)
        if ($item -and $null -ne $item.Tag) { [CleanShutdown.Native]::BringForward([IntPtr]$item.Tag) }
        $list.SelectedItems.Clear()
    }
})

$list.Add_Resize({
    $list.Columns[1].Width = [Math]::Max((Px 120), $list.ClientSize.Width - $list.Columns[0].Width - (Px 4))
})

$form.Add_HandleCreated({ [CleanShutdown.Native]::DarkTitleBar($form.Handle) })
$list.Add_HandleCreated({ [CleanShutdown.Native]::DarkControl($list.Handle) })

$form.Add_FormClosing({
    # A Windows shutdown from anywhere else: get out of the way at once rather than hold it up
    if ($_.CloseReason -eq 'WindowsShutDown') {
        Write-Log 'Windows is shutting down, panel quitting'
        [Environment]::Exit(0)
    }
    if ($script:phase -ne 'done') { Write-Log "Cancelled during $($script:phase)" }
    $timer.Stop()
})

$form.Add_Shown({
    $form.Activate()
    $script:deadline = (Get-Date).AddSeconds($Countdown)
    $timer.Start()
})

Update-Targets
Show-Targets
Write-Log "Found $($targets.Count) window(s) and $($tray.Count) tray app(s)"
Set-Text $detail "Each app is asked to close as if you clicked its X, so it can save. Then a full ${action}: Fast Startup skipped, nothing reopened at sign-in."
Set-Buttons 'confirm'
Update-Text

[void]$form.ShowDialog()
$timer.Dispose()
$form.Dispose()
