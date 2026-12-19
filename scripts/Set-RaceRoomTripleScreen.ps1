<#
.SYNOPSIS
    Configure RaceRoom Racing Experience for native triple-screen rendering from
    real-world measurements (or import them from Automobilista 2).

.DESCRIPTION
    Edits Documents\My Games\SimBin\RaceRoom Racing Experience\UserData\graphics_options.xml:
      screenWidth / screenHeight       = combined triple resolution (e.g. 7680x1440)
      tripleScreen                     = true
      distanceToScreen                 = eye-to-centre-screen distance, cm
      eyeHeightOffset                  = gaze vertical offset from screen centre, cm
      screenSizeMiddle/Left/Right      = screen diagonal, cm
      screenBezelMiddle/Left/Right     = bezel width per side, cm
      screenAngleLeft/Right            = side-screen angle from forward, degrees
      tripleScreenSeparateSizes        = false
      fovScale                         = vertical FOV / 40 (RaceRoom's triple-screen base FOV)

    The physical geometry comes from -FromAms2 (reads the rig measurements you
    already entered in Automobilista 2's triplescreensettings.xml) or from explicit
    parameters (-PanelWidthCm/-PanelHeightCm, or -DiagonalInch + -AspectRatio).
    The vertical FOV is computed from panel height and eye distance, and the
    equidistant-rig screen angle from panel width and eye distance.

    Safety:
      * DRY RUN BY DEFAULT. Nothing is written without -Apply.
      * RaceRoom must be closed.
      * Existing config is backed up next to the file before writing.

.PARAMETER ConfigPath
    RaceRoom graphics_options.xml. Default: Documents\My Games\SimBin\RaceRoom
    Racing Experience\UserData\graphics_options.xml (Documents resolved properly,
    including OneDrive-redirected folders).

.PARAMETER FromAms2
    Read panel size, bezels, eye distance, vertical offset and screen angles from
    Automobilista 2's triplescreensettings.xml. Explicit parameters still override.

.PARAMETER Ams2ConfigPath
    Path to AMS2 triplescreensettings.xml. Default: Documents\Automobilista 2\
    triplescreensettings.xml

.PARAMETER PanelWidthCm
    Active panel width of ONE monitor in cm (excluding bezels), e.g. 71.0.

.PARAMETER PanelHeightCm
    Active panel height of ONE monitor in cm (excluding bezels), e.g. 39.5.

.PARAMETER DiagonalInch
    Alternative to panel width/height: visible panel diagonal in inches (e.g. 27).

.PARAMETER AspectRatio
    With -DiagonalInch: panel aspect ratio, e.g. 16:9, 21:9, 32:9. Default 16:9.

.PARAMETER BezelCm
    Bezel width of one side, in cm (e.g. 0.58 for 5.8 mm bezels). Default: from AMS2,
    otherwise 0.

.PARAMETER AngleDeg
    Physical angle of each side screen from forward, in degrees (e.g. 45 or 60).
    Default: from AMS2; otherwise the computed equidistant angle.

.PARAMETER EyeDistanceCm
    Distance from your eyes to the centre of the centre screen, in cm (e.g. 65).

.PARAMETER EyeHeightOffsetCm
    Vertical offset of your gaze from screen centre, in cm (positive = up).
    Default: from AMS2, otherwise 0.

.PARAMETER Resolution
    Combined triple resolution as WIDTHxHEIGHT (e.g. 7680x1440).
    Default: 3x the current config's single-screen resolution when tripleScreen is
    false; otherwise the existing combined resolution is kept.

.PARAMETER Apply
    Write the changes. Without it: dry run (prints the plan).

.PARAMETER SkipProcessCheck
    Do not refuse to run while RaceRoom is running (for editing a copy/config path).

.EXAMPLE
    # Dry run using the rig measurements already saved by Automobilista 2
    .\Set-RaceRoomTripleScreen.ps1 -FromAms2

.EXAMPLE
    # Configure RaceRoom from AMS2 measurements and set the triple resolution
    .\Set-RaceRoomTripleScreen.ps1 -FromAms2 -Resolution 7680x1440 -Apply

.EXAMPLE
    # Manual measurements: 27" 16:9 panels, 6 mm bezels, 60 degree side angle, 70 cm away
    .\Set-RaceRoomTripleScreen.ps1 -DiagonalInch 27 -AspectRatio 16:9 -BezelCm 0.6 -AngleDeg 60 -EyeDistanceCm 70 -Resolution 7680x1440 -Apply
#>
[CmdletBinding()]
param(
    [string]$ConfigPath,
    [switch]$FromAms2,
    [string]$Ams2ConfigPath,
    [double]$PanelWidthCm = 0,
    [double]$PanelHeightCm = 0,
    [double]$DiagonalInch = 0,
    [string]$AspectRatio = '16:9',
    [double]$BezelCm = -1,
    [double]$AngleDeg = -1,
    [double]$EyeDistanceCm = 0,
    [double]$EyeHeightOffsetCm = 0,
    [string]$Resolution,
    [switch]$Apply,
    [switch]$SkipProcessCheck
)

$ErrorActionPreference = 'Stop'
$inv = [System.Globalization.CultureInfo]::InvariantCulture

function ConvertTo-Resolution([string]$Text) {
    if ($Text -notmatch '^\s*(\d+)\s*[xX×]\s*(\d+)\s*$') {
        throw "Invalid -Resolution '$Text'. Expected WIDTHxHEIGHT, e.g. 7680x1440."
    }
    return [pscustomobject]@{ W = [int]$Matches[1]; H = [int]$Matches[2] }
}

function Format-F8([double]$Value) { return $Value.ToString('0.00000000', $inv) }

function Get-XmlField([string]$Text, [string]$Name) {
    $pattern = '(?s)<' + [regex]::Escape($Name) + '\b[^>]*>([^<]*)</' + [regex]::Escape($Name) + '>'
    $m = [regex]::Match($Text, $pattern)
    if ($m.Success) { return $m.Groups[1].Value } else { return $null }
}

function Set-XmlField([string]$Text, [string]$Name, [string]$Value) {
    $pattern = '(?s)(<' + [regex]::Escape($Name) + '\b[^>]*>)([^<]*)(</' + [regex]::Escape($Name) + '>)'
    $m = [regex]::Match($Text, $pattern)
    if (-not $m.Success) {
        throw "Field '$Name' was not found in the RaceRoom config - the file format may have changed. Nothing was written."
    }
    return $Text.Remove($m.Index, $m.Length).Insert($m.Index, $m.Groups[1].Value + $Value + $m.Groups[3].Value)
}

# ------------------------------------------------------------------ 1. config file
if (-not $ConfigPath) {
    $docs = [Environment]::GetFolderPath('MyDocuments')
    $ConfigPath = Join-Path $docs 'My Games\SimBin\RaceRoom Racing Experience\UserData\graphics_options.xml'
}
if (-not (Test-Path -LiteralPath $ConfigPath)) {
    throw "RaceRoom config not found: $ConfigPath`nLaunch RaceRoom once so it creates the file, or pass -ConfigPath."
}
$ConfigPath = (Resolve-Path -LiteralPath $ConfigPath).Path

if (-not $SkipProcessCheck) {
    $running = @(Get-Process -Name 'RRRE*' -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) {
        throw 'RaceRoom is running. Close it first so it cannot overwrite the config when exiting.'
    }
}

$text = Get-Content -Raw -LiteralPath $ConfigPath
$curW = [int](Get-XmlField $text 'screenWidth')
$curH = [int](Get-XmlField $text 'screenHeight')
$curTriple = (Get-XmlField $text 'tripleScreen') -eq 'true'
$curWindowMode = Get-XmlField $text 'windowMode'
$curFov = Get-XmlField $text 'fovScale'

# ------------------------------------------------------------------ 2. geometry
$ams = $null
if ($FromAms2) {
    if (-not $Ams2ConfigPath) {
        $Ams2ConfigPath = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Automobilista 2\triplescreensettings.xml'
    }
    if (-not (Test-Path -LiteralPath $Ams2ConfigPath)) {
        throw "AMS2 triple-screen config not found: $Ams2ConfigPath`nSet up triple screens in Automobilista 2 first, pass -Ams2ConfigPath, or use explicit measurement parameters."
    }
    [xml]$amsXml = Get-Content -Raw -LiteralPath $Ams2ConfigPath
    $dataNode = $amsXml.SelectSingleNode("//data[@class='TripleScreenConfigData']")
    if (-not $dataNode) { throw "No TripleScreenConfigData found in $Ams2ConfigPath" }
    $cNode = $dataNode.SelectSingleNode("prop[@name='CentreScreen']")
    $lNode = $dataNode.SelectSingleNode("prop[@name='LeftScreen']")
    $rNode = $dataNode.SelectSingleNode("prop[@name='RightScreen']")
    if (-not $cNode) { throw "CentreScreen entry missing in $Ams2ConfigPath" }
    $ams = [pscustomobject]@{
        W           = [double]$cNode.GetAttribute('physicalWidth')
        H           = [double]$cNode.GetAttribute('physicalHeight')
        EyeDistance = [double]$cNode.GetAttribute('distanceToEye')
        EyeOffset   = [double]$cNode.GetAttribute('verticalOffset')
        BezelAvg    = (@(
            $cNode.GetAttribute('bezelLeft');  $cNode.GetAttribute('bezelRight')
            $(if ($lNode) { $lNode.GetAttribute('bezelLeft') }; if ($lNode) { $lNode.GetAttribute('bezelRight') })
            $(if ($rNode) { $rNode.GetAttribute('bezelLeft') }; if ($rNode) { $rNode.GetAttribute('bezelRight') })
        ) | Where-Object { $_ -ne $null -and $_ -ne '' } | ForEach-Object { [double]$_ } | Measure-Object -Average).Average
        AngleLeft   = $(if ($lNode) { [double]$lNode.GetAttribute('angleFromForward') } else { $null })
        AngleRight  = $(if ($rNode) { [double]$rNode.GetAttribute('angleFromForward') } else { $null })
    }
}

# panel width / height
if ($PanelWidthCm -gt 0 -and $PanelHeightCm -gt 0) {
    $panelW = $PanelWidthCm; $panelH = $PanelHeightCm
} elseif ($PanelWidthCm -gt 0 -or $PanelHeightCm -gt 0) {
    throw 'Pass both -PanelWidthCm and -PanelHeightCm, or use -DiagonalInch with -AspectRatio instead.'
} elseif ($DiagonalInch -gt 0) {
    if ($AspectRatio -notmatch '^\s*([\d.]+)\s*[:xX/]\s*([\d.]+)\s*$') {
        throw "Invalid -AspectRatio '$AspectRatio'. Expected e.g. 16:9 or 21:9."
    }
    $ax = [double]$Matches[1]; $ay = [double]$Matches[2]
    $diagFromInch = $DiagonalInch * 2.54
    $panelW = $diagFromInch * $ax / [Math]::Sqrt($ax * $ax + $ay * $ay)
    $panelH = $diagFromInch * $ay / [Math]::Sqrt($ax * $ax + $ay * $ay)
} elseif ($ams) {
    $panelW = $ams.W; $panelH = $ams.H
} else {
    throw 'No panel size given. Use -FromAms2, or -PanelWidthCm and -PanelHeightCm, or -DiagonalInch with -AspectRatio.'
}
if ($panelW -le 0 -or $panelH -le 0) { throw 'Panel width and height must be greater than zero.' }

$diagCm = [Math]::Sqrt($panelW * $panelW + $panelH * $panelH)

# eye distance
if ($EyeDistanceCm -le 0) {
    if ($ams -and $ams.EyeDistance -gt 0) { $EyeDistanceCm = $ams.EyeDistance }
    else { throw 'Eye distance missing. Pass -EyeDistanceCm (distance from your eyes to the centre screen, in cm).' }
}
# vertical offset
$eyeOffsetSource = 'parameter'
if ($EyeHeightOffsetCm -eq 0 -and $ams -and $ams.EyeOffset -ne $null -and [double]$ams.EyeOffset -ne 0) {
    $EyeHeightOffsetCm = [double]$ams.EyeOffset
    $eyeOffsetSource = 'AMS2'
}
# bezel
$bezelSource = 'parameter'
if ($BezelCm -lt 0) {
    if ($ams -and $ams.BezelAvg -ge 0) { $BezelCm = [Math]::Round($ams.BezelAvg, 4); $bezelSource = 'AMS2' }
    else { $BezelCm = 0; $bezelSource = 'default 0' }
}

# angles
$equidistantAngle = 2.0 * [Math]::Atan($panelW / (2.0 * $EyeDistanceCm)) * 180.0 / [Math]::PI
if ($AngleDeg -ge 0) {
    $angleL = $AngleDeg; $angleR = $AngleDeg; $angleSource = 'parameter'
} elseif ($ams -and $ams.AngleLeft -ne $null) {
    $angleL = $ams.AngleLeft
    $angleR = if ($ams.AngleRight -ne $null) { $ams.AngleRight } else { $ams.AngleLeft }
    $angleSource = 'AMS2'
} else {
    $angleL = $equidistantAngle; $angleR = $equidistantAngle; $angleSource = 'computed equidistant angle'
}

# FOV
$vFov = 2.0 * [Math]::Atan(($panelH / 2.0) / $EyeDistanceCm) * 180.0 / [Math]::PI
$fovScale = $vFov / 40.0

# ------------------------------------------------------------------ 3. triple resolution
$resNote = ''
if ($Resolution) {
    $res = ConvertTo-Resolution $Resolution
} elseif ($curTriple) {
    $res = [pscustomobject]@{ W = $curW; H = $curH }
    $resNote = 'keeping existing triple-screen resolution from config'
} else {
    $res = [pscustomobject]@{ W = $curW * 3; H = $curH }
    $resNote = "3 x current single-screen config resolution ($curW x $curH)"
}

# ------------------------------------------------------------------ 4. plan
$changes = [ordered]@{
    screenWidth                  = [string]$res.W
    screenHeight                 = [string]$res.H
    tripleScreen                 = 'true'
    distanceToScreen             = (Format-F8 $EyeDistanceCm)
    eyeHeightOffset              = (Format-F8 $EyeHeightOffsetCm)
    screenSizeMiddle             = (Format-F8 $diagCm)
    screenSizeLeft               = (Format-F8 $diagCm)
    screenSizeRight              = (Format-F8 $diagCm)
    screenBezelMiddle            = (Format-F8 $BezelCm)
    screenBezelLeft              = (Format-F8 $BezelCm)
    screenBezelRight             = (Format-F8 $BezelCm)
    screenAngleLeft              = (Format-F8 $angleL)
    screenAngleRight             = (Format-F8 $angleR)
    tripleScreenSeparateSizes    = 'false'
    fovScale                     = (Format-F8 $fovScale)
}

# Validate every field exists before touching anything
$newText = $text
foreach ($name in $changes.Keys) { $newText = Set-XmlField $newText $name $changes[$name] }

Write-Host ''
Write-Host '=== Rig ==='
if ($ams) { Write-Host ("  Source            : AMS2 ({0})" -f $Ams2ConfigPath) }
Write-Host ("  Panel (active)    : {0:N2} x {1:N2} cm  -> diagonal {2:N2} cm" -f $panelW, $panelH, $diagCm)
Write-Host ("  Eye distance      : {0:N2} cm" -f $EyeDistanceCm)
Write-Host ("  Eye height offset : {0:N2} cm ({1})" -f $EyeHeightOffsetCm, $eyeOffsetSource)
Write-Host ("  Bezel per side    : {0:N2} cm ({1})" -f $BezelCm, $bezelSource)
Write-Host ("  Side screen angle : {0:N2} deg left / {1:N2} deg right ({2})" -f $angleL, $angleR, $angleSource)
Write-Host ("  Computed vFOV     : {0:N2} deg  -> fovScale {1:N4} (vFOV / 40)" -f $vFov, $fovScale)
Write-Host ("  Equidistant angle : {0:N2} deg (the angle that makes all three screens equally distant)" -f $equidistantAngle)
if ($vFov -lt 20 -or $vFov -gt 52) {
    Write-Warning ("vFOV {0:N1} deg is outside RaceRoom's usual 20-52 deg triple-screen range. Double-check eye distance and panel height." -f $vFov)
}
Write-Host ''
Write-Host '=== Planned changes (graphics_options.xml) ==='
Write-Host ("  Config: {0}" -f $ConfigPath)
foreach ($name in $changes.Keys) {
    $old = Get-XmlField $text $name
    if ($old -ne $changes[$name]) {
        Write-Host ("  {0,-28} {1}  ->  {2}" -f $name, $old, $changes[$name])
    } else {
        Write-Host ("  {0,-28} {1}  (unchanged)" -f $name, $old)
    }
}
Write-Host ("  Window mode (windowMode)     {0}  (left unchanged - set Display Mode to Borderless in RaceRoom)" -f $curWindowMode)
Write-Host ("  Combined resolution          {0}x{1}  {2}" -f $res.W, $res.H, $(if ($resNote) { "($resNote)" } else { '' }))

if (-not $Apply) {
    Write-Host ''
    Write-Host 'DRY RUN - nothing was changed. Re-run with -Apply to write the config.'
    return
}

# ------------------------------------------------------------------ 5. write
$stamp  = Get-Date -Format 'yyyyMMdd_HHmmss'
$backup = "$ConfigPath.bak-$stamp"
Copy-Item -LiteralPath $ConfigPath -Destination $backup -Force
[System.IO.File]::WriteAllText($ConfigPath, $newText, (New-Object System.Text.UTF8Encoding($false)))

# Read back and verify
$check = Get-Content -Raw -LiteralPath $ConfigPath
$bad = @()
foreach ($name in $changes.Keys) {
    if ((Get-XmlField $check $name) -ne $changes[$name]) { $bad += $name }
}
if ($bad.Count -gt 0) {
    Copy-Item -LiteralPath $backup -Destination $ConfigPath -Force
    throw ("Read-back verification failed for: {0}. Original config restored." -f ($bad -join ', '))
}

Write-Host ''
Write-Host "Saved. Backup: $backup"
Write-Host ("RaceRoom: screenWidth={0}, screenHeight={1}, tripleScreen=true, distanceToScreen={2}, screenSize={3}, bezel={4}, angles={5}/{6}, fovScale={7}" -f $res.W, $res.H, $changes['distanceToScreen'], $changes['screenSizeMiddle'], $changes['screenBezelMiddle'], $changes['screenAngleLeft'], $changes['screenAngleRight'], $changes['fovScale'])
