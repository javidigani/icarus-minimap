# Tiny local web server for the Icarus minimap viewer.
# Serves index.html, maps\*, and ../position.json and ../fog.png (written by the UE4SS mod).
# Listens on localhost only. Close this window to stop it.
$ErrorActionPreference = 'Stop'
$port = 8765
$viewerDir = $PSScriptRoot
$positionFile = Join-Path (Split-Path $viewerDir -Parent) 'position.json'
$fogFile = Join-Path (Split-Path $viewerDir -Parent) 'fog.png'
$mapsDir = Join-Path $viewerDir 'maps'

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$port/")
$listener.Start()
Write-Host "Icarus minimap viewer running at http://localhost:$port/"
Write-Host "Reading $positionFile"
Start-Process "http://localhost:$port/"

$types = @{ '.html'='text/html; charset=utf-8'; '.json'='application/json'; '.png'='image/png'; '.jpg'='image/jpeg'; '.jpeg'='image/jpeg'; '.webp'='image/webp' }

function Send($ctx, [int]$code, [byte[]]$bytes, [string]$type) {
    $r = $ctx.Response
    $r.StatusCode = $code
    $r.ContentType = $type
    $r.Headers.Add('Cache-Control', 'no-store')
    $r.ContentLength64 = $bytes.Length
    $r.OutputStream.Write($bytes, 0, $bytes.Length)
    $r.Close()
}

while ($listener.IsListening) {
    $ctx = $listener.GetContext()
    try {
        $path = [Uri]::UnescapeDataString($ctx.Request.Url.AbsolutePath)
        if ($path -eq '/' -or $path -eq '/index.html') {
            Send $ctx 200 ([IO.File]::ReadAllBytes((Join-Path $viewerDir 'index.html'))) $types['.html']
        } elseif ($path -eq '/position.json') {
            if (Test-Path $positionFile) {
                $bytes = $null
                for ($i = 0; $i -lt 3 -and $bytes -eq $null; $i++) {
                    try { $bytes = [IO.File]::ReadAllBytes($positionFile) } catch { Start-Sleep -Milliseconds 20 }
                }
                if ($bytes -eq $null) { $bytes = [Text.Encoding]::UTF8.GetBytes('{}') }
                Send $ctx 200 $bytes $types['.json']
            } else {
                Send $ctx 404 ([Text.Encoding]::UTF8.GetBytes('{"error":"no position yet"}')) $types['.json']
            }
        } elseif ($path -eq '/fog.png' -and (Test-Path $fogFile)) {
            Send $ctx 200 ([IO.File]::ReadAllBytes($fogFile)) $types['.png']
        } elseif ($path -match '^/maps/([A-Za-z0-9_\-]+\.(png|jpg|jpeg|webp))$') {
            $file = Join-Path $mapsDir $Matches[1]
            if (Test-Path $file) {
                Send $ctx 200 ([IO.File]::ReadAllBytes($file)) $types[[IO.Path]::GetExtension($file).ToLower()]
            } else { Send $ctx 404 ([byte[]]@()) 'text/plain' }
        } else {
            Send $ctx 404 ([Text.Encoding]::UTF8.GetBytes('not found')) 'text/plain'
        }
    } catch {
        try { $ctx.Response.Abort() } catch {}
    }
}
