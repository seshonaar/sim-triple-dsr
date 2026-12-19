# Per-sim notes

The Windows side (custom DSR mode) is sim-agnostic. What differs is whether a game can use one borderless window at the combined resolution and whether it renders proper multi-view (per-screen perspective) or just one very wide image.

**Status labels**
- ✅ **Verified** — tested end-to-end on the reference rig (Windows 11, RTX 5070 Ti, 3 × 2560×1440, 7680×1440 custom mode).
- 🧪 **Untested** — expected to work or reported by the community, but not verified by this repo's authors. Treat as a starting point.

---

## ✅ RaceRoom Racing Experience

Verified with 3 × 2560×1440 at 7680×1440, no NVIDIA Surround.

**Why it needs this trick:** RaceRoom has true triple-screen support (independent view per screen, bezel correction, angle correction, per-screen FOV), but it only offers the combined triple-wide resolution when the driver presents a single wide display — i.e. when NVIDIA Surround is enabled. The custom DSR mode gives it a selectable 7680×1440 mode without Surround.

**Setup**

1. Create the custom mode with `Invoke-DsrTripleSetup.ps1 -Apply` (see main README).
2. Close RaceRoom.
3. Configure the triple-screen values from your measurements — either from Automobilista 2's saved rig data:

   ```powershell
   .\Set-RaceRoomTripleScreen.ps1 -FromAms2 -Resolution 7680x1440 -Apply
   ```

   or manually:

   ```powershell
   .\Set-RaceRoomTripleScreen.ps1 -DiagonalInch 27 -AspectRatio 16:9 -BezelCm 0.6 -AngleDeg 60 -EyeDistanceCm 70 -Resolution 7680x1440 -Apply
   ```

   Measurements needed: one panel's visible size (width×height in cm, or diagonal in inches + aspect ratio), bezel width per side (cm), physical side-screen angle from forward (degrees), eye-to-centre-screen distance (cm), optional vertical gaze offset (cm). The script computes the screen diagonal, vertical FOV and `fovScale` for you.
4. In RaceRoom: **Options → Graphics → Display Mode = Borderless**, Resolution = 7680×1440 (your combined resolution), Triple Screen = On.
5. The menu stays on the centre monitor; go on track to see the span.

**Notes**
- `screenSize*` in `graphics_options.xml` is the panel **diagonal in cm**; `distanceToScreen` and `screenBezel*` are cm; angles are degrees; `fovScale = vFOV / 40` for triples.
- RaceRoom can rewrite the file when you tweak settings in-game (e.g. distance/FOV live adjustments). Re-running the script overwrites those tweaks with the computed values.
- Clone/backup: the script backs up `graphics_options.xml` with a timestamp suffix before writing.
- Full field reference and math: [TECHNICAL_NOTES.md](TECHNICAL_NOTES.md).

---

## 🧪 BeamNG.drive

Not tested with this DSR method. BeamNG is an example of a game that normally spans triples with **NVIDIA Surround** (one wide window), and it also has its own experimental **Multi-Monitor Render**.

What is known:
- With Surround, BeamNG spans all three monitors at the combined resolution; Multi-Monitor Render is kept off.
- BeamNG's own Multi-Monitor Render documentation asks for three identical monitors, Surround/Eyefinity off, and "Borderless" mode. Community reports on recent versions (0.39.x) say **Borderless clamps the window to a single monitor**, and **Window mode** is what actually spans all three; Multi-Monitor Render then splits the spanning window into three views. (This is why BeamNG's own docs are disputed even without the DSR trick.)
- The DSR custom mode only exists as a Windows display mode on each monitor. It does not merge monitors.

What to try with the custom 7680×1440 mode (no Surround):
1. Launch BeamNG in **Window** or **Borderless** mode (whichever spans your desktop) at **7680×1440**. Fullscreen won't span — exclusive fullscreen renders one super-wide frame and downscales it onto one physical monitor.
2. In **Options → Display**, set the combined resolution if the game doesn't pick it up automatically, and apply.
3. Optionally tick **Multi-Monitor Render** and use its FOV controls; if it slices a single panel or doesn't span, untick it and use the single spanning image with an adjusted FOV.
4. If Window mode spans but has a title bar / taskbar visible, a borderless-window tool can strip it (not included in this repo).

If you get it working, please open an issue/PR with your BeamNG version and exact display settings so this section can be upgraded to ✅.

---

## Other sims — generic guidance

1. **Create the mode first** with `Invoke-DsrTripleSetup.ps1` (game-agnostic, done once per monitor setup).
2. **Look for the combined resolution in the game's display options** (e.g. 7680×1440). If it's missing, the game may cache display modes — restart it, or edit its config file to the combined resolution.
3. **Use Borderless / Windowed**, never exclusive fullscreen, so the game's window spans the three physical monitors. The DSR mode is only a resolution choice for the window; it does not merge displays at the driver level.
4. **Decide what "triple screen" means for that title:**
   - **Native multi-view** (independent rendering per screen, with bezel/angle/FOV settings): configure it like RaceRoom. Games known to implement their own triple rendering include Automobilista 2, rFactor 2, Le Mans Ultimate, iRacing and others — whether they work without Surround via this trick varies and is **untested** here.
   - **Single wide image only** (typical Surround title): you get one 48:9 picture stretched across three panels. Set the in-game FOV wide enough to be usable; the side panels will show stretched perspective. This is the same visual model as Surround (minus bezel correction), without needing Surround.
5. **FOV:** for a single wide image, use the game's horizontal/vertical FOV setting or its FOV calculator. For native multi-view, enter the per-screen measurements the game asks for (panel width/height, bezel, eye distance, side angle). A useful starting point for the vertical FOV of a screen is `2·atan((panelHeight/2) / eyeDistance)`.
6. **Editing game config files:** locate the real settings file in the user's Documents/AppData/install directory, back it up, confirm the field names from the user's own file, and note whether the game must be closed. Prefer the game's UI/settings if it accepts the resolution directly. Don't blindly apply field names from another game.

---

## Contributor template (tested setups)

Copy this into an issue or PR when reporting a working (or failing) setup:

```
Sim + version:
Windows version:
GPU + driver version:
Monitors: (e.g. 3 x 2560x1440, model)
Layout: (side by side, angles)
Custom DSR resolution: (e.g. 7680x1440, smoothness 0)
In-game display mode: (Borderless / Window / Fullscreen)
Multi-view / triple-screen feature used:
Config file edited (path + fields):
Result: works / partial / fails
Notes:
```

---

[Back to README](../README.md)
