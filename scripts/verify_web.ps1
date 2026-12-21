<#
.SYNOPSIS
    End-to-end verification for the Web app and backend.

.DESCRIPTION
    Runs the whole pytest suite (including the 20-minute iPhone trip
    regression), boots a live FastAPI server, seeds it, and runs every browser
    suite in tests/browser against it. Screenshots land in $ArtifactDir.

    If no Postgres answers on the configured port, an isolated temporary
    cluster is started with initdb/pg_ctl and torn down afterwards.

.PARAMETER LiveUrl
    Skip the local server and point the browser suites at a deployed URL, for a
    post-deploy smoke run.

.PARAMETER DatabaseUrl
    asyncpg URL for the test database. Defaults to the CI value on port 5432.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify_web.ps1

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts/verify_web.ps1 -LiveUrl "https://autoxak.ru/?ref=c1_internal&internal_test=1"
#>
#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$LiveUrl = '',
    [string]$DatabaseUrl = 'postgresql+asyncpg://autoxak:ci_only@127.0.0.1:5432/autoxak_test',
    [string]$ArtifactDir = 'C:\Temp\autoxak_verify',
    [int]$ServerPort = 8000,
    [switch]$SkipBrowser
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$repoRoot = Split-Path -Parent $PSScriptRoot
$python = Join-Path $repoRoot '.venv\Scripts\python.exe'
if (-not (Test-Path $python)) { $python = 'python' }
$failures = [System.Collections.Generic.List[string]]::new()
$tempCluster = $null
$server = $null

# tests/test_staging_deployment.py shells out to 'openssl'. Windows ships none,
# so a plain PowerShell session cannot find it and the test fails for a reason
# that says nothing about the product. Git for Windows bundles one; put it on
# PATH once here instead of asking the operator to fix PATH by hand.
function Add-GitUsrBinToPath {
    $gitUsrBin = 'C:\Program Files\Git\usr\bin'
    if (-not (Test-Path (Join-Path $gitUsrBin 'openssl.exe'))) { return $false }
    $segments = $env:PATH -split ';'
    if ($segments -contains $gitUsrBin) { return $true }
    $env:PATH = "$gitUsrBin;$env:PATH"
    return $true
}
$opensslOnPath = Add-GitUsrBinToPath

function Step([string]$name) { Write-Host "`n=== $name ===" -ForegroundColor Cyan }
function Pass([string]$msg) { Write-Host "  [PASS] $msg" -ForegroundColor Green }
function Fail([string]$msg) { Write-Host "  [FAIL] $msg" -ForegroundColor Red; $script:failures.Add($msg) }

function Invoke-Checked([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed (exit $LASTEXITCODE). Verification aborted." }
}

function Find-PostgresBin {
    $candidates = @()
    if ($env:PG_BIN) { $candidates += $env:PG_BIN }
    $candidates += Get-ChildItem 'C:\Program Files\PostgreSQL' -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | ForEach-Object { Join-Path $_.FullName 'bin' }
    $candidates += 'C:\Program Files\PostgreSQL\17\bin'
    foreach ($dir in $candidates) {
        if ((Test-Path (Join-Path $dir 'pg_ctl.exe')) -and (Test-Path (Join-Path $dir 'psql.exe'))) { return $dir }
    }
    return $null
}

function Test-Database {
    param([string]$HostName, [int]$Port)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync($HostName, $Port)
        return $task.Wait(1500) -and $client.Connected
    } catch { return $false } finally { $client.Dispose() }
}

New-Item -ItemType Directory -Force -Path $ArtifactDir | Out-Null

# ------------------------------------------------------- 1. test database
Step '1. Test database'
$dbUri = [System.Uri]::new(($DatabaseUrl -replace '^postgresql\+asyncpg://', 'postgresql://'))
$dbHost = $dbUri.Host
$dbPort = $dbUri.Port
$dbUser = $dbUri.UserInfo.Split(':')[0]
$dbPass = $dbUri.UserInfo.Split(':')[1]
$dbName = $dbUri.AbsolutePath.Trim('/')

# A listening port is not enough: the local server may reject these
# credentials. Probe a real connection so we fall back instead of failing.
function Test-Credentials {
    param([string]$Bin, [string]$HostName, [int]$Port, [string]$User, [string]$Pass, [string]$Name)
    $previous = $env:PGPASSWORD
    try {
        $env:PGPASSWORD = $Pass
        & (Join-Path $Bin 'psql.exe') -h $HostName -p $Port -U $User -d $Name -tAc 'SELECT 1' 2>$null | Out-Null
        return $LASTEXITCODE -eq 0
    } catch { return $false } finally { $env:PGPASSWORD = $previous }
}

$pgBin = Find-PostgresBin
$usable = (Test-Database -HostName $dbHost -Port $dbPort) -and
    $pgBin -and (Test-Credentials -Bin $pgBin -HostName $dbHost -Port $dbPort -User $dbUser -Pass $dbPass -Name $dbName)
if (-not $usable) {
    Write-Host "  no usable server on $dbHost`:$dbPort for user '$dbUser' - starting an isolated temporary cluster"
    if (-not $pgBin) { Fail 'PostgreSQL is not running and no local install was found'; exit 1 }
    # $env:TEMP can resolve to an 8.3 short name with Cyrillic bytes that
    # Remove-Item chokes on; build the path from a plain ASCII root instead.
    $tempRoot = if (Test-Path 'C:\Temp') { 'C:\Temp' } else { [System.IO.Path]::GetTempPath() }
    $tempCluster = Join-Path $tempRoot ('autoxak_pg_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $tempCluster | Out-Null
    & (Join-Path $pgBin 'initdb.exe') -D (Join-Path $tempCluster 'data') -U postgres -A trust -E UTF8 | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'initdb failed'; exit 1 }
    # Pick a free port: a leftover cluster from an interrupted run must not make
    # this one look like a startup failure.
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start(); $dbPort = $listener.LocalEndpoint.Port; $listener.Stop()
    $dbHost = '127.0.0.1'
    $dbUser = 'autoxak'
    $dbPass = 'ci_only'
    $dbName = 'autoxak_verify'

    # Start-Process keeps pg_ctl from inheriting this shell's handles, which is
    # what makes a plain '& pg_ctl start' hang here.
    # Start-Process re-splits an array on spaces, so "-o -p PORT" would arrive
    # as two arguments and pg_ctl would read the port as its operation. Launch
    # through cmd so pg_ctl is fully detached: -w would block this shell, and
    # we poll the port ourselves below.
    $pgCtl = Join-Path $pgBin 'pg_ctl.exe'
    $dataDir = Join-Path $tempCluster 'data'
    $pgLog = Join-Path $tempCluster 'pg.log'
    # postgres.exe inherits pg_ctl's stdout; a pipe would keep this shell
    # waiting until the server exits. Redirect to files so it detaches.
    $argLine = "-D `"$dataDir`" -o `"-p $dbPort`" -l `"$pgLog`" start"
    Start-Process -FilePath $pgCtl -ArgumentList $argLine -NoNewWindow -PassThru `
        -RedirectStandardOutput (Join-Path $tempCluster 'ctl.out') `
        -RedirectStandardError (Join-Path $tempCluster 'ctl.err') | Out-Null
    $ready = $false
    for ($i = 0; $i -lt 40; $i++) {
        if (Test-Database -HostName $dbHost -Port $dbPort) { $ready = $true; break }
        Start-Sleep -Milliseconds 500
    }
    if (-not $ready) {
        Fail "temporary cluster did not accept connections on $dbPort"
        Get-Content $pgLog -Tail 15 -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "    $_" }
        exit 1
    }
    & (Join-Path $pgBin 'psql.exe') -h $dbHost -p $dbPort -U postgres -c "CREATE USER $dbUser WITH PASSWORD '$dbPass' SUPERUSER;" | Out-Null
    & (Join-Path $pgBin 'psql.exe') -h $dbHost -p $dbPort -U postgres -c "CREATE DATABASE $dbName OWNER $dbUser;" | Out-Null
    Pass "temporary cluster on $dbHost`:$dbPort"
} else {
    Pass "existing server on $dbHost`:$dbPort"
}
$DatabaseUrl = "postgresql+asyncpg://${dbUser}:${dbPass}@${dbHost}:${dbPort}/${dbName}"

# Environment shared by pytest and the live server.
$env:SECRET_KEY = 'autoxak-verification-signing-key-not-for-production-01'
$env:DGIS_USE_MOCK = 'true'
$env:DATABASE_URL = $DatabaseUrl
$env:LOG_DIR = Join-Path $ArtifactDir 'logs'
$env:PYTHONIOENCODING = 'utf-8'

try {
    # ------------------------------------------------------------ 2. pytest
    Step '2. pytest (full suite, incl. the 20-minute iPhone trip)'
    Push-Location $repoRoot
    try {
        # These three assert POSIX 0o600 permissions and a Bash script; they
        # cannot pass on Windows and are not evidence about the product.
        $windowsOnlySkips = @(
            'tests/test_server_audit.py::test_private_report_refuses_existing_path_and_redacts_output',
            'tests/test_staging_deployment.py::test_staging_private_config_and_repeat_protection',
            'tests/test_staging_deployment.py::test_staging_script_does_not_inherit_production_keys_or_network'
        )
        $ignoreArgs = @()
        if ($env:OS -eq 'Windows_NT') {
            foreach ($test in $windowsOnlySkips) { $ignoreArgs += @('--deselect', $test) }
        }
        if ($opensslOnPath) { Write-Host "  openssl: $((Get-Command openssl -ErrorAction SilentlyContinue).Source)" -ForegroundColor DarkGray }
        else { Write-Host '  openssl: not found - staging cert fixtures will fail' -ForegroundColor Yellow }
        & $python -m pytest -q @ignoreArgs 2>&1 | Tee-Object -FilePath (Join-Path $ArtifactDir 'pytest.txt') | Out-Null
        $pytestExit = $LASTEXITCODE
        Get-Content (Join-Path $ArtifactDir 'pytest.txt') -Tail 25
        if ($pytestExit -ne 0) { Fail "pytest failed (exit $pytestExit) - see $ArtifactDir\pytest.txt" }
        else { Pass 'pytest green (3 POSIX-only tests deselected on Windows)' }
    } finally { Pop-Location }

    if ($failures.Count -gt 0) {
        Write-Host "`nAborting: the test suite is not green." -ForegroundColor Red
        throw 'pytest failed'
    }

    if ($SkipBrowser) { Write-Host '  [SKIP] browser suites disabled by -SkipBrowser' }
    else {
        # -------------------------------------------------- 3. live server
        Step '3. Boot the live API and seed the vehicle catalog'
        if ($LiveUrl) {
            $baseUrl = ($LiveUrl -split '\?')[0].TrimEnd('/')
            Pass "using deployed URL $LiveUrl"
        } else {
            $baseUrl = "http://127.0.0.1:$ServerPort"
            Push-Location $repoRoot
            try {
                & $python seed_fleet.py | Out-Null
                & $python seed_fuel_prices.py | Out-Null
            } finally { Pop-Location }

            $logFile = Join-Path $ArtifactDir 'server.log'
            $server = Start-Process -FilePath $python `
                -ArgumentList @('-m', 'uvicorn', 'app.main:app', '--host', '127.0.0.1', '--port', "$ServerPort") `
                -WorkingDirectory $repoRoot -RedirectStandardOutput $logFile -RedirectStandardError (Join-Path $ArtifactDir 'server.err.log') `
                -PassThru -WindowStyle Hidden
            $healthy = $false
            for ($i = 0; $i -lt 90; $i++) {
                Start-Sleep -Milliseconds 500
                try {
                    $response = Invoke-WebRequest -Uri "$baseUrl/health" -UseBasicParsing -TimeoutSec 3
                    if ($response.StatusCode -eq 200) { $healthy = $true; break }
                } catch { }
            }
            if (-not $healthy) { Fail "server did not become healthy on $baseUrl/health - see $logFile" }
            else { Pass "server healthy on $baseUrl" }
        }

        # ------------------------------------------------ 4. browser suites
        Step '4. Browser regressions (tests/browser)'
        $chromium = $env:CHROMIUM_PATH
        if (-not $chromium) {
            $playwrightChromium = Get-ChildItem (Join-Path $env:LOCALAPPDATA 'ms-playwright') -Directory -Filter 'chromium-*' -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending | ForEach-Object { Join-Path $_.FullName 'chrome-win64\chrome.exe' } |
                Where-Object { Test-Path $_ } | Select-Object -First 1
            if ($playwrightChromium) { $chromium = $playwrightChromium }
            elseif (Test-Path 'C:\Program Files\Google\Chrome\Application\chrome.exe') { $chromium = 'C:\Program Files\Google\Chrome\Application\chrome.exe' }
        }
        if (-not $chromium) { Fail 'No Chromium found; set CHROMIUM_PATH' }
        else { Pass "Chromium: $chromium" }

        $env:CHROMIUM_PATH = $chromium
        $env:AUTOXAK_BASE_URL = $baseUrl
        $env:AUTOXAK_SCREENSHOTS = $ArtifactDir

        Push-Location (Join-Path $repoRoot 'tests\browser')
        try {
            if (-not (Test-Path 'node_modules')) { Invoke-Checked 'npm' @('ci') }
            # Read the exit code before any pipeline cmdlet can reset it.
            & npm test 2>&1 | Tee-Object -FilePath (Join-Path $ArtifactDir 'browser.txt') | Out-Null
            $browserExit = $LASTEXITCODE
            Get-Content (Join-Path $ArtifactDir 'browser.txt') -Tail 30
            if ($browserExit -ne 0) { Fail "browser suites failed (exit $browserExit) - see $ArtifactDir\browser.txt" }
            else { Pass 'all browser suites green' }
        } finally { Pop-Location }
    }
} catch {
    if ($_.Exception.Message -notlike '*aborted*') { Write-Host "  $($_.Exception.Message)" -ForegroundColor Red }
} finally {
    # Cleanup must never mask the real result.
    $ErrorActionPreference = 'Continue'
    if ($server -and -not $server.HasExited) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
    if ($tempCluster -and $pgBin) {
        & (Join-Path $pgBin 'pg_ctl.exe') -D (Join-Path $tempCluster 'data') -m immediate stop 2>&1 | Out-Null
        if (Test-Path -LiteralPath $tempCluster) {
            Remove-Item -LiteralPath $tempCluster -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Step 'Summary'
Write-Host "Artifacts: $ArtifactDir"
Get-ChildItem $ArtifactDir -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in '.png', '.txt', '.log' } |
    Select-Object -First 20 | ForEach-Object { Write-Host "  $($_.Name) ($([math]::Round($_.Length/1KB,1)) KB)" }
if ($failures.Count -gt 0) {
    Write-Host "`n$($failures.Count) failure(s):" -ForegroundColor Red
    $failures | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}
Write-Host "`nAll Web checks passed." -ForegroundColor Green
exit 0
