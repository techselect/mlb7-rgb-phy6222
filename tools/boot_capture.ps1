<#
  boot_capture.ps1 - MLB7 / PHY6222 boot log capture helper.

  Captures the UART boot banner on P9 across a power cycle, trying several baud
  rates. For each baud it tells you exactly when to UNPLUG and REPLUG the light,
  captures for a few seconds, then prints what it got (printable text + hex +
  marker detection). Just follow the on-screen prompts.

  Usage (from any PowerShell window):
      powershell -ExecutionPolicy Bypass -File .\boot_capture.ps1
  Options:
      -Port COM3                 serial port (default COM3)
      -Bauds 115200,172800       baud rates to try (default list below)
      -Seconds 12                capture seconds per baud after you replug
      -OffSeconds 4              how long it waits with the light unplugged
#>
param(
    [string]$Port       = "COM3",
    [int[]] $Bauds      = @(115200, 172800, 76800, 230400, 500000),
    [int]   $Seconds    = 12,
    [int]   $OffSeconds = 4
)

function Show-Countdown([string]$msg, [int]$secs) {
    for ($i = $secs; $i -gt 0; $i--) {
        Write-Host ("`r{0} {1}s " -f $msg, $i) -NoNewline -ForegroundColor Yellow
        Start-Sleep -Seconds 1
    }
    Write-Host "`r$msg now!      " -ForegroundColor Green
}

function Render-Bytes([byte[]]$bytes, [int]$count) {
    # Printable rendering
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $count; $i++) {
        $b = $bytes[$i]
        if ($b -ge 32 -and $b -le 126) { [void]$sb.Append([char]$b) }
        elseif ($b -eq 10) { [void]$sb.Append("`n") }
        elseif ($b -eq 13) { }
        else { [void]$sb.Append('.') }
    }
    return $sb.ToString()
}

function Hex-Dump([byte[]]$bytes, [int]$count, [int]$max) {
    $n = [Math]::Min($count, $max)
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $n; $i++) {
        [void]$sb.Append(("{0:x2} " -f $bytes[$i]))
        if ((($i + 1) % 32) -eq 0) { [void]$sb.Append("`n") }
    }
    return $sb.ToString()
}

Write-Host ""
Write-Host "=== MLB7 boot capture on $Port ===" -ForegroundColor Cyan
Write-Host "Will try bauds: $($Bauds -join ', ')"
Write-Host "For each baud: unplug the light, then replug it when told. Ctrl+C to stop.`n"

$results = @{}

foreach ($baud in $Bauds) {
    Write-Host "------------------------------------------------------------"
    Write-Host ("BAUD {0}" -f $baud) -ForegroundColor Cyan

    # Make sure the port is free, then prep
    Show-Countdown "UNPLUG the light (power OFF)..." $OffSeconds

    $sp = New-Object System.IO.Ports.SerialPort $Port, $baud, ([System.IO.Ports.Parity]::None), 8, ([System.IO.Ports.StopBits]::One)
    $sp.ReadTimeout  = 150
    $sp.Handshake    = [System.IO.Ports.Handshake]::None
    # External power, so DTR/RTS don't reset the chip; leave defaults.
    try {
        $sp.Open()
    } catch {
        Write-Host "  ERROR opening ${Port}: $($_.Exception.Message)" -ForegroundColor Red
        Write-Host "  (Close any other program using $Port, e.g. a serial monitor, and retry.)"
        return
    }
    try { $sp.DiscardInBuffer() } catch {}

    Write-Host ">>> PLUG THE LIGHT BACK IN NOW (power ON) <<<" -ForegroundColor Green
    Write-Host ("    capturing for {0}s..." -f $Seconds)

    $buf      = New-Object byte[] 65536
    $count    = 0
    $deadline = (Get-Date).AddSeconds($Seconds)
    $tmp      = New-Object byte[] 4096
    while ((Get-Date) -lt $deadline -and $count -lt $buf.Length) {
        try {
            $n = $sp.Read($tmp, 0, $tmp.Length)
            if ($n -gt 0) {
                $copy = [Math]::Min($n, $buf.Length - $count)
                [Array]::Copy($tmp, 0, $buf, $count, $copy)
                $count += $copy
            }
        } catch [TimeoutException] {
        } catch {
        }
    }
    try { $sp.Close() } catch {}

    Write-Host ("  captured {0} bytes" -f $count) -ForegroundColor $(if ($count -gt 0) { "Green" } else { "DarkGray" })
    if ($count -gt 0) {
        $text = Render-Bytes $buf $count
        Write-Host "  --- printable ---"
        Write-Host $text
        Write-Host "  --- hex (first 256) ---"
        Write-Host (Hex-Dump $buf $count 256)
        $markers = @()
        foreach ($m in '#A','main','SDK','Version','osal','OSAL','PHY','Hard fault') {
            if ($text -like "*$m*") { $markers += $m }
        }
        if ($markers.Count -gt 0) {
            Write-Host ("  >> markers found: {0}" -f ($markers -join ', ')) -ForegroundColor Green
        }
        $results[$baud] = $count
    } else {
        Write-Host "  (nothing - maybe the replug missed the window; you can re-run just this baud)"
        $results[$baud] = 0
    }
    Write-Host ""
}

Write-Host "------------------------------------------------------------"
Write-Host "Summary (bytes per baud):" -ForegroundColor Cyan
foreach ($baud in $Bauds) {
    $c = 0; if ($results.ContainsKey($baud)) { $c = $results[$baud] }
    Write-Host ("  {0,7} : {1} bytes" -f $baud, $c)
}
Write-Host "`nThe baud with the cleanest readable text is the real log baud."
Write-Host "Copy the whole output back to Claude."
