# clean-shutdown

Closes every open app, then does a proper full shutdown (or restart) of a Windows 10 or 11
PC, so the next boot starts from cold with nothing put back.

![The panel waiting on a Notepad save prompt, with Wait for me and Shut down anyway](screenshots/02-save-prompt.png)

## Why a normal shutdown isn't clean

- **Fast Startup**, on by default on most PCs (`HiberbootEnabled = 1` under
  `HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power`). With it on, a Start menu
  shutdown logs you off, then hibernates the kernel and drivers to `hiberfil.sys` and loads them
  back at power-on. That is the "it never really turned off" feeling. A restart doesn't do this,
  a shutdown does.
- **Apps that register for restart reopen at sign-in** after a Start menu shutdown, if Windows
  is set to restart them (Windows 11: Settings, Accounts, Sign-in options, "Automatically save
  my restartable apps").

If both of those are off on your PC, a normal shutdown is already clean, and this script mostly
saves you closing everything by hand.

`shutdown.exe /s` without `/hybrid` skips Fast Startup, and without `/g` or `/sg` it doesn't
relaunch registered apps. RAM loses power at a full shutdown, so there's no memory left to purge
after that. The pagefile isn't loaded back at boot either, so wiping it would only make the
shutdown slower.

## What it does

A small dark panel opens in the bottom right corner, always on top. No console window.

1. **Lists** every app window (roughly the Alt+Tab list), File Explorer window, and OneDrive and
   Steam in the tray. 15 second countdown. Enter or **Shut down now** skips it, Esc or
   **Cancel** stops.
2. **Asks each window to close**, as if you'd clicked its X, so apps save their own state.
   OneDrive and Steam get `/shutdown` and `-shutdown`. The list updates live as things go.
3. **Anything still open after 15 seconds** is probably asking to save. Its taskbar button
   flashes and the first one is brought forward. Click any row to bring that app's prompt to
   the front. Deal with it and it drops off the list.
4. **60 second countdown** to force-close whatever is left, unsaved changes and all. **Wait for
   me** stops the countdown: the shutdown then carries on by itself as soon as the list is
   empty. **Shut down anyway** goes now.
5. `shutdown.exe /s /f /t 0` (or `/r` for restart). `/f` force-closes whatever is left.

It never closes itself or whatever launched it. Run it from VS Code's terminal and VS Code gets
force-closed at step 5 instead of asked nicely in step 2.

Only one copy runs at a time. Double-clicking the shortcut again brings the open panel forward.
If Windows starts shutting down some other way while the panel is up, the panel quits at once
rather than hold it up.

Every run writes `%LOCALAPPDATA%\clean-shutdown\last-run.log`: what it found, what it closed,
what was still open, and how it ended.

### What it looks like

These are from a real run in test mode (`-Only notepad -NoShutdown`), on three Notepad windows,
one of them unsaved.

| 1. Countdown | 2. Save prompt | 3. Test run finished |
| --- | --- | --- |
| ![15 second countdown listing three Notepad windows](screenshots/01-countdown.png) | ![Force-close countdown with the unsaved Notepad still open](screenshots/02-save-prompt.png) | ![Test run finished, nothing shut down](screenshots/03-test-run-done.png) |

The two saved files closed straight away. The unsaved one asked to save, so it stayed on the
list and the force-close countdown started. Once it was dealt with, the list emptied and a real
run would have shut down there.

## Install

Windows 10 or 11. It runs on the Windows PowerShell 5.1 that ships with Windows, nothing else to
install.

1. Clone or download the repo somewhere it will stay. The shortcuts point at this folder, so if
   you move it later, run step 3 again.
2. If you downloaded a ZIP, unblock the scripts first, or PowerShell refuses to run them:

   ```powershell
   Get-ChildItem *.ps1 | Unblock-File
   ```

3. Make the desktop shortcuts:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\install-shortcuts.ps1
   ```

`install-shortcuts.ps1` puts **Clean Shutdown** and **Clean Restart** on your desktop. Each one
runs `clean-shutdown.ps1` (with `-Restart` for the second) through `powershell.exe` with
`-ExecutionPolicy Bypass` and a hidden console, so you don't have to change your execution policy
and only the panel shows. It is safe to re-run: it overwrites the two shortcuts and touches
nothing else. To uninstall, delete the two shortcuts and the folder, plus
`%LOCALAPPDATA%\clean-shutdown` if you want the log gone too.

Try it safely before trusting it with a real shutdown: open a Notepad or two and run
`.\clean-shutdown.ps1 -Only notepad -NoShutdown`.

## Use

Double-click **Clean Shutdown** or **Clean Restart** on the desktop. Or:

```powershell
.\clean-shutdown.ps1                        # close everything, full shutdown
.\clean-shutdown.ps1 -Restart               # close everything, full restart
.\clean-shutdown.ps1 -Countdown 30          # longer look at the list first
.\clean-shutdown.ps1 -SaveWait 0            # never force-close a save prompt, wait for me
.\clean-shutdown.ps1 -DryRun                # list what would close in the console, touch nothing
.\clean-shutdown.ps1 -Only notepad -NoShutdown   # test run on Notepad windows, no shutdown
```

| Parameter | Default | What it is |
| --- | --- | --- |
| `-Countdown` | 15 | Seconds to look at the list before anything closes |
| `-Grace` | 15 | Seconds apps get to close themselves before the rest count as save prompts |
| `-SaveWait` | 60 | Seconds to answer save prompts before force-close. 0 waits forever |
| `-NoShutdown` | off | Does everything except the shutdown |
| `-Only` | all | Only touch these process names. For testing |

Shortcuts missing or the folder moved? Run `install-shortcuts.ps1` again (see Install).

## What it doesn't touch

- **Startup apps.** Anything in the Run keys or the Startup folder still launches at sign-in,
  because that's Windows starting it fresh, not restoring it. Turn those off in Task Manager,
  Startup tab.
- **Browser session restore.** Edge and Chrome "continue where you left off" is a browser
  setting. Each window gets closed one at a time, so at most the last one comes back.
- **Fast Startup itself.** If it's on, it stays on for the normal Start menu shutdown. To turn it off for
  good: Control Panel, Power Options, "Choose what the power buttons do", untick "Turn on fast
  startup". Hibernate keeps working. (`powercfg /h off` also kills it, but takes hibernate too.)

## Licence

MIT, see [LICENSE](LICENSE).
