# OLIMPO DHI Race Timer V5.0 - Windows x64, no administrator, no system install
# Downloads pinned official binaries; validates SHA-256 before execution.
# Enables only a temporary tunnel to this application on loopback.
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = Join-Path $env:USERPROFILE "DHI_Race_Timer\V5_Conectado"
$app = Join-Path $root "app"
$tools = Join-Path $root "tools"
$runtime = Join-Path $tools "python315"
$data = Join-Path $root "datos"
$logs = Join-Path $root "logs"
$serverProc = $null
$tunnelProc = $null
$wakeEnabled = $false
$mutex = $null
function VerifiedDownload([string]$Url,[string]$Dest,[string]$Hash) {
    if ((Test-Path -LiteralPath $Dest) -and ((Get-FileHash -LiteralPath $Dest -Algorithm SHA256).Hash -eq $Hash)) { return }
    $tmp = "$Dest.partial"
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    Write-Host ("Descargando " + [IO.Path]::GetFileName($Dest)) -ForegroundColor Cyan
    Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -TimeoutSec 180
    if ((Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash -ne $Hash) {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        throw "Hash incorrecto. Descarga cancelada: $Dest"
    }
    Move-Item -LiteralPath $tmp -Destination $Dest -Force
}
function Wait-Health([string]$Url,[int]$Attempts,[switch]$Report) {
    for ($i=0; $i -lt $Attempts; $i++) {
        try {
            $res = Invoke-RestMethod -Uri "$Url/healthz" -TimeoutSec 5
            if ($res.ok -eq $true -and $res.version -eq "5.0") { return $true }
        } catch {
            if ($Report -and ($i % 5 -eq 0)) { Write-Host ("Esperando enlace: " + $_.Exception.Message) -ForegroundColor Yellow }
        }
        Start-Sleep -Seconds 2
    }
    return $false
}
try {
    Write-Host "`n=== OLIMPO | DHI RACE TIMER V5.0 CONECTADO | REINTENTO HTTP2 ===" -ForegroundColor Cyan
    if ($env:PROCESSOR_ARCHITECTURE -ne "AMD64" -and $env:PROCESSOR_ARCHITEW6432 -ne "AMD64") {
        throw "Este instalador requiere Windows x64 (Intel o AMD)."
    }
    $created = $false
    $mutex = [System.Threading.Mutex]::new($true, "Local\OLIMPO_DHI_V5", [ref]$created)
    if (-not $created) { throw "Ya existe una instancia de DHI V5. Usa su ventana y enlace." }
    foreach ($folder in @($app,$tools,$runtime,$data,$logs)) {
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
    }
    $src = "https://raw.githubusercontent.com/bosquesiniestropaganus-ai/alex-electric-toolbox-offline/d44048634945888dc0dcff2c8d51c51f762203cf/dhi-race-timer-v5"
    VerifiedDownload "$src/index.html" (Join-Path $app "index.html") "1A7CDCA84011AF30E112E75C39138ED6DC03E07DB7656B2340141DCC96ED679B"
    VerifiedDownload "$src/server.py" (Join-Path $app "server.py") "CEFB391B39E3F60664E9943C2BB28851F6446F2C54C5857C29F0DB0909495052"
    VerifiedDownload "$src/sw.js" (Join-Path $app "sw.js") "0F4DD4072D045262B41D7B91FA5ED31F004E5ACDCA73DD64F29995494750B4B0"
    $pythonZip = Join-Path $tools "python-3.15.3-embed-amd64.zip"
    $pythonExe = Join-Path $runtime "python.exe"
    VerifiedDownload "https://www.python.org/ftp/python/3.15.3/python-3.15.3-embed-amd64.zip" $pythonZip "7A81E95E5D28752C0A22B3EB6511738CE22749C78D58785BCD41678477B1BE50"
    Expand-Archive -LiteralPath $pythonZip -DestinationPath $runtime -Force
    & $pythonExe -c "import sqlite3, http.server; print('Python y SQLite: OK')"
    if ($LASTEXITCODE -ne 0) { throw "Python portatil no pudo iniciarse." }
    $cf = Join-Path $tools "cloudflared.exe"
    VerifiedDownload "https://github.com/cloudflare/cloudflared/releases/download/2026.12.1/cloudflared-windows-amd64.exe" $cf "A2D069C637A199E208A83FC38247AE7CCCD128D90D2335ED74F31224CB83DB3B"
    & $cf --version
    if ($LASTEXITCODE -ne 0) { throw "Cloudflared no pudo iniciarse." }
    $port = $null
    for ($candidate=8765; $candidate -le 8784; $candidate++) {
        $listener = [System.Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $candidate)
        try { $listener.Start(); $port=$candidate; break } catch {} finally { $listener.Stop() }
    }
    if (-not $port) { throw "No hay puerto local libre." }
    $env:PORT = "$port"
    $env:DHI_BIND = "127.0.0.1"
    $env:DHI_DB = Join-Path $data "carreras.sqlite3"
    $local = "http://127.0.0.1:$port"
    $server = Join-Path $app "server.py"
    $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $serverStdout = Join-Path $logs ("servidor_" + $stamp + ".out.log")
    $serverStderr = Join-Path $logs ("servidor_" + $stamp + ".err.log")
    $serverProc = Start-Process -FilePath $pythonExe -ArgumentList ('"' + $server + '"') -WorkingDirectory $app -RedirectStandardOutput $serverStdout -RedirectStandardError $serverStderr -WindowStyle Hidden -PassThru
    if (-not (Wait-Health $local 15)) { throw "El servidor local no responde. Revisa $serverStderr" }
    Write-Host "SERVIDOR LOCAL Y BASE SQLITE OPERATIVOS" -ForegroundColor Green
    $outLog = Join-Path $logs ("tunel_" + $stamp + ".out.log")
    $errLog = Join-Path $logs ("tunel_" + $stamp + ".err.log")
    $tunnelProc = Start-Process -FilePath $cf -ArgumentList @("tunnel","--no-autoupdate","--protocol","http2","--url",$local) -WorkingDirectory $root -RedirectStandardOutput $outLog -RedirectStandardError $errLog -WindowStyle Hidden -PassThru
    Write-Host "Generando enlace HTTPS de la carrera mediante TCP / HTTP2..." -ForegroundColor Cyan
    $public = $null
    for ($i=0; $i -lt 65; $i++) {
        $tunnelProc.Refresh()
        if ($tunnelProc.HasExited) { Write-Host "El tunel se cerro. Revisa $errLog" -ForegroundColor Red; break }
        $output = (Get-Content -LiteralPath $outLog -Raw -ErrorAction SilentlyContinue) + "`n" + (Get-Content -LiteralPath $errLog -Raw -ErrorAction SilentlyContinue)
        $match = [regex]::Match($output,'https://(?!api\.|www\.)[A-Za-z0-9-]+\.trycloudflare\.com')
        if ($match.Success) { $public = $match.Value; break }
        Start-Sleep -Seconds 1
    }
    $publicOK = $false
    if ($public) {
        Write-Host "Enlace asignado; comprobando conectividad (hasta dos minutos)..." -ForegroundColor Cyan
        $deadline = (Get-Date).AddMinutes(2)
        do {
            $publicOK = Wait-Health $public 1 -Report
            if ($publicOK) { break }
            $tunnelProc.Refresh()
            if ($tunnelProc.HasExited) { break }
        } while ((Get-Date) -lt $deadline)
    }
    if (-not $publicOK) {
        Write-Host "`nTUNEL HTTPS NO VERIFICADO. El servidor local sigue activo." -ForegroundColor Yellow
        if (Test-Path -LiteralPath $errLog) {
            Get-Content -LiteralPath $errLog -Tail 18 | ForEach-Object {
                Write-Host ($_ -replace 'https://[A-Za-z0-9-]+\.trycloudflare\.com','[URL]') -ForegroundColor Yellow
            }
        }
        Write-Host "No se cambiaron reglas de firewall ni configuraciones de red." -ForegroundColor Cyan
    }
    $roomFile = Join-Path $data "carrera_activa.txt"
    if (Test-Path -LiteralPath $roomFile) { $room = ([IO.File]::ReadAllText($roomFile)).Trim() } else { $room = "" }
    if ($room -notmatch '^[a-f0-9]{32}$') {
        $room = [Guid]::NewGuid().ToString("N")
        [IO.File]::WriteAllText($roomFile,$room)
    }
    $localRace = "$local/#race=$room"
    $url = if ($public) { "$public/#race=$room" } else { $localRace }
    $linkFile = Join-Path $root "ENLACE_PRIVADO_CARRERA.txt"
    [IO.File]::WriteAllText($linkFile,$url)
    try { Set-Clipboard -Value $url } catch {}
    try {
        if (-not ("OlimpoDhiWake" -as [type])) {
            Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class OlimpoDhiWake { [DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags); }'
        }
        $null = [OlimpoDhiWake]::SetThreadExecutionState([uint32]2147483649)
        $wakeEnabled = $true
    } catch { Write-Host "No se pudo solicitar evitar suspension. Mantener notebook activo manualmente." -ForegroundColor Yellow }
    if ($publicOK) {
        Write-Host "`n=== ENLACE HTTPS VERIFICADO | COMPARTIR CON PARTIDA Y META ===" -ForegroundColor Green
        Write-Host $url -ForegroundColor White
        Write-Host "Enlace copiado al portapapeles y guardado en: $linkFile"
    } elseif ($public) {
        Write-Host "`nENLACE HTTPS PENDIENTE DE VERIFICACION: $url" -ForegroundColor Yellow
        Write-Host "Puedes comprobarlo en el telefono mientras esta ventana permanece abierta."
        Write-Host "Si falla, no iniciar la carrera real."
    } else {
        Write-Host "`nSIN ENLACE PUBLICO: solo disponible la prueba en este notebook." -ForegroundColor Yellow
    }
    Write-Host "Enlace local (solo este notebook): $localRace" -ForegroundColor Cyan
    Write-Host "IMPORTANTE: deja esta ventana ABIERTA, notebook conectado y tapa abierta." -ForegroundColor Yellow
    Write-Host "Usa equipo/red propios o autorizados. Solo se publica DHI, no otros servicios."
    if ($publicOK) { Start-Process $url } else { Start-Process $localRace }
    Read-Host "`nPresiona ENTER solo cuando quieras apagar el servidor y cerrar el enlace" | Out-Null
} catch {
    Write-Host ("`nERROR: " + $_.Exception.Message) -ForegroundColor Red
    Write-Host "No se modifico la instalacion V4.4. Los datos V5 quedan en $data."
} finally {
    foreach ($p in @($tunnelProc,$serverProc)) {
        if ($null -ne $p) { try { if (-not $p.HasExited) { Stop-Process -Id $p.Id -ErrorAction SilentlyContinue } } catch {} }
    }
    if ($wakeEnabled) { try { $null=[OlimpoDhiWake]::SetThreadExecutionState([uint32]2147483648) } catch {} }
    if ($null -ne $mutex) { try { if ($created) { $mutex.ReleaseMutex() }; $mutex.Dispose() } catch {} }
    Write-Host "Servidor DHI detenido. Los datos quedan guardados." -ForegroundColor Cyan
}
