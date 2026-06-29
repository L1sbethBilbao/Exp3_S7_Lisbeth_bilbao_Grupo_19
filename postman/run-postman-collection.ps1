# Ejecuta evidencia_collection.json en orden (equivalente a Postman Collection Runner).
# Uso: .\run-postman-collection.ps1 [-BaseUrl http://localhost:8080]

param(
    [string]$BaseUrl = "http://localhost:8080",
    [string]$CollectionPath = "$PSScriptRoot\evidencia_collection.json",
    [string]$EnvironmentPath = "$PSScriptRoot\MiniMarket_S6_Local.environment.json"
)

$ErrorActionPreference = "Stop"
$script:vars = @{}
$script:results = @()
$script:testFailures = 0
$script:requestFailures = 0

function Expand-Vars([string]$text) {
    if ([string]::IsNullOrEmpty($text)) { return $text }
    $out = $text
    foreach ($k in $script:vars.Keys) {
        $out = $out -replace [regex]::Escape("{{$k}}"), [string]$script:vars[$k]
    }
    return $out
}

function Get-ResponseJson([string]$body) {
    if ([string]::IsNullOrWhiteSpace($body)) { return $null }
    try { return $body | ConvertFrom-Json } catch { return $null }
}

function Add-TestResult([string]$requestName, [string]$testName, [bool]$passed, [string]$detail = "") {
    $status = if ($passed) { "PASS" } else { "FAIL" }
    if (-not $passed) { $script:testFailures++ }
    $script:results += [PSCustomObject]@{
        Request = $requestName
        Test    = $testName
        Result  = $status
        Detail  = $detail
    }
    $color = if ($passed) { "Green" } else { "Red" }
    Write-Host "  [$status] $testName $detail" -ForegroundColor $color
}

function Invoke-PostmanRequest([object]$item) {
    $req = $item.request
    $method = $req.method
    $url = Expand-Vars $req.url
    if ($url -notmatch '^https?://') {
        $url = Expand-Vars "{{baseUrl}}$url"
    }
    if ($req.url -is [string]) {
        $url = Expand-Vars $req.url
    } elseif ($req.url.raw) {
        $url = Expand-Vars $req.url.raw
    }

    $headers = @{}
    foreach ($h in @($req.header)) {
        if ($h.key) { $headers[$h.key] = Expand-Vars $h.value }
    }

    $body = $null
    if ($req.body -and $req.body.raw) {
        $body = Expand-Vars $req.body.raw
    }

    Write-Host "`n>> $($item.name)" -ForegroundColor Cyan
    Write-Host "   $method $url"

    try {
        $params = @{
            Uri         = $url
            Method      = $method
            Headers     = $headers
            ErrorAction = "Stop"
        }
        if ($null -ne $body -and $method -in @("POST", "PUT", "PATCH")) {
            $params["Body"] = $body
            if (-not $headers.ContainsKey("Content-Type")) {
                $params["ContentType"] = "application/json"
            }
        }

        $resp = Invoke-WebRequest @params -UseBasicParsing
        return @{
            StatusCode = [int]$resp.StatusCode
            Headers    = $resp.Headers
            Body       = $resp.Content
            Error      = $null
        }
    } catch {
        $ex = $_.Exception
        if ($ex.Response) {
            $code = [int]$ex.Response.StatusCode.value__
            $reader = New-Object System.IO.StreamReader($ex.Response.GetResponseStream())
            $content = $reader.ReadToEnd()
            $reader.Close()
            return @{
                StatusCode = $code
                Headers    = @{}
                Body       = $content
                Error      = $null
            }
        }
        $script:requestFailures++
        Write-Host "  [ERROR] $($ex.Message)" -ForegroundColor Red
        return @{
            StatusCode = 0
            Headers    = @{}
            Body       = ""
            Error      = $ex.Message
        }
    }
}

function Invoke-PostmanTests([object]$item, [hashtable]$resp) {
    $name = $item.name
    $code = $resp.StatusCode
    $json = Get-ResponseJson $resp.Body
    $text = [string]$resp.Body

    $events = @($item.event)
    foreach ($ev in $events) {
        if ($ev.listen -ne "test") { continue }
        $lines = @($ev.script.exec)
        $scriptText = ($lines -join "`n")

        # --- status assertions ---
        foreach ($m in [regex]::Matches($scriptText, "pm\.response\.to\.have\.status\((\d+)\)")) {
            $expected = [int]$m.Groups[1].Value
            Add-TestResult $name "Status $expected" ($code -eq $expected) "(got $code)"
        }
        foreach ($m in [regex]::Matches($scriptText, "pm\.expect\(pm\.response\.code\)\.to\.be\.oneOf\(\[([^\]]+)\]\)")) {
            $allowed = @($m.Groups[1].Value -split ',' | ForEach-Object { [int]$_.Trim() })
            Add-TestResult $name "Status oneOf [$($allowed -join ',')]" ($code -in $allowed) "(got $code)"
        }

        # --- header checks ---
        if ($scriptText -match "Content-Security-Policy") {
            $csp = $resp.Headers["Content-Security-Policy"]
            if (-not $csp) { $csp = $resp.Headers["content-security-policy"] }
            Add-TestResult $name "Header Content-Security-Policy" ($null -ne $csp -and $csp.Count -gt 0)
            if ($scriptText -match "unsafe-inline") {
                $cspVal = if ($csp -is [array]) { $csp[0] } else { [string]$csp }
                Add-TestResult $name "CSP sin unsafe-inline" ($cspVal -notmatch "unsafe-inline")
            }
        }
        foreach ($hdr in @("Referrer-Policy", "X-Content-Type-Options")) {
            if ($scriptText -match [regex]::Escape($hdr)) {
                $val = $resp.Headers[$hdr]
                if (-not $val) { $val = $resp.Headers[$hdr.ToLower()] }
                Add-TestResult $name "Header $hdr" ($null -ne $val -and $val.Count -gt 0)
            }
        }

        # --- body string checks ---
        if ($scriptText -match 'not\.include.*password') {
            Add-TestResult $name "JSON sin password" ($text -notmatch '"password"')
        }
        if ($scriptText -match "not\.include\('<script>'\)") {
            $desc = if ($json) { [string]$json.descripcion } else { "" }
            Add-TestResult $name "Sin tag script" ($desc -notmatch '<script>' -and $desc -notmatch '</script>')
        }
        if ($scriptText -match 'pm\.expect\(pm\.response\.json\(\)\.token\)\.to\.be\.undefined') {
            $hasToken = ($null -ne $json -and $null -ne $json.token)
            Add-TestResult $name "No retorna token" (-not $hasToken)
        }
        if ($scriptText -match 'pm\.expect\(pm\.response\.code\)\.to\.not\.eql\(403\)') {
            Add-TestResult $name "No es 403 CSRF" ($code -ne 403)
        }

        # --- json structure ---
        if ($scriptText -match "pm\.expect\(pm\.response\.json\(\)\)\.to\.be\.an\('array'\)") {
            Add-TestResult $name "Respuesta es array" ($json -is [Array])
        }
        if ($scriptText -match "pm\.expect\(pm\.response\.json\(\)\.length\)\.to\.be\.at\.least\(1\)") {
            Add-TestResult $name "Lista con al menos 1 elemento" ($json -is [Array] -and $json.Count -ge 1)
        }
        if ($scriptText -match "anonymizedCount") {
            Add-TestResult $name "anonymizedCount presente" ($null -ne $json -and $null -ne $json.anonymizedCount)
        }
        if ($scriptText -match "pm\.expect\(u\)\.to\.have\.property\('username'\)") {
            Add-TestResult $name "Usuario con username" ($null -ne $json -and $json.Count -ge 1 -and $null -ne $json[0].username)
        }
        if ($scriptText -match "pm\.expect\(u\)\.to\.have\.property\('roles'\)") {
            Add-TestResult $name "Usuario con roles" ($null -ne $json -and $json.Count -ge 1 -and $null -ne $json[0].roles)
        }
        if ($scriptText -match "pm\.expect\(json\.secret\)\.to\.be\.a\('string'\)") {
            Add-TestResult $name "MFA secret presente" ($null -ne $json -and $json.secret -is [string] -and $json.secret.Length -gt 0)
        }
        if ($scriptText -match "pm\.expect\(json\.qrUri\)\.to\.be\.a\('string'\)") {
            Add-TestResult $name "MFA qrUri presente" ($null -ne $json -and $json.qrUri -is [string] -and $json.qrUri.Length -gt 0)
        }
        if ($scriptText -match "pm\.expect\(json\.token\)\.to\.be\.a\('string'\)") {
            $tok = if ($json.accessToken) { $json.accessToken } elseif ($json.token) { $json.token } else { $null }
            Add-TestResult $name "Token presente" ($null -ne $tok)
        }
        if ($scriptText -match "mfaRequired") {
            $mfa = if ($null -ne $json) { [bool]$json.mfaRequired } else { $true }
            Add-TestResult $name "mfaRequired false" (-not $mfa)
        }
        if ($scriptText -match "pm\.expect\(j\.accessToken\)\.to\.be\.a\('string'\)") {
            Add-TestResult $name "accessToken presente" ($null -ne $json -and $json.accessToken -is [string])
        }
        if ($scriptText -match "pm\.expect\(j\.accessToken \|\| j\.token\)\.to\.be\.a\('string'\)") {
            $tok = if ($json.accessToken) { $json.accessToken } elseif ($json.token) { $json.token } else { $null }
            Add-TestResult $name "Token presente" ($null -ne $tok)
        }

        # --- collection variable setters ---
        if ($scriptText -match "pm\.collectionVariables\.set\('tokenCliente',\s*j\.accessToken \|\| j\.token\)") {
            $tok = if ($json.accessToken) { $json.accessToken } elseif ($json.token) { $json.token } else { "" }
            $script:vars["tokenCliente"] = $tok
        }
        if ($scriptText -match "pm\.collectionVariables\.set\('tokenEmpleado'") {
            $script:vars["tokenEmpleado"] = if ($json.accessToken) { $json.accessToken } else { $json.token }
        }
        if ($scriptText -match "pm\.collectionVariables\.set\('tokenGerente'") {
            $script:vars["tokenGerente"] = if ($json.accessToken) { $json.accessToken } else { $json.token }
        }
        if ($scriptText -match "refreshTokenCliente" -and $scriptText -match "pm\.collectionVariables\.set\('refreshTokenCliente'") {
            if ($json.refreshToken) { $script:vars["refreshTokenCliente"] = $json.refreshToken }
        }
        if ($scriptText -match "pm\.collectionVariables\.set\('categoriaId'") {
            if ($json.id) { $script:vars["categoriaId"] = $json.id }
        }
        if ($scriptText -match "pm\.collectionVariables\.set\('productoId'") {
            if ($json.id) { $script:vars["productoId"] = $json.id }
        }
        if ($scriptText -match "pm\.collectionVariables\.set\('productoDeleteId'") {
            if ($json.id) { $script:vars["productoDeleteId"] = $json.id }
        }
        if ($scriptText -match "pm\.collectionVariables\.set\('ventaId'") {
            if ($json.id) { $script:vars["ventaId"] = $json.id }
        }
        if ($scriptText -match "pm\.collectionVariables\.set\('productoXssId'") {
            if ($json.id) { $script:vars["productoXssId"] = $json.id }
        }
        if ($scriptText -match "pm\.collectionVariables\.set\('mfaSecret'") {
            if ($json.secret) { $script:vars["mfaSecret"] = $json.secret }
        }
        if ($scriptText -match "cliente1" -and $scriptText -match "clienteId") {
            if ($json -is [Array]) {
                $c = $json | Where-Object { $_.username -eq "cliente1" } | Select-Object -First 1
                if ($c) { $script:vars["clienteId"] = $c.id }
            }
        }
        if ($scriptText -match "empleado1" -and $scriptText -match "empleadoId") {
            if ($json -is [Array]) {
                $e = $json | Where-Object { $_.username -eq "empleado1" } | Select-Object -First 1
                if ($e) { $script:vars["empleadoId"] = $e.id }
            }
        }
        if ($scriptText -match "pm\.collectionVariables\.set\('productoStock'") {
            if ($null -ne $json -and $null -ne $json.stock) { $script:vars["productoStock"] = $json.stock }
            if ($null -ne $json -and $null -ne $json.id) { $script:vars["productoId"] = $json.id }
        }
        if ($scriptText -match "include\('Stock'\)") {
            $err = if ($null -ne $json -and $json.error) { [string]$json.error } else { "" }
            Add-TestResult $name "Error includes Stock" ($err -match "Stock")
        }
        if ($scriptText -match "include\('Producto'\)") {
            $err = if ($null -ne $json -and $json.error) { [string]$json.error } else { "" }
            Add-TestResult $name "Error includes Producto" ($err -match "Producto")
        }
        if ($scriptText -match "include\('Entrada'\)") {
            $err = if ($null -ne $json -and $json.error) { [string]$json.error } else { "" }
            Add-TestResult $name "Error includes Entrada" ($err -match "Entrada")
        }
        if ($scriptText -match "usuario\.id\)\.to\.eql") {
            $expected = [int]$script:vars["clienteId"]
            $actual = if ($null -ne $json -and $json.usuario) { [int]$json.usuario.id } else { -1 }
            Add-TestResult $name "Usuario correcto en carrito" ($actual -eq $expected) "(expected $expected got $actual)"
        }
        if ($scriptText -match "producto\.id\)\.to\.eql" -and $scriptText -match "Producto correcto") {
            $expected = [int]$script:vars["productoId"]
            $actual = if ($null -ne $json -and $json.producto) { [int]$json.producto.id } else { -1 }
            Add-TestResult $name "Producto correcto en carrito" ($actual -eq $expected) "(expected $expected got $actual)"
        }
        if ($scriptText -match "Producto asociado correcto") {
            $expected = [int]$script:vars["productoId"]
            $actual = if ($null -ne $json -and $json.producto) { [int]$json.producto.id } else { -1 }
            Add-TestResult $name "Producto asociado correcto" ($actual -eq $expected) "(expected $expected got $actual)"
        }
        if ($scriptText -match "tipoMovimiento\)\.to\.eql\('Salida'\)") {
            $tipo = if ($null -ne $json) { [string]$json.tipoMovimiento } else { "" }
            Add-TestResult $name "Tipo movimiento Salida" ($tipo -eq "Salida")
        }
        if ($scriptText -match "detalles\)\.to\.have\.property\('tipoMovimiento'\)") {
            $has = ($null -ne $json -and $null -ne $json.detalles -and $json.detalles.PSObject.Properties.Name -contains "tipoMovimiento")
            Add-TestResult $name "Detalle validacion tipoMovimiento" $has
        }
        if ($scriptText -match "json\.producto\.id\)\.to\.eql") {
            $expected = [int]$script:vars["productoId"]
            $actual = if ($null -ne $json -and $json.producto) { [int]$json.producto.id } else { -1 }
            Add-TestResult $name "Producto id en respuesta" ($actual -eq $expected) "(expected $expected got $actual)"
        }
        if ($scriptText -match "pm\.collectionVariables\.set\('tokenCliente',\s*j\.accessToken\)") {
            if ($json.accessToken) { $script:vars["tokenCliente"] = $json.accessToken }
            if ($json.refreshToken) { $script:vars["refreshTokenCliente"] = $json.refreshToken }
        }
    }
}

function Get-LeafItems([object[]]$items, [System.Collections.Generic.List[object]]$acc) {
    foreach ($it in $items) {
        if ($it.item) {
            Get-LeafItems $it.item $acc
        } elseif ($it.request) {
            $acc.Add($it)
        }
    }
}

# --- main ---
if (-not (Test-Path $CollectionPath)) {
    throw "No se encontro coleccion: $CollectionPath"
}

$collection = Get-Content $CollectionPath -Raw | ConvertFrom-Json
$script:vars["baseUrl"] = $BaseUrl
if (Test-Path $EnvironmentPath) {
    $postmanEnv = Get-Content $EnvironmentPath -Raw | ConvertFrom-Json
    foreach ($v in @($postmanEnv.values)) {
        if ($v.enabled) { $script:vars[$v.key] = $v.value }
    }
    Write-Host "Environment: $($postmanEnv.name)"
}
foreach ($v in @($collection.variable)) {
    if ($v.key) { $script:vars[$v.key] = $v.value }
}

Write-Host "=== Postman Collection Runner ===" -ForegroundColor Yellow
Write-Host "Coleccion: $($collection.info.name)"
Write-Host "Base URL:  $BaseUrl`n"

try {
    Invoke-WebRequest -Uri "$BaseUrl/public/hola" -UseBasicParsing -TimeoutSec 5 | Out-Null
} catch {
    throw "La aplicacion no responde en $BaseUrl. Ejecuta: .\mvnw.cmd spring-boot:run"
}

$leaves = New-Object System.Collections.Generic.List[object]
Get-LeafItems $collection.item $leaves

foreach ($leaf in $leaves) {
    # Pre-request scripts (Postman prerequest)
    $preEvents = @($leaf.event) | Where-Object { $_.listen -eq "prerequest" }
    foreach ($pre in $preEvents) {
        $preText = ($pre.script.exec -join "`n")
        if ($preText -match "catSuffix.*Date\.now") {
            $script:vars["catSuffix"] = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        }
        if ($preText -match "bruteTestUser") {
            $script:vars["bruteTestUser"] = "cliente_brute_$([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())"
        }
    }

    $resp = Invoke-PostmanRequest $leaf
    if ($resp.Error) { continue }
    Invoke-PostmanTests $leaf $resp
}

Write-Host "`n=== RESUMEN ===" -ForegroundColor Yellow
$passed = @($script:results | Where-Object { $_.Result -eq "PASS" }).Count
$failed = @($script:results | Where-Object { $_.Result -eq "FAIL" }).Count
Write-Host "Requests: $($leaves.Count) | Tests PASS: $passed | Tests FAIL: $failed | Errores HTTP: $script:requestFailures"

if ($failed -gt 0 -or $script:requestFailures -gt 0) {
    Write-Host "`nTests fallidos:" -ForegroundColor Red
    $script:results | Where-Object { $_.Result -eq "FAIL" } | Format-Table -AutoSize
    exit 1
}

Write-Host "`nColeccion Postman: TODOS LOS TESTS PASARON" -ForegroundColor Green
exit 0
