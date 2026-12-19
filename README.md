# sim-triple-dsr

**Fake triple-monitor resolutions for sim racing — without NVIDIA Surround.**

Create a custom DSR mode such as **7680×1440** on three separate 2560×1440 monitors, then let a game use it as one borderless window spanning all three screens. No Surround, no Eyefinity, no virtual display drivers, no per-game hacks in the driver.

Built for titles that render their own triple-screen view (RaceRoom is verified) and titles that just need a very wide resolution but normally force you to enable Surround (BeamNG.drive and friends — untested, see [docs/SIMS.md](docs/SIMS.md)).

> **Tested configuration:** Windows 11 · NVIDIA RTX 5070 Ti · 3 × 2560×1440 monitors on the NVIDIA GPU · RaceRoom Racing Experience at 7680×1440 borderless · NVIDIA drivers current as of late 2026.
>
> ⚠️ NVIDIA driver updates wipe custom DSR entries. Re-run `Invoke-DsrTripleSetup.ps1 -Apply` after every driver update (see [Undo & re-apply](#undo--re-apply)).

---

## Which file do I need?

| I am… | Start here |
|---|---|
| A human who wants this done | [Quick start](#quick-start-humans) |
| An AI assistant setting this up for someone | **[AGENTS.md](AGENTS.md)** — read it before touching anything |
| Looking for the exact recipe / how it works | [docs/TECHNICAL_NOTES.md](docs/TECHNICAL_NOTES.md) |
| Setting up BeamNG or another sim | [docs/SIMS.md](docs/SIMS.md) |

---

## Quick start (humans)

### Before you start

- Windows 10 2004 or newer with an **NVIDIA GPU** and all three monitors plugged into it.
- Three monitors with the **same resolution**, arranged side by side in Windows Display Settings (left → centre → right), 100% scaling recommended.
- PowerShell. Applying the DSR part needs an **Administrator** PowerShell.
- The game **closed**.

### 1. Create the fake triple-wide resolution

Open an Administrator PowerShell, go to `scripts`, and do a dry run first:

```powershell
cd scripts
.\Invoke-DsrTripleSetup.ps1
```

It auto-detects your active NVIDIA displays. With three identical monitors it proposes the combined resolution (3 × 2560×1440 → **7680×1440**). If detection is wrong or the displays differ, pass it explicitly:

```powershell
.\Invoke-DsrTripleSetup.ps1 -NativeResolution 2560x1440 -Resolution 7680x1440
```

When the plan looks right, apply it:

```powershell
.\Invoke-DsrTripleSetup.ps1 -NativeResolution 2560x1440 -Resolution 7680x1440 -Apply
```

What happens: a backup of the NVIDIA display database is exported to `%LOCALAPPDATA%\TripleDSR\backups`, the custom mode is written to the driver registry as **LOCAL SYSTEM** (admins normally can't write those keys), then the GPU is restarted with `pnputil`. **Your screens go black for ~10 seconds.** The script verifies the new mode appears and lists all changes.

Prefer no blink? Add `-NoGpuToggle` and reboot instead.

### 2. Confirm, but do NOT switch the desktop to it

Open **Settings → System → Display → Advanced display** for one monitor and look for **7680×1440** in the resolution list.

**Do not select it.** It is a virtual "super" mode for games only; setting the Windows desktop to it would squash the image onto one physical monitor. Keep the desktop at 2560×1440 per screen.

### 3. Configure the game

**RaceRoom** — use the helper script (dry run, then apply):

```powershell
# If Automobilista 2 already stores your rig measurements (recommended)
.\Set-RaceRoomTripleScreen.ps1 -FromAms2 -Resolution 7680x1440
.\Set-RaceRoomTripleScreen.ps1 -FromAms2 -Resolution 7680x1440 -Apply
```

```powershell
# Or enter measurements by hand: 27" 16:9 panels, 6 mm bezels, 60° side angle, eyes 70 cm away
.\Set-RaceRoomTripleScreen.ps1 -DiagonalInch 27 -AspectRatio 16:9 -BezelCm 0.6 -AngleDeg 60 -EyeDistanceCm 70 -Resolution 7680x1440 -Apply
```

The script backs up and edits `Documents\My Games\SimBin\RaceRoom Racing Experience\UserData\graphics_options.xml` (raceRoom must be closed). It sets the combined resolution, enables Triple Screen, fills in distance / screen size / bezels / angles, and computes `fovScale` from your panel height and eye distance.

Then launch RaceRoom and check **Options → Graphics**:
- **Display Mode: Borderless** (the script does not guess this enum — set it in-game; exclusive fullscreen would downscale the mode onto one monitor),
- Resolution **7680×1440**,
- Triple Screen **On**.

Menus stay on the centre screen. The three-screen multiview appears once you're on track.

**BeamNG.drive / other sims:** see [docs/SIMS.md](docs/SIMS.md). Short version: set the game to a windowed/borderless mode at **7680×1440**. Exclusive fullscreen won't span.

---

## Using your AI assistant

Point it at this repo and say:

> Read `AGENTS.md` in this repo and set up my PC for triple-screen sim racing without NVIDIA Surround: create a custom 7680×1440 resolution for my three monitors and configure RaceRoom. Detect my hardware and resolutions yourself — don't copy the example values. Back up first, show me the plan, and ask before anything writes to the registry or restarts the GPU.

`AGENTS.md` contains the rules an agent needs (safety, SYSTEM write, GPU restart, verification, per-sim notes) so it can adapt the scripts to a machine that looks nothing like the one this was built on.

---

## Scripts

| Script | What it does | Writes? |
|---|---|---|
| `scripts/Invoke-DsrTripleSetup.ps1` | Creates a custom NVIDIA DSR resolution via the driver registry; backs up, applies as SYSTEM, restarts GPU, verifies | Only with `-Apply` |
| `scripts/Set-RaceRoomTripleScreen.ps1` | Fills RaceRoom's modern triple-screen settings from measurements or from Automobilista 2's config; computes FOV | Only with `-Apply` |

Both are **dry-run by default** and PowerShell 5.1+ compatible. Run `Get-Help .\ScriptName.ps1 -Detailed` for all parameters.

### Invoke-DsrTripleSetup.ps1

| Parameter | Default | Meaning |
|---|---|---|
| `-Resolution WxH` | 3 × detected monitors wide (when heights match) | Custom mode to create, e.g. `7680x1440` |
| `-NativeResolution WxH` | auto-detected | Resolution of one physical monitor |
| `-Smoothness 0..100` | `0` | DSR smoothing; 0 = sharpest |
| `-MonitorKeys k1,k2` | auto-detected | Limit which monitor keys get the blob |
| `-GpuInstanceId id` | auto-detected (Service `nvlddmkm`) | GPU device to restart |
| `-Apply` | off | Write + restart GPU |
| `-NoGpuToggle` | off | Write only; reboot to activate |
| `-WorkDir` | `%LOCALAPPDATA%\TripleDSR` | Backups, logs, temp task files |
| `-RestoreBackup path` | — | Undo mode: import a saved `DisplayDatabase_backup_*.reg` as SYSTEM instead of writing a mode |

### Set-RaceRoomTripleScreen.ps1

| Parameter | Default | Meaning |
|---|---|---|
| `-FromAms2` | off | Import measurements from AMS2 `triplescreensettings.xml` |
| `-Ams2ConfigPath` | Documents path | Override AMS2 config location |
| `-PanelWidthCm`, `-PanelHeightCm` | — | Active panel size of **one** monitor in cm |
| `-DiagonalInch`, `-AspectRatio` | `16:9` | Alternative to panel size, e.g. `-DiagonalInch 27 -AspectRatio 16:9` |
| `-BezelCm` | AMS2 value or `0` | Bezel width of one side, cm |
| `-AngleDeg` | AMS2 value or computed | Physical side-screen angle from forward, degrees |
| `-EyeDistanceCm` | AMS2 value | Eyes → centre screen, cm |
| `-EyeHeightOffsetCm` | AMS2 value or `0` | Gaze offset from screen centre, cm |
| `-Resolution WxH` | keep combined res if triple already on, else 3 × current | Combined triple resolution |
| `-ConfigPath` | Documents path | Edit a copy/test file instead |
| `-Apply` | off | Write config (with backup) |
| `-SkipProcessCheck` | off | Don't abort if RaceRoom is running (only for editing a copy) |

---

## How it works (30 seconds)

1. NVIDIA's driver keeps each monitor's DSR configuration in `HKLM\SYSTEM\CurrentControlSet\Services\nvlddmkm\State\DisplayDatabase\<monitor key>\SmoothScalingData`.
2. A 132-byte "v1" blob encodes up to ten custom resolutions as 16-bit multipliers of the native resolution: `multiplier = round(desired / native × 10000)`, per axis. So `7680/2560 → 30000 (0x7530)` and `1440/1440 → 10000 (0x2710)`. Current drivers still honour this legacy format.
3. Those keys deny writes even to elevated Administrators, so the write runs in a temporary **LOCAL SYSTEM** scheduled task.
4. The driver only reads the blob when the display device starts, so the script restarts the GPU with `pnputil /disable-device` + `/enable-device` (or reboot).
5. The mode now exists in Windows. A game's **borderless** window at 7680×1440 spans the three physical monitors 1:1 — while RaceRoom's own triple-screen math renders each third with the right perspective, bezels and angle.

Full reverse-engineered details, formats and traps: **[docs/TECHNICAL_NOTES.md](docs/TECHNICAL_NOTES.md)**.

---

## Rules & gotchas

- **Never set the Windows desktop to the fake resolution** — it's for games only. Use Windows Settings / Display to change desktop resolution if needed, not the NVIDIA control panel with a custom DSR active.
- **Borderless/windowed only** in games. Exclusive fullscreen at the DSR resolution renders one super-wide frame and downscales it onto one monitor.
- **Driver updates wipe the custom mode.** Re-run `Invoke-DsrTripleSetup.ps1 -Apply` with the same arguments after updating, then reboot if the mode is not listed yet.
- Writing the blob **replaces any DSR factors** configured in the NVIDIA app for those monitors (stock DSR factor list). The script backs up the database first; restore with `-RestoreBackup` if you need them.
- Custom mode max scale is **6.5535× per axis**; up to 10 custom modes fit in the blob.
- All monitors must be connected to the **NVIDIA GPU** (not motherboard/iGPU ports) and visible as separate displays, not merged by Surround.
- Custom DSR modes appear for every monitor key in the database; the script writes to all keys that already have `SmoothScalingData`. Stale keys from old monitors are harmless.
- **Not affiliated with NVIDIA, Sector3 Studios or any sim developer.** Registry edits carry risk; the scripts back up first, but use at your own risk.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| Script says access denied reading keys | Run PowerShell **as Administrator** (right-click → Run as Administrator). The registry write itself happens as SYSTEM automatically. |
| GPU restart fails / `pnputil` error | Re-run with `-NoGpuToggle` and reboot. Make sure no game is holding the display. |
| 7680×1440 not in the resolution list | Reboot. Confirm all monitors are on the NVIDIA GPU and no Surround is enabled. Check the script output for `FAIL`/`MISMATCH`. |
| Game only shows 2560×1440 or squashes onto one screen | Set the in-game display mode to **Borderless** (not fullscreen), then pick 7680×1440. For RaceRoom, launch once so it recreates the config, then re-run the RaceRoom script. |
| Game looks right but in RaceRoom the screens don't line up | Re-check bezel, distance and angle values; RaceRoom also exposes live triple-screen adjustment controls in-game. |
| RaceRoom refuses to start correctly after editing | Restore the backup next to `graphics_options.xml` (`graphics_options.xml.bak-<timestamp>`) while the game is closed. |
| NVIDIA driver updated and the mode vanished | Re-run `Invoke-DsrTripleSetup.ps1 -Apply` with the same arguments, then reboot if needed. |

---

## Undo & re-apply

**Undo the custom DSR resolution (restore original DSR state):**

```powershell
.\Invoke-DsrTripleSetup.ps1 -RestoreBackup "$env:LOCALAPPDATA\TripleDSR\backups\DisplayDatabase_backup_<timestamp>.reg" -Apply
```

This imports the backup exported by the script as LOCAL SYSTEM and restarts the GPU (screens blink ~10 s; add `-NoGpuToggle` to reboot instead). Run without `-Apply` first to see the plan. Double-clicking a `.reg` yourself may be refused because the driver keys are locked to SYSTEM — that is why the script does the import for you.

**Re-apply after an NVIDIA driver update:** run the same command you used originally, e.g.

```powershell
.\Invoke-DsrTripleSetup.ps1 -NativeResolution 2560x1440 -Resolution 7680x1440 -Apply
```

**RaceRoom:** copy `graphics_options.xml.bak-<timestamp>` (same folder as the config) back over `graphics_options.xml` with the game closed; alternatively set resolution back to 2560×1440 and Triple Screen Off in-game.

---

## Repository layout

```
README.md                     this file
AGENTS.md                     instructions for AI assistants working on a user's PC
LICENSE                       MIT
docs/
  TECHNICAL_NOTES.md          reverse-engineered registry formats, permissions, RaceRoom fields, math
  SIMS.md                     per-sim notes (RaceRoom verified; BeamNG and others untested)
scripts/
  Invoke-DsrTripleSetup.ps1   generic custom-DSR resolution creator
  Set-RaceRoomTripleScreen.ps1 RaceRoom triple-screen configurator from measurements / AMS2
```

## Contributing

Tested on another sim, GPU, driver or monitor layout? Please open an issue or PR with:
- Windows version, GPU + driver version, monitor resolutions/layout,
- sim + version, in-game display mode used (Borderless/Window/Fullscreen),
- what worked / what didn't.

See [docs/SIMS.md](docs/SIMS.md) for the format. Mark anything you have not personally tested as untested.

## Credits & references

- The FrameDSC community guide **"Custom DSR Resolutions"** (the recipe this repo started from): <https://framedsc.com/GeneralGuides/custom_dsr_resolutions.htm>
- **Jim2Point0's DSR Calculator** (v1 blob encoding reference): <https://jim2point0.github.io/jim2point0/dsr_hex/>
- Guru3D research on the modern `SmoothScalingData` format (`Daemonjax`, 2024) and community reports that the v1 blob still works on current drivers.
- The classic OverTake/Reiza FOV & triple-screen angles tutorial, and Sector3's original `-triScr` launch-option documentation for RaceRoom.
- Everyone in the sim-racing forums keeping Surround-free triples alive.

## License

MIT — see [LICENSE](LICENSE).
