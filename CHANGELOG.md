# Changelog

## 1.1.4 (2026-11-30)

### Changed
- README and script help written for any Windows 10 or 11 PC, not one laptop: Fast Startup
  and app restart described as settings that may be on, with where to find them.

## 1.1.3 (2026-11-30)

### Added
- Install section in the README: unblocking a ZIP download, what `install-shortcuts.ps1`
  makes and how it runs, re-running after a move, uninstalling, and a safe first test.

## 1.1.2 (2026-11-30)

### Added
- MIT licence.

## 1.1.1 (2026-11-30)

### Added
- Screenshots in the README, taken from a real `-Only notepad -NoShutdown` run.

### Changed
- The panel and error box show the log as `%LOCALAPPDATA%\clean-shutdown\last-run.log`
  instead of the expanded path: shorter, pastes straight into Explorer, and keeps the Windows
  username out of screenshots. The test-run message puts it on its own line.

## 1.1.0 (2026-11-03)

First real run failed: four double-clicks in 70 seconds, no shutdown, Explorer crashed once.

### Added
- A panel instead of a console: dark, always on top, bottom right. The app list updates live.
- Click a row to bring that app's save prompt to the front. Survivors' taskbar buttons flash.
- **Wait for me**: stops the force-close countdown, then carries on by itself once everything
  is closed. **Shut down anyway** goes now.
- One copy at a time (named mutex). Running it again brings the open panel forward.
- `%LOCALAPPDATA%\clean-shutdown\last-run.log` for every run.
- `-Countdown`, `-SaveWait`, `-NoShutdown`, `-Only`.

### Changed
- Opening countdown 5 s to 15 s, with Enter to skip it.
- Save prompts get 60 s (was 10 s) before force-close, or forever with `-SaveWait 0`.
- `-Grace` default 20 s to 15 s: the list now shows what is left while it waits.
- File Explorer windows close with WM_CLOSE like everything else, not through
  Shell.Application COM.
- Shortcuts run PowerShell hidden and minimised.

### Fixed
- A second run closed the first run's console as if it were any other app, killing it. Each
  double-click killed the one before, so nothing ever reached `shutdown.exe`.
- The console could hold up a Windows shutdown, and QuickEdit froze the script if you clicked
  into it. There is no console now, and the panel quits the moment Windows asks.
- Apps that answer WM_CLOSE with a new unowned window (a save prompt) were counted as closed.
  Open windows are now re-read from the apps that were asked to close.

## 1.0.0 (2026-11-03)

### Added
- `clean-shutdown.ps1`: closes every app window, File Explorer window, OneDrive and Steam, waits
  for them, flags anything still asking to save, then a full shutdown or restart with Fast
  Startup skipped and nothing relaunched at sign-in. `-Restart`, `-Grace`, `-DryRun`.
- `install-shortcuts.ps1`: Clean Shutdown and Clean Restart shortcuts on the desktop.
