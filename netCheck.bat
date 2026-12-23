@echo off
setlocal EnableExtensions DisableDelayedExpansion

title NetCheck Infinite Monitor
set "LOG_FILE=%~dp0netcheck_log.csv"
set "PS_HELPER=%TEMP%\netcheck_probe.ps1"

:: Archive thresholds (set to 0 to disable either limit)
set "MAX_ROWS=500"
set "MAX_BYTES=1048576"

:: Retention settings for archived logs (netcheck_log_*.csv, excluding netcheck_log.csv)
:: PRUNE_MODE options: BOTH | AGE | COUNT | OFF
set "PRUNE_MODE=BOTH"
set "MAX_AGE_DAYS=30"
set "KEEP_ARCHIVES=10"

:: Enable VT100/ANSI escape sequences in Windows console (best-effort)
reg query HKCU\Console /v VirtualTerminalLevel >nul 2>&1
if errorlevel 1 reg add HKCU\Console /v VirtualTerminalLevel /t REG_DWORD /d 1 /f >nul 2>&1

for /f %%E in ('echo prompt $E ^| cmd') do set "ESC=%%E"
set "RST=%ESC%[0m"
set "BOLD=%ESC%[1m"
set "DIM=%ESC%[2m"
set "CYAN=%ESC%[96m"
set "BLUE=%ESC%[94m"
set "GREEN=%ESC%[92m"
set "YELLOW=%ESC%[93m"
set "RED=%ESC%[91m"
set "WHITE=%ESC%[97m"
set "GRAY=%ESC%[90m"

chcp 65001 >nul 2>&1

:: Copy the PowerShell section at the bottom of this file into the helper script.
:: It is copied as-is, so it needs no batch escaping.
set "SELF=%~f0"
powershell -NoProfile -Command "$t = [IO.File]::ReadAllText($env:SELF); [IO.File]::WriteAllText($env:PS_HELPER, $t.Substring($t.LastIndexOf('#PS_BEGIN')))"
if errorlevel 1 (
    echo Could not create "%PS_HELPER%"
    pause
    exit /b 1
)

set /a CHECK_NUM=0

:MAIN_LOOP
set /a CHECK_NUM+=1

powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_HELPER%" ^
    -LogFile "%LOG_FILE%" ^
    -ArchiveDir "%~dp0." ^
    -CheckNum %CHECK_NUM% ^
    -MaxRows %MAX_ROWS% ^
    -MaxBytes %MAX_BYTES% ^
    -PruneMode "%PRUNE_MODE%" ^
    -MaxAgeDays %MAX_AGE_DAYS% ^
    -KeepArchives %KEEP_ARCHIVES%

timeout /t 5 /nobreak >nul
goto MAIN_LOOP
exit /b

#PS_BEGIN
param(
    [string]$LogFile,
    [string]$ArchiveDir,
    [int]$CheckNum,
    [int]$MaxRows,
    [long]$MaxBytes,
    [string]$PruneMode,
    [int]$MaxAgeDays,
    [int]$KeepArchives
)

function Pad-Cell([string]$Text, [int]$Width) {
    if ($null -eq $Text) { $Text = '' }
    if ($Text.Length -gt $Width) {
        if ($Width -le 3) { return $Text.Substring(0, $Width) }
        return $Text.Substring(0, $Width - 1) + [char]0x2026
    }
    return $Text.PadRight($Width)
}

function Quote-Csv([string]$Value) {
    if ($null -eq $Value) { $Value = '' }
    return '"' + ($Value -replace '"', '""') + '"'
}

$eventMsg = ''

if (Test-Path -LiteralPath $LogFile) {
    $fi = Get-Item -LiteralPath $LogFile -ErrorAction SilentlyContinue
    $lines = @(Get-Content -LiteralPath $LogFile -ErrorAction SilentlyContinue)
    $dataRows = [Math]::Max(0, $lines.Count - 1)
    $reasons = @()
    if ($MaxBytes -gt 0 -and $fi.Length -gt $MaxBytes) { $reasons += "size ($($fi.Length)B > ${MaxBytes}B)" }
    if ($MaxRows -gt 0 -and $dataRows -gt $MaxRows) { $reasons += "rows ($dataRows > $MaxRows)" }
    if ($lines.Count -gt 0 -and $lines[0] -notmatch ',Location$') { $reasons += 'new Location column' }
    if ($reasons.Count -gt 0) {
        $stamp = (Get-Date).ToString('yyyy-MM-dd_HHmmss')
        $archivePath = Join-Path $ArchiveDir "netcheck_log_${stamp}.csv"
        Move-Item -LiteralPath $LogFile -Destination $archivePath -Force
        $eventMsg = "Archived -> netcheck_log_${stamp}.csv ($($reasons -join ' + '))"
    }
}

$mode = $PruneMode.ToUpper()
if ($mode -ne 'OFF') {
    $archives = @(Get-ChildItem -LiteralPath $ArchiveDir -Filter 'netcheck_log_*.csv' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne 'netcheck_log.csv' } |
        Sort-Object LastWriteTime -Descending)
    $toDelete = @()
    if ($mode -eq 'AGE' -or $mode -eq 'BOTH') {
        if ($MaxAgeDays -gt 0) {
            $cutoff = (Get-Date).AddDays(-$MaxAgeDays)
            $toDelete += @($archives | Where-Object { $_.LastWriteTime -lt $cutoff })
        }
    }
    if ($mode -eq 'COUNT' -or $mode -eq 'BOTH') {
        if ($KeepArchives -ge 0 -and $archives.Count -gt $KeepArchives) {
            $toDelete += @($archives | Select-Object -Skip $KeepArchives)
        }
    }
    $unique = @($toDelete | Sort-Object FullName -Unique)
    foreach ($f in $unique) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
    if ($unique.Count -gt 0) {
        $pruneNote = "Pruned $($unique.Count) archive(s)"
        $eventMsg = if ($eventMsg) { "$eventMsg; $pruneNote" } else { $pruneNote }
    }
}

if (-not (Test-Path -LiteralPath $LogFile)) {
    'Timestamp,Check,Status,Adapter,Latency_ms,Local_IPv4,Local_IPv6,Public_IPv4,Public_IPv6,Location' | Out-File -LiteralPath $LogFile -Encoding UTF8
}

$ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
$status = 'OFFLINE'
$latency = 'N/A'
$pinger = New-Object System.Net.NetworkInformation.Ping
foreach ($probe in @(@('1.1.1.1', 'ONLINE-V4'), @('2606:4700:4700::1111', 'ONLINE-V6'))) {
    try { $reply = $pinger.Send($probe[0], 2000) } catch { continue }
    if ($reply.Status -eq 'Success') {
        $status = $probe[1]
        $latency = [string]$reply.RoundtripTime
        break
    }
}

$route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1
if (-not $route) { $route = Get-NetRoute -DestinationPrefix '::/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1 }
$ifIndex = if ($route) { $route.InterfaceIndex } else { (Get-NetConnectionProfile -ErrorAction SilentlyContinue | Select-Object -First 1).InterfaceIndex }
$adapter = if ($ifIndex) { (Get-NetAdapter -InterfaceIndex $ifIndex -ErrorAction SilentlyContinue).Name } else { $null }
if (-not $adapter) { $adapter = 'N/A' }

$lv4 = if ($ifIndex) { (Get-NetIPAddress -InterfaceIndex $ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notlike '169.254*' -and $_.IPAddress -ne '127.0.0.1' } | Select-Object -First 1).IPAddress }
$lv6 = if ($ifIndex) { (Get-NetIPAddress -InterfaceIndex $ifIndex -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notlike 'fe80*' -and $_.IPAddress -ne '::1' } | Select-Object -First 1).IPAddress }
if (-not $lv6 -and $ifIndex) { $lv6 = (Get-NetIPAddress -InterfaceIndex $ifIndex -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -ne '::1' } | Select-Object -First 1).IPAddress }
if (-not $lv4) { $lv4 = 'N/A' }
if (-not $lv6) { $lv6 = 'N/A' }

function Get-PubIP([string]$uri) { try { (Invoke-RestMethod -Uri $uri -TimeoutSec 3).Trim() } catch { 'N/A' } }
$pv4 = Get-PubIP 'https://api4.ipify.org'
$pv6 = Get-PubIP 'https://api6.ipify.org'
if (-not $pv4) { $pv4 = 'N/A' }
if (-not $pv6) { $pv6 = 'N/A' }

# City and country of the public IP. Looked up only when the IP changes,
# to stay within the free limit of ipwho.is.
$location = 'N/A'
$ip = if ($pv4 -ne 'N/A') { $pv4 } else { $pv6 }
if ($ip -ne 'N/A') {
    $cacheFile = Join-Path ([IO.Path]::GetTempPath()) 'netcheck_location.txt'
    $cached = @(Get-Content -LiteralPath $cacheFile -Encoding UTF8 -ErrorAction SilentlyContinue)
    if ($cached.Count -eq 2 -and $cached[0] -eq $ip) {
        $location = $cached[1]
    } else {
        try {
            $web = New-Object System.Net.WebClient
            $web.Encoding = [Text.Encoding]::UTF8
            $geo = $web.DownloadString("https://ipwho.is/$ip") | ConvertFrom-Json
            if ($geo.success) {
                $location = (@($geo.city, $geo.country) | Where-Object { $_ }) -join ', '
                Set-Content -LiteralPath $cacheFile -Value $ip, $location -Encoding UTF8
            }
        } catch { }
    }
}

$csvRow = @(
    (Quote-Csv $ts), (Quote-Csv $CheckNum), (Quote-Csv $status),
    (Quote-Csv $adapter), (Quote-Csv $latency), (Quote-Csv $lv4),
    (Quote-Csv $lv6), (Quote-Csv $pv4), (Quote-Csv $pv6), (Quote-Csv $location)
) -join ','
Add-Content -LiteralPath $LogFile -Value $csvRow -Encoding UTF8

$Esc = [char]27
$rst = "$Esc[0m"; $bold = "$Esc[1m"; $dim = "$Esc[2m"
$cyan = "$Esc[96m"; $blue = "$Esc[94m"; $green = "$Esc[92m"
$yellow = "$Esc[93m"; $red = "$Esc[91m"; $white = "$Esc[97m"; $gray = "$Esc[90m"

$stColor = $red
if ($status -eq 'ONLINE-V4') { $stColor = $green }
elseif ($status -eq 'ONLINE-V6') { $stColor = $yellow }

$latDisp = 'N/A'; $latColor = $gray
if ($latency -ne 'N/A') {
    $latDisp = "${latency}ms"
    $latNum = [int]$latency
    if ($latNum -le 60) { $latColor = $green }
    elseif ($latNum -le 150) { $latColor = $yellow }
    else { $latColor = $red }
}

$wTs = 19; $wSt = 11; $wAd = 16; $wLa = 9
$reach = "v4:$pv4 / v6:$pv6"
$wRe = [Math]::Max(28, $reach.Length)

$detailRows = @(
    @{ Label = 'Local IPv4 : '; Color = $blue;   Value = $lv4 },
    @{ Label = 'Local IPv6 : '; Color = $blue;   Value = $lv6 },
    @{ Label = 'Public IPv4: '; Color = $green;  Value = $pv4 },
    @{ Label = 'Public IPv6: '; Color = $yellow; Value = $pv6 },
    @{ Label = 'Location   : '; Color = $white;  Value = $location },
    @{ Label = 'Log File   : '; Color = $dim;    Value = $LogFile }
)
if ($eventMsg) { $detailRows += @{ Label = 'Event      : '; Color = $yellow; Value = $eventMsg } }

$minDetailInner = 0
foreach ($r in $detailRows) {
    $len = $r.Label.Length + $r.Value.Length
    if ($len -gt $minDetailInner) { $minDetailInner = $len }
}

$colInner = $wTs + $wSt + $wAd + $wLa + $wRe + 12
$innerWidth = [Math]::Max($colInner, $minDetailInner + 2)
if ($innerWidth -gt $colInner) { $wRe += ($innerWidth - $colInner) }

$bTop = [string][char]0x2554 + ([string][char]0x2550 * ($innerWidth + 2)) + [char]0x2557
$bBot = [string][char]0x255A + ([string][char]0x2550 * ($innerWidth + 2)) + [char]0x255D
$bMid = [string][char]0x2560 + ([string][char]0x2550 * ($innerWidth + 2)) + [char]0x2563
$bHdr = [string][char]0x2560 + ([string][char]0x2550 * ($wTs + 2)) + [char]0x2566 + ([string][char]0x2550 * ($wSt + 2)) + [char]0x2566 + ([string][char]0x2550 * ($wAd + 2)) + [char]0x2566 + ([string][char]0x2550 * ($wLa + 2)) + [char]0x2566 + ([string][char]0x2550 * ($wRe + 2)) + [char]0x2563
$bSep = [string][char]0x2560 + ([string][char]0x2550 * ($wTs + 2)) + [char]0x256C + ([string][char]0x2550 * ($wSt + 2)) + [char]0x256C + ([string][char]0x2550 * ($wAd + 2)) + [char]0x256C + ([string][char]0x2550 * ($wLa + 2)) + [char]0x256C + ([string][char]0x2550 * ($wRe + 2)) + [char]0x2563
$bJnc = [string][char]0x2560 + ([string][char]0x2550 * ($wTs + 2)) + [char]0x2569 + ([string][char]0x2550 * ($wSt + 2)) + [char]0x2569 + ([string][char]0x2550 * ($wAd + 2)) + [char]0x2569 + ([string][char]0x2550 * ($wLa + 2)) + [char]0x2569 + ([string][char]0x2550 * ($wRe + 2)) + [char]0x2563
$vBar = [char]0x2551; $cBar = [char]0x2551

$titleLeft = "${white}${bold}NETCHECK INFINITE TELEMETRY${rst} ${gray}(Every 5s - Ctrl+C to stop)${rst}"
$titleRight = "${white}${bold}Check #$CheckNum${rst}"
$titleLeftPlain = "NETCHECK INFINITE TELEMETRY (Every 5s - Ctrl+C to stop)"
$titleRightPlain = "Check #$CheckNum"
$gap = [Math]::Max(1, $innerWidth - $titleLeftPlain.Length - $titleRightPlain.Length)

Clear-Host
Write-Host "${cyan}${bold}${bTop}${rst}"
Write-Host "${cyan}${bold}${vBar}${rst} ${titleLeft}$(' ' * $gap)${titleRight} ${cyan}${bold}${vBar}${rst}"
Write-Host "${cyan}${bold}${bHdr}${rst}"
Write-Host "${cyan}${bold}${vBar}${rst} ${bold}$(Pad-Cell 'Timestamp' $wTs)${rst} ${cyan}${cBar}${rst} ${bold}$(Pad-Cell 'Status' $wSt)${rst} ${cyan}${cBar}${rst} ${bold}$(Pad-Cell 'Adapter' $wAd)${rst} ${cyan}${cBar}${rst} ${bold}$(Pad-Cell 'Latency' $wLa)${rst} ${cyan}${cBar}${rst} ${bold}$(Pad-Cell 'Public Reachability' $wRe)${rst} ${cyan}${bold}${vBar}${rst}"
Write-Host "${cyan}${bold}${bSep}${rst}"
Write-Host "${cyan}${bold}${vBar}${rst} $(Pad-Cell $ts $wTs) ${cyan}${cBar}${rst} ${stColor}$(Pad-Cell $status $wSt)${rst} ${cyan}${cBar}${rst} $(Pad-Cell $adapter $wAd) ${cyan}${cBar}${rst} ${latColor}$(Pad-Cell $latDisp $wLa)${rst} ${cyan}${cBar}${rst} $(Pad-Cell $reach $wRe) ${cyan}${bold}${vBar}${rst}"
Write-Host "${cyan}${bold}${bJnc}${rst}"
foreach ($r in $detailRows) {
    $valPad = Pad-Cell $r.Value ($innerWidth - $r.Label.Length)
    Write-Host "${cyan}${bold}${vBar}${rst} $($r.Color)$($r.Label)${rst}${valPad} ${cyan}${bold}${vBar}${rst}"
}
Write-Host "${cyan}${bold}${bBot}${rst}"
