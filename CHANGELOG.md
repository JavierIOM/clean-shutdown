# Changelog

## 1.0.0 (2026-11-03)

### Added
- `clean-shutdown.ps1`: closes every app window, File Explorer window, OneDrive and Steam, waits
  for them, flags anything still asking to save, then a full shutdown or restart with Fast
  Startup skipped and nothing relaunched at sign-in. `-Restart`, `-Grace`, `-DryRun`.
- `install-shortcuts.ps1`: Clean Shutdown and Clean Restart shortcuts on the desktop.
