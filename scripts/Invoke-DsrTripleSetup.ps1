<#
.SYNOPSIS
    Create a custom NVIDIA DSR resolution (e.g. a fake 7680x1440 triple-wide mode)
    WITHOUT NVIDIA Surround, using the registry method.

.DESCRIPTION
    Writes a legacy "v1" SmoothScalingData blob to every NVIDIA monitor key in
    HKLM\SYSTEM\CurrentControlSet\Services\nvlddmkm\State\DisplayDatabase, then
    restarts the GPU with pnputil so the driver picks it up. Current NVIDIA
    drivers still accept this blob format.

    Safety:
      * DRY RUN BY DEFAULT. Nothing is written without -Apply.
      * A timestamped backup of the DisplayDatabase key is exported before any write.
      * The registry write runs as LOCAL SYSTEM via a temporary scheduled task,
        because the driver keys deny write access even to elevated Administrators.
      * The blob length is asserted to be exactly 132 bytes.

.PARAMETER Resolution
    Desired custom resolution as WIDTHxHEIGHT (e.g. 7680x1440).
    Default: if all active NVIDIA displays have the same height, the sum of their
    widths x that height (i.e. a triple-wide mode for 3 identical monitors).

.PARAMETER NativeResolution
    Resolution of ONE physical monitor as WIDTHxHEIGHT (e.g. 2560x1440).
    Default: auto-detected from the active NVIDIA displays.

.PARAMETER Smoothness
    DSR smoothness 0-100 (0 = sharpest, no downsampling blur). Default 0.

.PARAMETER MonitorKeys
    Optional explicit monitor key names (child keys under DisplayDatabase).
    Default: every key in DisplayDatabase that has a populated SmoothScalingData.
    These keys are shared by all monitor models; writing to stale keys is harmless.

.PARAMETER GpuInstanceId
    Optional PCI instance id(s) of the NVIDIA GPU to restart for the change to
    activate. Default: every display device whose Service is nvlddmkm.

.PARAMETER Apply
    Actually write the registry and restart the GPU. Without it: dry run.

.PARAMETER NoGpuToggle
    Write the registry only; reboot later to activate instead of restarting the GPU
    now (no screen blink).

.PARAMETER WorkDir
    Folder for the backup, temporary task files and logs.
    Default: %LOCALAPPDATA%\TripleDSR

.PARAMETER RestoreBackup
    Path to a DisplayDatabase_backup_*.reg exported by this script (in WorkDir\backups).
    Instead of creating a mode, restores that backup (the original DSR state) as
    LOCAL SYSTEM and restarts the GPU. Combine with -Apply; -NoGpuToggle skips the
    GPU restart (reboot instead).

.EXAMPLE
    # Dry run with auto-detection
    .\Invoke-DsrTripleSetup.ps1

.EXAMPLE
    # Restore the original DSR state from a backup (dry run first, then -Apply)
    .\Invoke-DsrTripleSetup.ps1 -RestoreBackup "$env:LOCALAPPDATA\TripleDSR\backups\DisplayDatabase_backup_20260101_120000.reg" -Apply

.EXAMPLE
    # Apply a 7680x1440 mode for 2560x1440 monitors (auto-detected)
    .\Invoke-DsrTripleSetup.ps1 -Apply

.EXAMPLE
    # Explicit values, write only (reboot to activate)
    .\Invoke-DsrTripleSetup.ps1 -NativeResolution 2560x1440 -Resolution 7680x1440 -Apply -NoGpuToggle
#>
[CmdletBinding()]
param(
    [string]$Resolution,
    [string]$NativeResolution,
    [ValidateRange(0, 100)][int]$Smoothness = 0,
    [string[]]$MonitorKeys,
    [string[]]$GpuInstanceId,
    [switch]$Apply,
    [switch]$NoGpuToggle,
    [string]$WorkDir = (Join-Path $env:LOCALAPPDATA 'TripleDSR'),
    [string]$RestoreBackup
)

$ErrorActionPreference = 'Stop'
$regBase    = 'SYSTEM\CurrentControlSet\Services\nvlddmkm\State\DisplayDatabase'
$regBaseHklm = "HKLM\$regBase"
$regBasePs  = "HKLM:\$regBase"

# ------------------------------------------------------------------ helpers
function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function ConvertTo-Resolution([string]$Text, [string]$What) {
    if ($Text -notmatch '^\s*(\d+)\s*[xX×]\s*(\d+)\s*$') {
        throw "Invalid $What '$Text'. Expected WIDTHxHEIGHT, e.g. 7680x1440."
    }
    return [pscustomobject]@{ W = [int]$Matches[1]; H = [int]$Matches[2] }
}

# Read-only display queries. Methods return empty arrays when Windows refuses
# display enumeration in the current session (non-interactive/service context).
$displayQuerySrc = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class DisplayQuery {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct DISPLAY_DEVICE {
        public int cb;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
        public uint StateFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
    }
    [DllImport("user32.dll", CharSet = CharSet.Ansi)]
    static extern bool EnumDisplayDevicesA(string lpDevice, uint iDevNum, ref DISPLAY_DEVICE lpDisplayDevice, uint dwFlags);
    [DllImport("user32.dll", EntryPoint = "EnumDisplaySettingsExA", CharSet = CharSet.Ansi)]
    static extern bool EnumDisplaySettingsEx(string lpszDeviceName, int iModeNum, IntPtr lpDevMode, uint dwFlags);
    [DllImport("kernel32.dll", EntryPoint = "RtlZeroMemory")]
    static extern void ZeroMemory(IntPtr dest, UIntPtr size);

    // Returns "\\\\.\\DISPLAYn|Adapter friendly name" for displays attached to the desktop.
    public static string[] ActiveAdapters() {
        var list = new List<string>();
        uint i = 0;
        while (true) {
            DISPLAY_DEVICE dd = new DISPLAY_DEVICE();
            dd.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
            if (!EnumDisplayDevicesA(null, i, ref dd, 0)) break;
            if ((dd.StateFlags & 1) != 0) list.Add(dd.DeviceName + "|" + dd.DeviceString);
            i++;
        }
        return list.ToArray();
    }
    // Current desktop mode of a display: {width, height, refresh} or {0,0,0}.
    public static int[] CurrentMode(string dev) {
        IntPtr buf = Marshal.AllocHGlobal(256);
        try {
            ZeroMemory(buf, (UIntPtr)256);
            Marshal.WriteInt16(buf, 36, (short)156);
            if (!EnumDisplaySettingsEx(dev, -1, buf, 0)) return new int[] { 0, 0, 0 };
            return new int[] {
                Marshal.ReadInt32(buf, 108), Marshal.ReadInt32(buf, 112), Marshal.ReadInt32(buf, 120)
            };
        } finally { Marshal.FreeHGlobal(buf); }
    }
    // Every mode of a display as "WxH@refresh"; empty when enumeration is unavailable.
    public static string[] AllModes(string dev) {
        var list = new List<string>();
        IntPtr buf = Marshal.AllocHGlobal(256);
        try {
            for (int i = 0; i < 4096; i++) {
                ZeroMemory(buf, (UIntPtr)256);
                Marshal.WriteInt16(buf, 36, (short)156);
                if (!EnumDisplaySettingsEx(dev, i, buf, 0)) break;
                list.Add(Marshal.ReadInt32(buf, 108) + "x" + Marshal.ReadInt32(buf, 112) + "@" + Marshal.ReadInt32(buf, 120));
            }
        } finally { Marshal.FreeHGlobal(buf); }
        return list.ToArray();
    }
}
'@

function Initialize-DisplayQuery {
    if (-not ('DisplayQuery' -as [type])) {
        Add-Type -TypeDefinition $displayQuerySrc -ErrorAction Stop
    }
}

function Get-MonitorKeysFromRegistry {
    # reg.exe is used because elevated Administrators can read the key this way
    # (the PowerShell registry provider can be denied).
    $output = & reg query $regBaseHklm /s 2>$null
    if ($LASTEXITCODE -ne 0) { throw "Could not read $regBaseHklm (access denied). Run from an elevated PowerShell." }
    $keys = New-Object System.Collections.Generic.List[string]
    $current = $null
    foreach ($line in $output) {
        if ($line -match ('^HKEY_LOCAL_MACHINE\\.*DisplayDatabase\\([^\\]+)\s*$')) {
            $current = $Matches[1]
        } elseif ($current -and $line -match '^\s+SmoothScalingData\s+REG_BINARY') {
            if (-not $keys.Contains($current)) { $keys.Add($current) }
        }
    }
    return @($keys)
}

# ------------------------------------------------------------------ restore mode
if ($RestoreBackup) {
    if (-not (Test-Path -LiteralPath $RestoreBackup)) { throw "Backup file not found: $RestoreBackup" }
    $RestoreBackup = (Resolve-Path -LiteralPath $RestoreBackup).Path
    $isAdmin = Test-Admin
    if (-not $GpuInstanceId -and -not $NoGpuToggle) {
        $GpuInstanceId = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue |
            Where-Object { $_.Service -eq 'nvlddmkm' -and $_.InstanceId -like 'PCI\*' } |
            ForEach-Object { $_.InstanceId })
    }
    Write-Host ''
    Write-Host '=== Restore plan ==='
    Write-Host "  Import as LOCAL SYSTEM : $RestoreBackup"
    if ($NoGpuToggle) { Write-Host '  GPU restart            : skipped (-NoGpuToggle); reboot to activate.' }
    else {
        Write-Host '  GPU restart target(s)  :'
        @($GpuInstanceId) | ForEach-Object { Write-Host "    $_" }
    }
    if (-not $Apply) {
        Write-Host ''
        Write-Host 'DRY RUN - nothing was changed. Re-run with -Apply to restore the backup.'
        if (-not $isAdmin) { Write-Host 'Note: applying needs an elevated PowerShell (Run as Administrator).' }
        return
    }
    if (-not $isAdmin) { throw 'Applying needs an elevated PowerShell (right-click PowerShell > Run as Administrator).' }
    if (-not $NoGpuToggle -and (-not $GpuInstanceId -or @($GpuInstanceId).Count -eq 0)) {
        throw 'No NVIDIA display device (Service = nvlddmkm) found to restart. Use -NoGpuToggle and reboot instead.'
    }
    New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
    $childPath = Join-Path $WorkDir 'restore_child.ps1'
    $childLog  = Join-Path $WorkDir 'restore_child.log'
    $toggleLines = ''
    if (-not $NoGpuToggle) {
        foreach ($g in @($GpuInstanceId)) {
            $toggleLines += "Add-Content `$log 'restarting GPU: $g'`r`n"
            $toggleLines += "`$o = & pnputil /disable-device '$g' 2>&1; `$o | ForEach-Object { Add-Content `$log `"  disable: `$_`" }`r`n"
            $toggleLines += "Start-Sleep -Seconds 8`r`n"
            $toggleLines += "`$o = & pnputil /enable-device '$g' 2>&1; `$o | ForEach-Object { Add-Content `$log `"  enable: `$_`" }`r`n"
            $toggleLines += "Start-Sleep -Seconds 10`r`n"
        }
    }
    $child = @'
$ErrorActionPreference = 'Continue'
$log = '__LOG__'
Set-Content -Path $log -Value "=== started $(Get-Date) as $(whoami) ==="
$out = & reg import '__BACKUP__' 2>&1
$importExit = $LASTEXITCODE
$out | ForEach-Object { Add-Content $log "  $_" }
if ($importExit -ne 0) { Add-Content $log "IMPORT FAILED (exit $importExit)" }
else {
    Add-Content $log "IMPORT OK"
    __TOGGLE__
}
Add-Content $log "=== done $(Get-Date) ==="
'@
    $child = $child.Replace('__LOG__', $childLog.Replace("'", "''")).Replace('__BACKUP__', $RestoreBackup.Replace("'", "''")).Replace('__TOGGLE__', $toggleLines.TrimEnd())
    Set-Content -Path $childPath -Value $child -Encoding UTF8
    Remove-Item $childLog -ErrorAction SilentlyContinue
    $task = 'TripleDsrRestore_' + (Get-Random)
    $action = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$childPath`""
    & schtasks /create /tn $task /tr $action /sc once /st 23:59 /ru SYSTEM /rl HIGHEST /f | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the temporary SYSTEM scheduled task.' }
    & schtasks /run /tn $task | Out-Null
    if ($NoGpuToggle) {
        Write-Host 'Restoring the display database as LOCAL SYSTEM...'
    } else {
        Write-Host 'Restoring the display database as LOCAL SYSTEM and restarting the GPU (screens may go black for ~10 seconds)...'
    }
    $deadline = (Get-Date).AddSeconds(150)
    while ((Get-Date) -lt $deadline) {
        if ((Test-Path $childLog) -and ((Get-Content -Raw $childLog -ErrorAction SilentlyContinue) -match '=== done')) { break }
        Start-Sleep -Seconds 2
    }
    $logText = Get-Content -Raw $childLog -ErrorAction SilentlyContinue
    if ($logText) { $logText.Trim() | Write-Host }
    & schtasks /delete /tn $task /f | Out-Null
    if (-not $logText -or $logText -notmatch '=== done') { throw 'The SYSTEM restore task did not finish in time. Check the backup and re-run.' }
    if ($logText -match 'IMPORT FAILED') { throw 'Restoring the registry backup failed - see the log above.' }
    Write-Host ''
    Write-Host 'Original DSR state restored from backup.'
    return
}

# ------------------------------------------------------------------ 1. detect hardware
Initialize-DisplayQuery
$active = @([DisplayQuery]::ActiveAdapters() | ForEach-Object {
    $parts = $_ -split '\|', 2
    [pscustomobject]@{ Device = $parts[0]; Adapter = $parts[1] }
})
$nvidia = @($active | Where-Object { $_.Adapter -match 'NVIDIA' })
$other  = @($active | Where-Object { $_.Adapter -notmatch 'NVIDIA' })

Write-Host '=== Active displays ==='
foreach ($a in $active) {
    $mode = [DisplayQuery]::CurrentMode($a.Device)
    $modeText = if ($mode[0] -gt 0) { "current $($mode[0])x$($mode[1]) @ $($mode[2]) Hz" } else { 'current mode unknown' }
    Write-Host ("  {0}  {1}  ({2})" -f $a.Device, $a.Adapter, $modeText)
}
if ($other.Count -gt 0) {
    Write-Warning ("Display(s) not on an NVIDIA GPU cannot be part of a DSR mode: " + (($other | ForEach-Object { "$($_.Device) ($($_.Adapter))" }) -join ', '))
}
if ($nvidia.Count -eq 0) { throw 'No active display found on an NVIDIA GPU.' }

# ------------------------------------------------------------------ 2. native + desired resolution
$modes = @($nvidia | ForEach-Object { $m = [DisplayQuery]::CurrentMode($_.Device); [pscustomobject]@{ W = $m[0]; H = $m[1] } })
$modesKnown = (@($modes | Where-Object { $_.W -gt 0 }).Count -eq $modes.Count)

# native = one physical monitor
if ($NativeResolution) {
    $native = ConvertTo-Resolution $NativeResolution 'NativeResolution'
} elseif ($modesKnown) {
    $distinct = @($modes | Sort-Object W, H -Unique)
    if ($distinct.Count -ne 1) {
        throw ("Active NVIDIA displays have different current modes ({0}). Pass -NativeResolution WxH for one monitor." -f (($modes | ForEach-Object { "$($_.W)x$($_.H)" }) -join ', '))
    }
    $native = [pscustomobject]@{ W = $distinct[0].W; H = $distinct[0].H }
} else {
    throw 'Could not read current display modes in this session. Pass -NativeResolution WxH (e.g. 2560x1440).'
}

# desired = explicit, or span of all active NVIDIA displays when they share a height
if ($Resolution) {
    $desired = ConvertTo-Resolution $Resolution 'Resolution'
} elseif ($modesKnown -and $nvidia.Count -ge 2 -and @($modes | Sort-Object H -Unique).Count -eq 1) {
    $desired = [pscustomobject]@{ W = ($modes | Measure-Object -Property W -Sum).Sum; H = $modes[0].H }
} else {
    throw 'Pass -Resolution WxH (e.g. 7680x1440). It could not be inferred from the active displays.'
}

# ------------------------------------------------------------------ 3. build the 132-byte v1 blob
$multX = [int][Math]::Round($desired.W / $native.W * 10000)
$multY = [int][Math]::Round($desired.H / $native.H * 10000)
if ($multX -lt 10000 -or $multY -lt 10000) { throw 'Custom DSR is for super-resolutions: the desired resolution must be >= the native resolution on both axes.' }
if ($multX -gt 65535 -or $multY -gt 65535)   { throw 'Unsupported scale: each axis can be at most 6.5535x the native resolution.' }
if ([Math]::Abs($multX - ($desired.W / $native.W * 10000)) -gt 1 -or [Math]::Abs($multY - ($desired.H / $native.H * 10000)) -gt 1) {
    Write-Warning 'The scale is not exactly representable; the resulting mode may differ slightly from the requested resolution.'
}

function Get-MultiplierBytes([int]$Mult) {
    $h = $Mult.ToString('x4')
    $b = New-Object byte[] 4
    $b[0] = [Convert]::ToByte($h.Substring(2, 2), 16)
    $b[1] = [Convert]::ToByte($h.Substring(0, 2), 16)
    return $b
}

# Header: version=1, smoothness, slotsUsed=1. Then 10 slots of 12 bytes:
#   u16 LE multiplierX, u16 zero, u16 LE multiplierY, u16 zero, u32 zero.
$header = [byte[]](1, 0, 0, 0, $Smoothness, 0, 0, 0, 1, 0, 0, 0)
$zero4  = [byte[]](0, 0, 0, 0)
$zero12 = New-Object byte[] 12
$blob = New-Object System.Collections.Generic.List[byte]
$blob.AddRange($header)
$blob.AddRange([byte[]](Get-MultiplierBytes $multX))
$blob.AddRange([byte[]](Get-MultiplierBytes $multY))
$blob.AddRange($zero4)
for ($i = 0; $i -lt 9; $i++) { $blob.AddRange($zero12) }
if ($blob.Count -ne 132) { throw "Internal error: blob is $($blob.Count) bytes, expected 132." }
$blobBytes = [byte[]]$blob.ToArray()
$hex = ($blobBytes | ForEach-Object { $_.ToString('x2') }) -join ','

# ------------------------------------------------------------------ 4. detect monitor keys + GPU
$isAdmin = Test-Admin
$keysNote = ''
if ($MonitorKeys) {
    # tolerate "KEY1,KEY2" passed as a single string (e.g. via powershell.exe -File)
    $MonitorKeys = @($MonitorKeys | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().Trim('"') } | Where-Object { $_ })
}
if (-not $MonitorKeys) {
    try {
        $MonitorKeys = @(Get-MonitorKeysFromRegistry)
    } catch {
        if ($Apply) { throw "Cannot enumerate monitor keys: $($_.Exception.Message)" }
        $keysNote = ' (not enumerated: run elevated or pass -MonitorKeys)'
    }
}
if (-not $GpuInstanceId -and -not $NoGpuToggle) {
    $GpuInstanceId = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue |
        Where-Object { $_.Service -eq 'nvlddmkm' -and $_.InstanceId -like 'PCI\*' } |
        ForEach-Object { $_.InstanceId })
}

Write-Host ''
Write-Host '=== Plan ==='
Write-Host ("  Resolution : {0}x{1}  (scale {2}x horizontal, {3}x vertical)" -f $desired.W, $desired.H, ($multX / 10000), ($multY / 10000))
Write-Host ("  Native     : {0}x{1} per monitor" -f $native.W, $native.H)
Write-Host ("  Smoothness : {0}%" -f $Smoothness)
Write-Host ("  Monitor keys ({0}){1}:" -f @($MonitorKeys).Count, $keysNote)
@($MonitorKeys) | ForEach-Object { Write-Host "    $_" }
if ($NoGpuToggle) {
    Write-Host '  GPU restart: skipped (-NoGpuToggle); a reboot is needed to activate.'
} else {
    Write-Host '  GPU restart target(s):'
    @($GpuInstanceId) | ForEach-Object { Write-Host "    $_" }
}
Write-Host "  Blob (132 bytes): $hex"

if (-not $Apply) {
    Write-Host ''
    Write-Host 'DRY RUN - nothing was changed. Run again with -Apply to apply.'
    if (-not $isAdmin) { Write-Host 'Note: applying needs an elevated PowerShell (Run as Administrator).' }
    return
}

# ------------------------------------------------------------------ 5. apply
if (-not $isAdmin) { throw 'Applying needs an elevated PowerShell (right-click PowerShell > Run as Administrator).' }
if (-not $MonitorKeys -or @($MonitorKeys).Count -eq 0) { throw 'No monitor keys with SmoothScalingData were found.' }
if (-not $NoGpuToggle -and (-not $GpuInstanceId -or @($GpuInstanceId).Count -eq 0)) {
    throw 'No NVIDIA display device (Service = nvlddmkm) found to restart. Use -NoGpuToggle and reboot instead.'
}

New-Item -ItemType Directory -Force -Path (Join-Path $WorkDir 'backups') | Out-Null

# Backup first
$stamp  = Get-Date -Format 'yyyyMMdd_HHmmss'
$backup = Join-Path $WorkDir "backups\DisplayDatabase_backup_$stamp.reg"
& reg export $regBaseHklm $backup /y | Out-Null
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $backup)) { throw 'Registry backup failed - nothing was written.' }
Write-Host ''
Write-Host "Backup saved: $backup"

# The write has to happen as LOCAL SYSTEM: the driver keys deny Admin writes.
$paramsPath = Join-Path $WorkDir 'apply_params.json'
$childPath  = Join-Path $WorkDir 'apply_child.ps1'
$childLog   = Join-Path $WorkDir 'apply_child.log'
$params = @{
    base   = $regBasePs
    blob   = $blobBytes
    keys   = @($MonitorKeys)
    gpu    = @($GpuInstanceId)
    toggle = (-not $NoGpuToggle)
}
$params | ConvertTo-Json -Depth 4 | Set-Content -Path $paramsPath -Encoding UTF8

$child = @'
$ErrorActionPreference = 'Continue'
$p   = Get-Content -Raw '__PARAMS__' | ConvertFrom-Json
$log = '__LOG__'
Set-Content -Path $log -Value "=== started $(Get-Date) as $(whoami) ==="
$data = [byte[]]$p.blob
if ($data.Count -ne 132) { Add-Content $log "ABORT: blob has $($data.Count) bytes"; exit 1 }
foreach ($k in $p.keys) {
    try {
        Set-ItemProperty -Path "$($p.base)\$k" -Name SmoothScalingData -Value $data -Type Binary -ErrorAction Stop
        $v = (Get-ItemProperty -Path "$($p.base)\$k" -Name SmoothScalingData).SmoothScalingData
        if ($v.Count -ne 132) { Add-Content $log "MISMATCH $k : read back $($v.Count) bytes" }
        else { Add-Content $log "OK $k : 132 bytes written and read back" }
    } catch { Add-Content $log "FAIL $k : $($_.Exception.Message)" }
}
if ($p.toggle) {
    foreach ($g in $p.gpu) {
        Add-Content $log "restarting GPU $g"
        $o = & pnputil /disable-device "$g" 2>&1; $o | ForEach-Object { Add-Content $log "  disable: $_" }
        Start-Sleep -Seconds 8
        $o = & pnputil /enable-device "$g" 2>&1; $o | ForEach-Object { Add-Content $log "  enable: $_" }
        Start-Sleep -Seconds 10
    }
}
Add-Content $log "=== done $(Get-Date) ==="
'@
$q = { param($s) $s.Replace("'", "''") }
$child = $child.Replace('__PARAMS__', (& $q $paramsPath)).Replace('__LOG__', (& $q $childLog))
Set-Content -Path $childPath -Value $child -Encoding UTF8

Remove-Item $childLog -ErrorAction SilentlyContinue
$task = 'TripleDsrSetup_' + (Get-Random)
$action = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$childPath`""
& schtasks /create /tn $task /tr $action /sc once /st 23:59 /ru SYSTEM /rl HIGHEST /f | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Could not create the temporary SYSTEM scheduled task.' }
& schtasks /run /tn $task | Out-Null

if ($NoGpuToggle) {
    Write-Host 'Writing registry as LOCAL SYSTEM...'
} else {
    Write-Host 'Writing registry as LOCAL SYSTEM and restarting the GPU (screens may go black for ~10 seconds)...'
}
$deadline = (Get-Date).AddSeconds(150)
while ((Get-Date) -lt $deadline) {
    if ((Test-Path $childLog) -and ((Get-Content -Raw $childLog -ErrorAction SilentlyContinue) -match '=== done')) { break }
    Start-Sleep -Seconds 2
}
$logText = Get-Content -Raw $childLog -ErrorAction SilentlyContinue
if ($logText) { $logText.Trim() | Write-Host }
& schtasks /delete /tn $task /f | Out-Null

if (-not $logText -or $logText -notmatch '=== done') { throw 'The SYSTEM task did not finish in time. Check the task/log and re-run.' }
if ($logText -match 'FAIL|MISMATCH|ABORT') { throw 'One or more registry writes failed - see the log above.' }

if ($NoGpuToggle) {
    Write-Host ''
    Write-Host "Registry written. Reboot Windows to activate the $($desired.W)x$($desired.H) mode."
} else {
    Write-Host ''
    Write-Host '=== Verification ==='
    $all = @($nvidia | ForEach-Object { [DisplayQuery]::AllModes($_.Device) })
    $unique = @($all | Sort-Object -Unique)
    if ($unique.Count -eq 0) {
        Write-Host "Could not enumerate display modes from this session. Check Settings > System > Display: $($desired.W)x$($desired.H) should be available (do NOT set the desktop to it)."
    } elseif (@($unique | Where-Object { $_ -like "$($desired.W)x$($desired.H)@*" }).Count -gt 0) {
        Write-Host "SUCCESS: $($desired.W)x$($desired.H) now exists as a display mode."
        Write-Host 'Do NOT set the Windows desktop to it - it is meant to be selected by a game.'
    } else {
        Write-Host "The mode $($desired.W)x$($desired.H) is not listed yet. Reboot Windows and check again; if it is still missing, see Troubleshooting in the README."
    }
}
