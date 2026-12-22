<#
.SYNOPSIS
    End-to-end verification for the Flutter Android app against a real phone.

.DESCRIPTION
    Fails loudly. Checks the manifest permissions, runs analyze + tests, builds
    a REAL release APK, installs it on a connected device, clears app data and
    logcat, drives the guest login through the UI, and asserts the app reached
    the dashboard against the live production backend.

.PARAMETER DeviceSerial
    adb serial to target. Defaults to the first connected device.

.PARAMETER SkipBuild
    Reuse the existing release APK instead of rebuilding (for fast re-runs).

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify_android.ps1
#>
[CmdletBinding()]
param(
    [string]$DeviceSerial = '',
    [switch]$SkipBuild,
    [string]$MirrorDir = 'C:\src\autoxak_apk',
    [string]$ArtifactDir = 'C:\Temp\autoxak_verify'
)

$ErrorActionPreference = 'Stop'
# adb prints progress on stderr, and Windows PowerShell 5.1 turns any native
# stderr line into a terminating error under 'Stop'. Run such calls with the
# preference relaxed, then restore it.
function Invoke-Native([scriptblock]$Block) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $Block } finally { $ErrorActionPreference = $previous }
}

# PowerShell's '>' writes UTF-16 and its pipeline decodes bytes as text, both of
# which corrupt a PNG. Let cmd.exe do a byte-exact redirect instead.
function Save-Screenshot([string]$Path) {
    & cmd /c "`"$adb`" -s $serial exec-out screencap -p > `"$Path`""
}
$repoRoot = Split-Path -Parent $PSScriptRoot
$mobileDir = Join-Path $repoRoot 'mobile'
$manifest = Join-Path $mobileDir 'android\app\src\main\AndroidManifest.xml'
$packageId = 'com.autoxak.mobile'
$failures = [System.Collections.Generic.List[string]]::new()

function Step([string]$name) { Write-Host "`n=== $name ===" -ForegroundColor Cyan }
function Pass([string]$msg) { Write-Host "  [PASS] $msg" -ForegroundColor Green }
function Fail([string]$msg) { Write-Host "  [FAIL] $msg" -ForegroundColor Red; $script:failures.Add($msg) }

function Resolve-Adb {
    $onPath = Get-Command adb -ErrorAction SilentlyContinue
    if ($onPath) { return $onPath.Source }
    $candidate = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
    if (Test-Path $candidate) { return $candidate }
    throw 'adb not found. Install Android platform-tools or add it to PATH.'
}

New-Item -ItemType Directory -Force -Path $ArtifactDir | Out-Null
$adb = Resolve-Adb
Write-Host "adb: $adb"

# ---------------------------------------------------------------- 1. manifest
Step '1. AndroidManifest permissions'
if (-not (Test-Path $manifest)) {
    Fail "Manifest missing: $manifest"
} else {
    $xml = Get-Content -Raw $manifest
    foreach ($permission in @('android.permission.INTERNET', 'android.permission.ACCESS_NETWORK_STATE')) {
        if ($xml -match [regex]::Escape($permission)) { Pass $permission }
        else { Fail "$permission is missing from AndroidManifest.xml - a release build cannot reach the network" }
    }
}

if ($failures.Count -gt 0) {
    Write-Host "`nAborting before the build: the manifest cannot produce a working release." -ForegroundColor Red
    exit 1
}

# --------------------------------------------------------------- 2. analyze
Step '2. flutter analyze --fatal-infos'
Push-Location $mobileDir
try {
    & flutter analyze --fatal-infos
    if ($LASTEXITCODE -ne 0) { Fail 'flutter analyze reported problems' } else { Pass 'flutter analyze clean' }
} finally { Pop-Location }

Step '3. flutter test'
Push-Location $mobileDir
try {
    & flutter test
    if ($LASTEXITCODE -ne 0) { Fail 'flutter test failed' } else { Pass 'flutter test green' }
} finally { Pop-Location }

if ($failures.Count -gt 0) {
    Write-Host "`nAborting before the build: analyze/tests are not green." -ForegroundColor Red
    exit 1
}

# ----------------------------------------------------------------- 4. build
# The repository path contains Cyrillic characters, which the Android Gradle
# plugin and NDK toolchain mishandle. Build from an ASCII mirror instead.
Step "4. Mirror mobile/ to $MirrorDir and build a release APK"
$apkPath = Join-Path $MirrorDir 'build\app\outputs\flutter-apk\app-release.apk'
if ($SkipBuild -and (Test-Path $apkPath)) {
    Pass "Reusing existing APK: $apkPath"
} else {
    if (-not (Test-Path $MirrorDir)) { New-Item -ItemType Directory -Force -Path $MirrorDir | Out-Null }
    & robocopy $mobileDir $MirrorDir /MIR /XD build .dart_tool .gradle /NFL /NDL /NJH /NJS /NP | Out-Null
    # robocopy uses exit codes 0-7 for success.
    if ($LASTEXITCODE -ge 8) { Fail "robocopy failed with exit code $LASTEXITCODE" }
    Push-Location $MirrorDir
    try {
        & flutter pub get | Out-Null
        & flutter build apk --release --dart-define=FLAVOR=prod
        if ($LASTEXITCODE -ne 0) { Fail 'flutter build apk --release failed' } else { Pass 'release APK built' }
    } finally { Pop-Location }
}
if (-not (Test-Path $apkPath)) {
    Fail "Release APK not found at $apkPath"
    exit 1
}
$apkSize = [math]::Round((Get-Item $apkPath).Length / 1MB, 1)
Pass "APK: $apkPath ($apkSize MB)"

# ---------------------------------------------------------------- 5. device
Step '5. Connected device'
$deviceLines = & $adb devices | Select-Object -Skip 1 | Where-Object { $_ -match '\sdevice$' }
$devices = @($deviceLines | ForEach-Object { ($_ -split '\s+')[0] })
if ($DeviceSerial) {
    if ($devices -notcontains $DeviceSerial) {
        Fail "Device $DeviceSerial is not connected. Connected: $($devices -join ', ')"
        exit 1
    }
    $serial = $DeviceSerial
} elseif ($devices.Count -gt 0) {
    $serial = $devices[0]
} else {
    Write-Host '  [SKIP] No device attached - manifest, analyze, tests and build passed.' -ForegroundColor Yellow
    exit 0
}
Pass "Using device $serial"
& $adb -s $serial shell getprop ro.product.model | ForEach-Object { Write-Host "  model: $_" }

# --------------------------------------------------------- 6. install & reset
Step '6. Install release APK and reset app state'
Invoke-Native { & $adb -s $serial install -r $apkPath | ForEach-Object { Write-Host "  $_" } }
if ($LASTEXITCODE -ne 0) { Fail 'adb install failed'; exit 1 }
Invoke-Native { & $adb -s $serial shell pm clear $packageId | Out-Null }
Invoke-Native { & $adb -s $serial logcat -c }
Pass 'installed, app data cleared, logcat reset'

# ------------------------------------------------------------ 7. guest login
Step '7. Launch and press the guest login button'
& $adb -s $serial shell am start -n "$packageId/.MainActivity" | Out-Null
Start-Sleep -Seconds 8
Save-Screenshot (Join-Path $ArtifactDir 'android_launch.png')

# A Flutter release build exposes no text to the accessibility tree, so
# uiautomator returns an empty hierarchy. Locate the guest button visually: it
# is the only large lime-filled block on the welcome screen.
function Find-LimeButton([string]$PngPath) {
    Add-Type -AssemblyName System.Drawing
    $bmp = [System.Drawing.Bitmap]::FromFile($PngPath)
    try {
        $w = $bmp.Width; $h = $bmp.Height
        # The brand lime (#D2FA58) is shared by the logo and the guest button,
        # so a plain centroid lands between them. The button is the widest
        # horizontal run of lime: find the row with the most lime, then average
        # only the rows around it.
        $rows = @{}
        for ($y = 0; $y -lt $h; $y += 2) {
            $count = 0
            for ($x = 0; $x -lt $w; $x += 2) {
                $c = $bmp.GetPixel($x, $y)
                if ($c.R -gt 190 -and $c.R -lt 230 -and $c.G -gt 230 -and $c.B -gt 60 -and $c.B -lt 120) { $count++ }
            }
            if ($count -gt 0) { $rows[$y] = $count }
        }
        if ($rows.Count -eq 0) { return $null }
        $peakRow = ($rows.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key
        if ($rows[$peakRow] -lt 40) { return $null }   # no wide lime band
        $bandTop = $peakRow - 40
        $bandBottom = $peakRow + 40
        $sumX = 0.0; $sumY = 0.0; $count = 0
        for ($y = $bandTop; $y -le $bandBottom; $y += 2) {
            if ($y -lt 0 -or $y -ge $h) { continue }
            for ($x = 0; $x -lt $w; $x += 2) {
                $c = $bmp.GetPixel($x, $y)
                if ($c.R -gt 190 -and $c.R -lt 230 -and $c.G -gt 230 -and $c.B -gt 60 -and $c.B -lt 120) {
                    $sumX += $x; $sumY += $y; $count++
                }
            }
        }
        if ($count -lt 100) { return $null }
        return @{ X = [int]($sumX / $count); Y = [int]($sumY / $count); Pixels = $count }
    } finally { $bmp.Dispose() }
}

# Is the welcome screen still on top?
#
# A wide lime band alone no longer answers this: the dashboard also pins a
# full-width lime «Начать поездку» CTA above its bottom navigation. And *where*
# the band sits is no longer a stable signal either — the tab bar underneath
# the CTA pushes it to roughly 78-82% down, outside any fixed "bottom 15%" band.
#
# What is stable is the bottom navigation itself. It is the only place in the
# app that paints the active-tab pill — a wide dark-olive band on #121417,
# made by #24D2FA58 over the root colour, so it lands near (43,52,38). The
# welcome screen has no such band anywhere. Detect that instead: a pill-shaped
# olive run in the lower fifth of the screen means we are on an authenticated
# root screen, i.e. the login succeeded.
function Test-WelcomeScreen([string]$PngPath) {
    Add-Type -AssemblyName System.Drawing
    $bmp = [System.Drawing.Bitmap]::FromFile($PngPath)
    try {
        $w = $bmp.Width; $h = $bmp.Height
        $navStart = [int]($h * 0.80)
        $navEnd = [int]($h * 0.99)
        for ($y = $navStart; $y -lt $navEnd; $y += 2) {
            $run = 0; $widest = 0
            for ($x = 0; $x -lt $w; $x += 2) {
                $c = $bmp.GetPixel($x, $y)
                # The active-tab pill: olive, slightly lighter and greener
                # than the #121417 root it sits on.
                if ($c.R -ge 32 -and $c.R -le 58 -and
                    $c.G -ge 40 -and $c.G -le 70 -and
                    $c.B -ge 26 -and $c.B -le 52 -and
                    $c.G -gt $c.B + 6) {
                    $run++
                    if ($run -gt $widest) { $widest = $run }
                } else { $run = 0 }
            }
            # The pill is 48dp wide; at 2x density that is ~96px, ~48 samples.
            # A run of 30+ samples cannot be antialiasing on a glyph.
            if ($widest -gt 30) { return $false }
        }
        return $true
    } finally { $bmp.Dispose() }
}

$launchShot = Join-Path $ArtifactDir 'android_launch.png'
$afterShot = Join-Path $ArtifactDir 'android_after_guest.png'
# The button's vertical position shifts with the system insets, so locate it
# from the launch screenshot rather than assuming a fixed coordinate.
$target = Find-LimeButton $launchShot
if (-not $target) {
    Fail 'guest login button not found on screen (no lime block detected)'
} else {
    Write-Host "  guest button centre at ($($target.X),$($target.Y)), $($target.Pixels) lime samples"
    Invoke-Native { & $adb -s $serial shell input tap $target.X $target.Y | Out-Null }
    Pass 'guest login button tapped'
}

# ------------------------------------------------------- 8. dashboard reached
Step '8. Verify the app left the login screen'
$leftWelcome = $false
for ($attempt = 1; $attempt -le 12; $attempt++) {
    Start-Sleep -Seconds 2
    Save-Screenshot $afterShot
    if (-not (Test-WelcomeScreen $afterShot)) { $leftWelcome = $true; break }
    # A first tap can land before the button is interactive; retry once.
    if ($attempt -eq 4 -and $target) {
        Invoke-Native { & $adb -s $serial shell input tap $target.X $target.Y | Out-Null }
    }
}
if ($leftWelcome) {
    Pass 'The welcome screen is gone: guest login reached the app'
} else {
    Fail 'Still on the welcome screen after tapping guest login'
}

# The dashboard has no lime block, but neither does an error dialog. Confirm
# the trip CTA is on screen, which only exists on the authenticated dashboard.
$dashboardShot = Join-Path $ArtifactDir 'android_dashboard.png'
Save-Screenshot $dashboardShot

# The primary CTA is a full-width lime button pinned above the bottom tab bar.
# A release build exposes no text, so measure the pixels: a wide lime run in
# the lower third means «Начать поездку» is visible WITHOUT scrolling. That is
# the exact property the user asked for, and it is the one a white system bar
# or a reflow would break. The 0.60 floor stays below the CTA now that the tab
# bar sits under it (the CTA lands near 78-82% on a tall phone).
function Test-PinnedLimeCta([string]$PngPath) {
    Add-Type -AssemblyName System.Drawing
    $bmp = [System.Drawing.Bitmap]::FromFile($PngPath)
    try {
        $w = $bmp.Width; $h = $bmp.Height
        # Skip the last ~2% of rows: that is the gesture bar, never the button.
        $lowerStart = [int]($h * 0.60)
        $lowerEnd = [int]($h * 0.98)
        for ($y = $lowerStart; $y -lt $lowerEnd; $y += 2) {
            $run = 0; $widest = 0
            for ($x = 0; $x -lt $w; $x += 2) {
                $c = $bmp.GetPixel($x, $y)
                if ($c.R -gt 190 -and $c.R -lt 230 -and $c.G -gt 230 -and $c.B -gt 60 -and $c.B -lt 120) {
                    $run++
                    if ($run -gt $widest) { $widest = $run }
                } else { $run = 0 }
            }
            # The CTA spans most of the width; a stray lime glyph is far narrower.
            if ($widest -gt 120) { return @{ Row = $y; Width = $widest; Height = $h } }
        }
        return $null
    } finally { $bmp.Dispose() }
}

$hasCta = $false
for ($attempt = 1; $attempt -le 6 -and -not $hasCta; $attempt++) {
    $cta = Test-PinnedLimeCta $dashboardShot
    if ($cta) {
        $hasCta = $true
        $pct = [math]::Round(100.0 * $cta.Row / $cta.Height, 1)
        Pass "«Начать поездку» visible without scrolling: lime CTA at row $($cta.Row) of $($cta.Height) ($pct% down), $($cta.Width) samples wide"
    } else {
        Start-Sleep -Seconds 2
        Save-Screenshot $dashboardShot
    }
}
if (-not $hasCta) {
    Fail 'the lime «Начать поездку» CTA is not visible in the lower screen of android_dashboard.png without scrolling'
}

# ------------------------------------------------------------- 9. logcat
Step '9. logcat must be free of network and crash errors'
# Only this app's own lines matter: a bare '500' or '422' elsewhere on the
# device (a handle, a PID, a driver message) is not our failure.
$appPid = (Invoke-Native { & $adb -s $serial shell pidof $packageId }) -join ''
$appPid = ($appPid -split '\s+')[0]
if (-not $appPid) {
    Fail "the app process is not running - it exited after guest login"
} else {
    Write-Host "  app pid: $appPid"
    $logcat = & $adb -s $serial logcat -d --pid $appPid
    $logcat | Out-File -FilePath (Join-Path $ArtifactDir 'android_logcat.txt') -Encoding utf8

    foreach ($pattern in @('FATAL EXCEPTION', 'SocketException', 'Failed host lookup', 'HandshakeException', 'UnknownHostException')) {
        $hits = $logcat | Select-String -SimpleMatch $pattern
        if ($hits) {
            Fail "logcat contains '$pattern':"
            $hits | Select-Object -First 3 | ForEach-Object { Write-Host "      $($_.Line.Trim())" -ForegroundColor DarkYellow }
        } else { Pass "no '$pattern' in logcat" }
    }
    # An HTTP error must be reported as a real status, not a stray substring.
    foreach ($code in @(422, 500)) {
        $hits = $logcat | Select-String -Pattern "(?<!\d)$code(?!\d)"
        if ($hits) {
            Fail "logcat contains HTTP $code"
            $hits | Select-Object -First 3 | ForEach-Object { Write-Host "      $($_.Line.Trim())" -ForegroundColor DarkYellow }
        } else { Pass "no HTTP $code in app logcat" }
    }
}

# ------------------------------------------------------------------ summary
Write-Host "`n=== Summary ===" -ForegroundColor Cyan
Write-Host "Screenshots and logcat: $ArtifactDir"
Get-ChildItem $ArtifactDir -Filter 'android_*' | ForEach-Object { Write-Host "  $($_.Name) ($([math]::Round($_.Length/1KB,1)) KB)" }
if ($failures.Count -gt 0) {
    Write-Host "`n$($failures.Count) failure(s):" -ForegroundColor Red
    $failures | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}
Write-Host "`nAll Android checks passed." -ForegroundColor Green
exit 0
