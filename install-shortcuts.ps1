# Puts "Clean Shutdown" and "Clean Restart" shortcuts on the desktop. Safe to re-run.

$script = Join-Path $PSScriptRoot 'clean-shutdown.ps1'
$desktop = [Environment]::GetFolderPath('Desktop')
$shell = New-Object -ComObject WScript.Shell

$shortcuts = @(
    @{ Name = 'Clean Shutdown'; Extra = '';         Icon = 27 }
    @{ Name = 'Clean Restart';  Extra = ' -Restart'; Icon = 238 }
)

foreach ($s in $shortcuts) {
    $path = Join-Path $desktop "$($s.Name).lnk"
    $link = $shell.CreateShortcut($path)
    $link.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    # No console: the script shows its own panel. A visible console used to hold up shutdowns.
    $link.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`"$($s.Extra)"
    $link.WindowStyle = 7   # starts minimised, so the hidden console never flashes up first
    $link.WorkingDirectory = $PSScriptRoot
    $link.IconLocation = "$env:SystemRoot\System32\shell32.dll,$($s.Icon)"
    $link.Description = "Close every app, then a full $($s.Name.Split(' ')[1].ToLower()) with Fast Startup skipped"
    $link.Save()
    Write-Host "Made $path"
}
