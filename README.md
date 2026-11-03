# clean-shutdown

Closes every open app, then does a proper full shutdown (or restart) of ROG, so the next boot
starts from cold with nothing put back.

## Why a normal shutdown isn't clean

- **Fast Startup is on** (`HiberbootEnabled = 1`). A Start menu shutdown logs you off, then
  hibernates the kernel and drivers to `hiberfil.sys` and loads them back at power-on. That is
  the "it never really turned off" feeling. A restart doesn't do this, a shutdown does.
- **Apps that register for restart reopen at sign-in** when you shut down from the Start menu.

`shutdown.exe /s` without `/hybrid` skips Fast Startup, and without `/g` or `/sg` it doesn't
relaunch registered apps. RAM loses power at a full shutdown, so there's no memory left to purge
after that. The pagefile isn't loaded back at boot either, so wiping it would only make the
shutdown slower.

## What it does

1. Lists every app window (roughly the Alt+Tab list), File Explorer window, and OneDrive and
   Steam in the tray.
2. 5 second countdown, any key cancels.
3. Asks each window to close, as if you'd clicked its X, so apps save their own state. File
   Explorer windows close through the shell, OneDrive and Steam via `/shutdown` and `-shutdown`.
4. Waits up to 20 seconds. Anything still on screen is probably asking to save something: it's
   listed with a 10 second countdown, any key cancels so you can go and save it.
5. `shutdown.exe /s /f /t 0` (or `/r` for restart). `/f` force-closes whatever is left.

It never closes its own console or whatever launched it, otherwise it would kill itself before
step 5. Run it from VS Code's terminal and VS Code gets force-closed at step 5 instead of asked
nicely in step 3.

## Use

Double-click **Clean Shutdown** or **Clean Restart** on the desktop. Or:

```powershell
.\clean-shutdown.ps1              # close everything, full shutdown
.\clean-shutdown.ps1 -Restart     # close everything, full restart
.\clean-shutdown.ps1 -Grace 60    # give apps longer to close
.\clean-shutdown.ps1 -DryRun      # list what would close, touch nothing
```

Shortcuts missing? `.\install-shortcuts.ps1` puts them back.

## What it doesn't touch

- **Startup apps.** Anything in the Run keys or the Startup folder still launches at sign-in,
  because that's Windows starting it fresh, not restoring it. Turn those off in Task Manager,
  Startup tab.
- **Browser session restore.** Edge and Chrome "continue where you left off" is a browser
  setting. Each window gets closed one at a time, so at most the last one comes back.
- **Fast Startup itself.** It stays on for the normal Start menu shutdown. To turn it off for
  good: Control Panel, Power Options, "Choose what the power buttons do", untick "Turn on fast
  startup". Hibernate keeps working. (`powercfg /h off` also kills it, but takes hibernate too.)
