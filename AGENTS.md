# AGENTS.md — instructions for AI assistants

You are helping a sim racer set up **triple-screen rendering without NVIDIA Surround** on *their* Windows PC, using this repo's scripts and notes. Everything here is generic: **detect the user's hardware and values yourself. Never copy example resolutions, monitor keys, registry values, GPU IDs, file paths or measurements from the docs.** They come from the machines where this was tested.

Read this whole file before running anything. It is short.

---

## 1. Hard rules

1. **Dry run first, always.** Both scripts write nothing without `-Apply`. Show the user the plan, then ask for confirmation before applying. Applying the DSR change restarts the GPU: **all screens go black for ~10 seconds**. Warn them and make sure they aren't in a call/game/download they care about.
2. **Back up before writing.** The scripts already export `HKLM\SYSTEM\CurrentControlSet\Services\nvlddmkm\State\DisplayDatabase` to `%LOCALAPPDATA%\TripleDSR\backups\DisplayDatabase_backup_<timestamp>.reg` and copy `graphics_options.xml` to `.bak-<timestamp>`. Never delete these backups. Never edit the registry or game configs in ways that bypass them.
3. **Never set the Windows desktop resolution to the custom DSR mode.** It's a virtual "super" resolution for games only; the desktop must stay at each monitor's native resolution.
4. **Never run a `-Apply` step on a guess.** If auto-detection fails or looks odd (e.g. monitors on different GPUs, different resolutions, Surround already merged into one display), stop and ask the user.
5. **The registry write must run as LOCAL SYSTEM**, not merely elevated Administrator. The scripts do this via a temporary scheduled task (`schtasks /ru SYSTEM`). Do not replace that with `reg import` or `Set-ItemProperty` from an elevated shell — those fail with access denied on the driver keys.
6. **Do not modify unrelated devices.** GPU restart target = `Get-PnpDevice -Class Display` entries with `Service -eq 'nvlddmkm'` and `InstanceId -like 'PCI\*'`. Do not restart by friendly-name wildcard; machines often have phantom "Microsoft Basic Display Adapter" NVIDIA-PCI entries.
7. **Game must be closed** before editing its config. For RaceRoom check `Get-Process RRRE*`.
8. **Be honest about testing status.** RaceRoom + DSR is verified. BeamNG and everything else is untested; say so. Never invent config keys for a game — if you edit a game config, find the real field in the user's actual file first, back it up, and verify by re-reading.

---

## 2. What this repo provides

| Path | Purpose |
|---|---|
| `scripts/Invoke-DsrTripleSetup.ps1` | Creates a custom NVIDIA DSR resolution (e.g. triple-wide) with backup, SYSTEM write, GPU restart, verification. Also restores a backup with `-RestoreBackup <path>`. |
| `scripts/Set-RaceRoomTripleScreen.ps1` | Writes RaceRoom's triple-screen settings from measurements or from Automobilista 2's saved rig data. Computes diagonal, angle, vFOV, `fovScale`. |
| `docs/TECHNICAL_NOTES.md` | Reverse-engineered registry blob formats, permissions, RaceRoom XML fields and units, math, traps. |
| `docs/SIMS.md` | Per-sim notes: RaceRoom (verified), BeamNG (untested), generic guidance. |

Both scripts require Windows PowerShell 5.1+ and are **dry-run by default**. They must be run from an **elevated PowerShell** to apply (the wrapper creates a SYSTEM task; the user sees a UAC prompt when you launch it with `Start-Process -Verb RunAs`).

Look at the actual script parameters with `Get-Help .\scripts\Invoke-DsrTripleSetup.ps1 -Detailed` before calling them. Do not assume this file lists every option.

---

## 3. Step-by-step workflow

### Step 1 — Inspect the display setup (read-only)

```powershell
# Active displays and which adapter each is on (all three must be on the NVIDIA GPU)
Get-CimInstance Win32_VideoController | Select-Object Name, CurrentHorizontalResolution, CurrentVerticalResolution, CurrentRefreshRate

# Display devices and their driver service; the GPU target(s) have Service = nvlddmkm
Get-PnpDevice -Class Display | Select-Object FriendlyName, Status, Service, InstanceId
```

Note: `Win32_VideoController` current-resolution fields can be stale, and virtual/phantom adapters may appear. The DSR script's own dry run lists the active displays it detects with `EnumDisplayDevices` plus each display's current mode — trust that output. If any monitor is plugged into the motherboard/another GPU, or displays differ in resolution, stop and tell the user (the DSR mode is generated per NVIDIA display and the span must be one rectangle of equal-height displays).

### Step 2 — Create the custom resolution

Run a dry run (elevated process is fine; dry run writes nothing):

```powershell
.\scripts\Invoke-DsrTripleSetup.ps1
```

- With 3 identical active NVIDIA displays the script proposes `desired = 3 × width × height` and takes native from the detected mode. If detection failed or the user wants something else, pass **their** values:
  ```powershell
  .\scripts\Invoke-DsrTripleSetup.ps1 -NativeResolution 2560x1440 -Resolution 7680x1440
  ```
  (Substitute the user's real per-monitor resolution and desired span. Only span a single row of monitors; the script supports any desired resolution up to 6.5535× native per axis.)
- Read the plan: active displays, native, desired, multiplier, monitor keys (auto-detected every key with a populated `SmoothScalingData`), GPU restart target(s), blob length (must be 132 bytes), and the blob hex.
- Confirm with the user, then apply. Prefer:
  ```powershell
  .\scripts\Invoke-DsrTripleSetup.ps1 -Apply          # auto-detected
  # or with explicit values
  .\scripts\Invoke-DsrTripleSetup.ps1 -NativeResolution <W>x<H> -Resolution <W>x<H> -Apply
  ```
  This backs up the DB, writes the blob as SYSTEM, restarts the GPU with `pnputil` (screens blink ~10 s), verifies the mode appears, and logs each key.
- If the user cannot have the screens blink, use `-NoGpuToggle` and tell them to reboot.
- If verification in the script reports it could not enumerate modes (non-interactive session), tell the user to open **Settings → System → Display → Advanced display** and confirm the mode is listed. Do **not** set the desktop to it.

How to launch elevated from an automated shell (the user must approve the UAC prompt):

```powershell
Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','C:\path\to\repo\scripts\Invoke-DsrTripleSetup.ps1','-Apply' -Wait
```

Or ask the user to open PowerShell as Administrator and run the command themselves. Capture output to a temp file if you can't see the elevated window's stdout.

### Step 3 — Configure the sim

#### RaceRoom (verified path)

1. Find the measurements:
   - **Preferred:** if Automobilista 2 already has the user's rig, AMS2 stores it at `<Documents>\Automobilista 2\triplescreensettings.xml` (Documents may be OneDrive-redirected — resolve via `[Environment]::GetFolderPath('MyDocuments')`). Use `-FromAms2` (and `-Ams2ConfigPath` if needed). Only use it if the file contains a `TripleScreenConfigData` block; ask the user whether their AMS2 triple values are accurate for their current rig.
   - **Otherwise ask the user for:** monitor visible diagonal or active width×height (in cm, or diagonal in inches + aspect ratio), bezel width per side, physical side-screen angle from forward (degrees), eye distance to centre screen (cm), vertical gaze offset (cm, usually 0). Values can be estimated:
     - `vFOV = 2·atan((panelHeight/2) / eyeDistance)`
     - equidistant side angle `= 2·atan(panelWidth / (2·eyeDistance))` (only a suggestion if they don't know their mount angle; their physical mount angle is what RaceRoom expects).
2. Dry run first:
   ```powershell
   .\scripts\Set-RaceRoomTripleScreen.ps1 -FromAms2 -Resolution <combined W>x<H>
   # or
   .\scripts\Set-RaceRoomTripleScreen.ps1 -DiagonalInch <in> -AspectRatio 16:9 -BezelCm <cm> -AngleDeg <deg> -EyeDistanceCm <cm> -Resolution <combined W>x<H>
   ```
   Confirm: diagonal, `fovScale` (should be in a plausible range; warn outside vFOV 20–52°), planned field changes, and that `windowMode` is left unchanged.
3. Ensure RaceRoom is closed, then apply with `-Apply`. The script backs up `graphics_options.xml` first and verifies by reading it back.
4. Tell the user the in-game step the script cannot do for them: **RaceRoom → Options → Graphics → Display Mode = Borderless**, resolution = the combined triple resolution, Triple Screen = On. Menus stay on the centre screen; the span appears on track. Graphics options may reset to single-screen if the user changes resolution in-game — if so, re-run the script.

#### BeamNG.drive (untested with this repo)

BeamNG has its own experimental **Multi-Monitor Render** and normally uses Surround for simple spanning. With the custom DSR mode, try a **windowed/borderless** mode at the combined resolution (e.g. 7680×1440). Community reports say BeamNG's "Borderless" clamps to one monitor and "Window" is what actually spans; BeamNG's Multi-Monitor Render splits a spanning window into three. Do not promise results. See `docs/SIMS.md`.

#### Any other sim

1. Check the game's display options for the combined custom resolution and a borderless/windowed mode. **Exclusive fullscreen won't span** — it will render one super-wide frame and downscale onto one monitor.
2. If the game has native triple-screen / multiview support, configure its own settings (angles, bezel, distance, FOV) like RaceRoom.
3. If it only supports one wide image (typical Surround game), set its FOV for a 32:9/48:9 span and expect stretched sides.
4. Only edit game config files if you've located the real settings file and verified the exact field names in the user's copy. Back up first. If unsure, give manual UI instructions instead and mark the sim untested.

### Step 4 — Report back and clean up

- Summarise: detected native resolution, mode created, monitor keys written (count), backup path, GPU restarted or reboot needed, sim settings written, backup of config, and the remaining in-game steps.
- Leave the scripts' backup files in place. Don't leave temporary scheduled tasks (`TripleDsrSetup_*`, `TripleDsrRestore_*`) behind — the scripts delete their own; check with `schtasks /query /fo list | findstr /i TripleDsr` if something failed.
- If something went wrong midway: the original display database backup is in `%LOCALAPPDATA%\TripleDSR\backups`. Restore it with:
  ```powershell
  .\scripts\Invoke-DsrTripleSetup.ps1 -RestoreBackup "<path to DisplayDatabase_backup_*.reg>" -Apply
  ```
  (or `-NoGpuToggle` + reboot). For RaceRoom, restore the `.bak-<timestamp>` copy next to `graphics_options.xml` with the game closed.

---

## 4. Key facts (don't re-derive from scratch)

- Registry path: `HKLM\SYSTEM\CurrentControlSet\Services\nvlddmkm\State\DisplayDatabase\<MONITOR_KEY>\SmoothScalingData` (REG_BINARY). Monitor keys = per-monitor EDID-derived names; those with a populated `SmoothScalingData` are the ones to write.
- v1 blob = 132 bytes: `u32 version=1`, `u32 smoothness (0-100)`, `u32 slotsUsed`, then 10 × 12-byte slots: `u16 LE multX`, `u16 0`, `u16 LE multY`, `u16 0`, `u32 0`; `mult = round(desired/native × 10000)`; max 6.5535×. **Always build bytes programmatically and assert 132.**
- Only SYSTEM can write the keys (even elevated Administrators get access denied). The script's temporary SYSTEM scheduled task does it. `reg import` from Admin is not a substitute.
- GPU restart: `pnputil /disable-device "<PCI instance>"` → wait ≥8 s → `pnputil /enable-device "<same>"` → wait ~10 s. `Disable-PnpDevice`/`Enable-PnpDevice` failed on the test machine (`Generic failure 0x80041001`); prefer `pnputil`. A reboot works too.
- Modern drivers (0x1DB format, 32-byte stock blob) still accept the v1 blob — tested late 2026 on RTX 5070 Ti. Writing it replaces the stock DSR factor list; the backup restores it.
- RaceRoom config: `<Documents>\My Games\SimBin\RaceRoom Racing Experience\UserData\graphics_options.xml`. Units: `distanceToScreen`, `eyeHeightOffset`, `screenSize*`, `screenBezel*` in **cm**; `screenSize*` is the **diagonal**; angles in degrees; `fovScale = vFOV / 40` for triples (single-screen base is 58°). `windowMode` is left untouched by the script — Borderless must be chosen in-game. Do not change `windowMode` blindly; enum values weren't mapped for every mode.
- More detail, including open questions and alternative (`-triScr`) method: `docs/TECHNICAL_NOTES.md`.

## 5. Done checklist

- [ ] Dry runs shown and confirmed by the user.
- [ ] Custom mode listed in Windows (not selected as the desktop resolution).
- [ ] No `FAIL` / `MISMATCH` / `ABORT` in the DSR script output; backup exists.
- [ ] RaceRoom config read back with expected values; backup exists; user told about Borderless + in-game resolution step.
- [ ] User knows how to undo (`-RestoreBackup`, or the `.bak-<timestamp>` file) and that NVIDIA driver updates require re-running `-Apply`.
