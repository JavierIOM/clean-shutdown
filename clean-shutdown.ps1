<#
.SYNOPSIS
    Closes every open app, then does a full shutdown or restart so Windows comes back from cold.

.DESCRIPTION
    A Start menu shutdown on this laptop is not a real shutdown. Fast Startup is on, so Windows
    hibernates the kernel to disk and loads it back at power-on, and apps that registered for
    restart reopen at sign-in. This script gets round both:

      1. Asks every app window to close, the same as clicking its X, so apps save their own
         state on the way out. File Explorer windows are closed through the shell, and OneDrive
         and Steam are told to exit with their own shutdown commands.
      2. Waits up to -Grace seconds. Anything still showing a window after that is probably
         asking to save something: it is listed, with a few seconds to cancel.
      3. Runs shutdown.exe with /f /t 0 and without /hybrid or /g, so Fast Startup is skipped,
         stragglers are force-closed and nothing is relaunched at the next sign-in.

    RAM loses power at a full shutdown, so there is nothing left in memory to purge.

.EXAMPLE
    clean-shutdown.ps1
    Closes everything, then a full shutdown.

.EXAMPLE
    clean-shutdown.ps1 -Restart
    Closes everything, then a full restart.

.EXAMPLE
    clean-shutdown.ps1 -DryRun
    Lists what would be closed and stops there.
#>
[CmdletBinding()]
param(
    [switch]$Restart,

    # Seconds apps get to close themselves before shutdown.exe forces them
    [ValidateRange(1, 300)]
    [int]$Grace = 20,

    [switch]$DryRun
)

$Version = '1.0.0'
$ErrorActionPreference = 'Stop'

trap {
    Write-Host "`nclean-shutdown stopped: $_" -ForegroundColor Red
    try { Write-Host 'Press any key to close.'; [void][Console]::ReadKey($true) } catch { }
    exit 1
}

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
    }

    public static class Native {
        delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hWnd, uint cmd);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int max);
        [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hWnd, int attribute, out int value, int size);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
        [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
        [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();

        const uint GW_OWNER = 4;
        const int DWMWA_CLOAKED = 14;
        public const uint WM_CLOSE = 0x0010;

        // Visible, unowned, uncloaked windows with a title: near enough what Alt+Tab shows.
        public static List<AppWindow> AppWindows() {
            var found = new List<AppWindow>();
            EnumWindows(delegate (IntPtr hWnd, IntPtr lParam) {
                if (!IsWindowVisible(hWnd) || GetWindow(hWnd, GW_OWNER) != IntPtr.Zero) return true;
                int cloaked;
                if (DwmGetWindowAttribute(hWnd, DWMWA_CLOAKED, out cloaked, sizeof(int)) == 0 && cloaked != 0) return true;
                var title = new StringBuilder(256);
                if (GetWindowText(hWnd, title, title.Capacity) == 0) return true;
                uint pid;
                GetWindowThreadProcessId(hWnd, out pid);
                found.Add(new AppWindow { Handle = hWnd, ProcessId = (int)pid, Title = title.ToString() });
                return true;
            }, IntPtr.Zero);
            return found;
        }
    }
}
'@
}

function Wait-Cancel {
    # Counts down on one line. True if a key was pressed, false if time ran out or there is no
    # console to read a key from.
    param([int]$Seconds, [string]$Message)
    try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } }
    catch { return $false }
    for ($left = $Seconds; $left -gt 0; $left--) {
        Write-Host -NoNewline "`r$Message in $left s, press any key to cancel   "
        for ($tick = 0; $tick -lt 10; $tick++) {
            if ([Console]::KeyAvailable) {
                [void][Console]::ReadKey($true)
                Write-Host "`nCancelled."
                return $true
            }
            Start-Sleep -Milliseconds 100
        }
    }
    Write-Host ''
    return $false
}

function Show-Line([string]$Name, [string]$Detail) {
    if ($Detail.Length -gt 58) { $Detail = $Detail.Substring(0, 55) + '...' }
    Write-Host ('  {0,-16} {1}' -f $Name, $Detail)
}

$action = if ($Restart) { 'restart' } else { 'shutdown' }
Write-Host "clean-shutdown $Version" -ForegroundColor Cyan

# This script's console, and whatever launched it, must stay open until the end
$spare = @{}
$proc = Get-CimInstance Win32_Process -Filter "ProcessId = $PID"
while ($proc -and -not $spare.ContainsKey([int]$proc.ProcessId)) {
    $spare[[int]$proc.ProcessId] = $true
    $parent = Get-CimInstance Win32_Process -Filter "ProcessId = $($proc.ParentProcessId)"
    # A dead parent's PID can be reused by a younger process, which is not our parent
    if ($parent -and $parent.CreationDate -gt $proc.CreationDate) { break }
    $proc = $parent
}
# Explorer is also the desktop and taskbar, so its folder windows are closed through the shell
Get-Process explorer -ErrorAction SilentlyContinue | ForEach-Object { $spare[$_.Id] = $true }
$console = [CleanShutdown.Native]::GetConsoleWindow()

$names = @{}
Get-Process | ForEach-Object { $names[$_.Id] = $_.ProcessName }

$windows = @([CleanShutdown.Native]::AppWindows() | Where-Object {
    $_.Handle -ne $console -and -not $spare.ContainsKey($_.ProcessId)
})
$folders = @((New-Object -ComObject Shell.Application).Windows() | Where-Object { $_ })

# Tray apps with their own clean exit. The rest of the tray is left to shutdown.exe.
$trayExits = [ordered]@{ OneDrive = '/shutdown'; steam = '-shutdown' }
$tray = @(foreach ($name in $trayExits.Keys) {
    $p = Get-Process $name -ErrorAction SilentlyContinue | Where-Object Path | Select-Object -First 1
    if ($p) { [pscustomobject]@{ Name = $name; Path = $p.Path; Args = $trayExits[$name] } }
})

Write-Host "`nWill close:"
foreach ($w in $windows) { Show-Line $names[$w.ProcessId] $w.Title }
foreach ($f in $folders) { Show-Line 'File Explorer' $f.LocationName }
foreach ($t in $tray) { Show-Line $t.Name "tray app, exits with $($t.Args)" }
if (-not ($windows.Count + $folders.Count + $tray.Count)) { Write-Host '  nothing open' }
Write-Host "Then a full $action. Fast Startup skipped, nothing reopened at sign-in.`n"

if ($DryRun) {
    Write-Host 'Dry run, nothing touched.'
    return
}

if (Wait-Cancel 5 "Closing all of that, then $action") { return }

foreach ($w in $windows) {
    [void][CleanShutdown.Native]::PostMessage($w.Handle, [CleanShutdown.Native]::WM_CLOSE, [IntPtr]::Zero, [IntPtr]::Zero)
}
foreach ($f in $folders) { try { $f.Quit() } catch { } }
foreach ($t in $tray) { Start-Process -FilePath $t.Path -ArgumentList $t.Args }

# A window that has gone, or hidden itself in the tray, is done with. One still showing is
# usually a "save changes?" prompt.
$deadline = (Get-Date).AddSeconds($Grace)
do {
    Start-Sleep -Milliseconds 500
    $open = @($windows | Where-Object { [CleanShutdown.Native]::IsWindowVisible($_.Handle) })
    if ($open.Count) { Write-Host -NoNewline "`rWaiting for $($open.Count) window(s) to close   " }
} while ($open.Count -and (Get-Date) -lt $deadline)
Write-Host ''

if ($open.Count) {
    Write-Host 'Still open, probably asking to save something:' -ForegroundColor Yellow
    foreach ($w in $open) { Show-Line $names[$w.ProcessId] $w.Title }
    if (Wait-Cancel 10 "Force-closing these, then $action") { return }
}

Write-Host "Full $action now."
$flag = if ($Restart) { '/r' } else { '/s' }
& "$env:SystemRoot\System32\shutdown.exe" $flag /f /t 0
if ($LASTEXITCODE) { throw "shutdown.exe exited with code $LASTEXITCODE" }
