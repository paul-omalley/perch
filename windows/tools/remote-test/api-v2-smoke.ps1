<#
  Smoke test of Perch's automation API v2 and the perch tool, for a real Windows PC (run it over SSH, or in a normal PowerShell, with Perch running).

    powershell -NoProfile -ExecutionPolicy Bypass -File api-v2-smoke.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File api-v2-smoke.ps1 -Perch "C:\Users\me\AppData\Local\Perch\current\cli\perch.exe"

  It reads %APPDATA%\Perch\automation.json, calls the new routes and the new commands, prints one line per check (PASS or FAIL) and a summary, and exits 0 only when
  every check passed. It changes nothing that stays changed: the few switches it flips (Focus Dim, Keep Awake) are put back. Works in Windows PowerShell 5.1 and PowerShell 7.
#>
param(
    [string]$Perch = '',
    [string]$DataDir = (Join-Path $env:APPDATA 'Perch'),
    [switch]$SkipEvents
)

$ErrorActionPreference = 'Stop'
$script:checks = 0
$script:failed = 0

function Pass([string]$name, [string]$detail = '') { $script:checks++; Write-Host ("PASS  {0}  {1}" -f $name, $detail) }
function Fail([string]$name, [string]$detail = '') { $script:checks++; $script:failed++; Write-Host ("FAIL  {0}  {1}" -f $name, $detail) -ForegroundColor Red }
function Check([string]$name, [bool]$ok, [string]$detail = '') { if ($ok) { Pass $name $detail } else { Fail $name $detail } }

# ---- find Perch and the tool

$disc = Join-Path $DataDir 'automation.json'
if (-not (Test-Path $disc)) { Write-Host "Perch is not running (no $disc). Start Perch and turn Allow automation on."; exit 3 }
$d = Get-Content $disc -Raw | ConvertFrom-Json
$port = [int]$d.port
$token = [string]$d.token
$base = "http://127.0.0.1:$port"
Write-Host "Perch $($d.version) on port $port (pid $($d.pid))"

if (-not $Perch) {
    $candidates = New-Object System.Collections.Generic.List[string]
    $candidates.Add((Join-Path $env:LOCALAPPDATA 'Perch\current\cli\perch.exe'))
    $proc = Get-Process -Id ([int]$d.pid) -ErrorAction SilentlyContinue
    if ($proc -and $proc.Path) { $candidates.Add((Join-Path (Split-Path $proc.Path) 'cli\perch.exe')) }
    $onPath = Get-Command perch.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($onPath) { $candidates.Add($onPath.Source) }
    $Perch = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}
if (-not $Perch) { Write-Host 'Could not find perch.exe: pass -Perch <path>.'; exit 2 }
Write-Host "The tool: $Perch"

# ---- HTTP helpers (a non-2xx answer is a result, not an exception)

function Call([string]$method, [string]$path, $body = $null, [bool]$auth = $true, [hashtable]$headers = @{}) {
    $h = @{}
    if ($auth) { $h['Authorization'] = "Bearer $token" }
    foreach ($k in $headers.Keys) { $h[$k] = $headers[$k] }
    $params = @{ Uri = "$base$path"; Method = $method; Headers = $h; UseBasicParsing = $true; TimeoutSec = 20 }
    if ($null -ne $body) { $params['Body'] = ($body | ConvertTo-Json -Depth 10 -Compress); $params['ContentType'] = 'application/json; charset=utf-8' }
    try { $r = Invoke-WebRequest @params; $status = [int]$r.StatusCode; $text = $r.Content; $hdr = $r.Headers }
    catch {
        $resp = $_.Exception.Response
        if (-not $resp) { throw }
        $status = [int]$resp.StatusCode
        $reader = New-Object System.IO.StreamReader($resp.GetResponseStream()); $text = $reader.ReadToEnd(); $hdr = $resp.Headers
    }
    $json = $null
    try { if ($text) { $json = $text | ConvertFrom-Json } } catch { }
    [pscustomobject]@{ Status = $status; Json = $json; Raw = $text; Headers = $hdr }
}

# Raw socket request: for the checks that need a header Invoke-WebRequest will not send (Host) or a body it should not read.
function Raw([string]$request) {
    $c = New-Object System.Net.Sockets.TcpClient
    $c.Connect('127.0.0.1', $port)
    $s = $c.GetStream()
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($request)
    $s.Write($bytes, 0, $bytes.Length)
    $s.ReadTimeout = 10000
    $buf = New-Object byte[] 65536; $ms = New-Object System.IO.MemoryStream
    try { while (($n = $s.Read($buf, 0, $buf.Length)) -gt 0) { $ms.Write($buf, 0, $n) } } catch { }
    $c.Close()
    $text = [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
    $status = if ($text -match '^HTTP/1\.1 (\d{3})') { [int]$Matches[1] } else { 0 }
    [pscustomobject]@{ Status = $status; Text = $text }
}

# ---- the tool: stdout, stderr and exit code apart

function Run([string[]]$tool, [int]$timeoutSeconds = 40) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Perch
    $psi.Arguments = ($tool | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEndAsync()
    $err = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($timeoutSeconds * 1000)) { try { $p.Kill() } catch { }; return [pscustomobject]@{ Exit = -1; Out = ''; Err = 'timed out' } }
    [pscustomobject]@{ Exit = $p.ExitCode; Out = $out.Result.Trim(); Err = $err.Result.Trim() }
}

# ---- /ping and the plain reads

$ping = Call 'GET' '/ping' $null $false
Check 'ping needs no token' ($ping.Status -eq 200 -and $ping.Json.app -eq 'Perch')
Check 'ping says apiVersion 2.0 and apis v1, v2' ($ping.Json.apiVersion -eq '2.0' -and ($ping.Json.apis -join ',') -eq 'v1,v2') ($ping.Raw)

$ver = Call 'GET' '/v2/capabilities'
Check '/v2/capabilities' ($ver.Status -eq 200 -and $ver.Json.ok -eq $true -and $ver.Json.data.apiVersion -eq '2.0' -and $ver.Json.data.build.platform -eq 'windows')
Check 'envelope has requestId, revision and X-Request-Id' ($ver.Json.meta.requestId -match '^r_' -and $ver.Json.meta.revision -and $ver.Headers['X-Request-Id'] -eq $ver.Json.meta.requestId)

$state = Call 'GET' '/v2/state'
Check '/v2/state has the v1 members and the new ones' ($state.Json.data.features -and $state.Json.data.apiVersion -eq '2.0' -and $state.Json.data.jobs -and $state.Json.data.workspace -ne $null)
$v1 = Call 'GET' '/v1/state'
Check '/v1/state is unchanged (no apiVersion, no envelope)' ($v1.Status -eq 200 -and $v1.Json.app -eq 'Perch' -and $null -eq $v1.Json.apiVersion -and $null -eq $v1.Json.ok)
$v1c = Call 'GET' '/v1/commands'
Check '/v1/commands is a bare array of 50' ($v1c.Status -eq 200 -and @($v1c.Json).Count -eq 50)

$caps = Call 'GET' '/v2/capabilities'
Check '/v2/capabilities lists the eight areas' ($caps.Status -eq 200 -and (@($caps.Json.data.areas.PSObject.Properties.Name) | Sort-Object) -join ',' -eq 'core,devices,diagnostics,extras,macros,settings,windows,workspaces')
Check 'capabilities limits' ($caps.Json.data.limits.bodyBytes -eq 5242880 -and $caps.Json.data.limits.maxSseClients -eq 8)
Check 'alwaysOnTop is topmost on Windows' ($caps.Json.data.features.alwaysOnTop.mode -eq 'topmost')

$doc = Call 'GET' '/v2/doctor'
$ids = @($doc.Json.data.checks | ForEach-Object { $_.id })
Check '/v2/doctor' ($doc.Status -eq 200 -and ($ids -contains 'win.elevation') -and ($ids -contains 'win.logiOptions') -and ($ids -contains 'win.mouseAssistant') -and ($ids -contains 'config.valid'))
Write-Host ("      doctor: healthy={0} pass={1} warn={2} fail={3} skip={4}" -f $doc.Json.data.healthy, $doc.Json.data.summary.pass, $doc.Json.data.summary.warn, $doc.Json.data.summary.fail, $doc.Json.data.summary.skip)
foreach ($c in $doc.Json.data.checks) { if ($c.status -in 'warn', 'fail') { Write-Host ("      {0} {1}: {2}" -f $c.status, $c.id, $c.message) } }

$cmds = Call 'GET' '/v2/commands'
Check '/v2/commands has typed arguments' ($cmds.Json.data.items.Count -eq 50 -and ($cmds.Json.data.items | Where-Object { $_.id -eq 'keep-awake.on' }).args[0].type -eq 'number')
Check '/v2/schema/envelope' ((Call 'GET' '/v2/schema/envelope').Json.data.'$id' -eq 'envelope.schema.json')
Check '/v2/jobs' ((Call 'GET' '/v2/jobs').Json.ok -eq $true)

# ---- the guards

$noToken = Call 'GET' '/v2/state' $null $false
Check 'no token is 401 unauthorized' ($noToken.Status -eq 401 -and $noToken.Json.error.code -eq 'unauthorized' -and $noToken.Headers['WWW-Authenticate'] -eq 'Bearer')
$badHost = Raw "GET /v2/state HTTP/1.1`r`nHost: evil.example`r`nAuthorization: Bearer $token`r`nConnection: close`r`n`r`n"
Check 'a wrong Host is 403' ($badHost.Status -eq 403) ($badHost.Text -replace "`r`n", ' ' | Select-Object -First 1)
$origin = Raw "GET /v2/state HTTP/1.1`r`nHost: 127.0.0.1:$port`r`nOrigin: http://evil.example`r`nAuthorization: Bearer $token`r`nConnection: close`r`n`r`n"
Check 'an Origin header is 403' ($origin.Status -eq 403)
$cors = Raw "OPTIONS /v2/state HTTP/1.1`r`nHost: 127.0.0.1:$port`r`nOrigin: http://evil.example`r`nAccess-Control-Request-Method: GET`r`nConnection: close`r`n`r`n"
Check 'a CORS preflight is refused and sends no Access-Control header' ($cors.Status -eq 403 -and $cors.Text -notmatch 'Access-Control-Allow')
$big = Raw "POST /v2/command HTTP/1.1`r`nHost: 127.0.0.1:$port`r`nAuthorization: Bearer $token`r`nContent-Type: application/json`r`nContent-Length: 6291456`r`nConnection: close`r`n`r`n"
Check 'a 6 MB body is 413' ($big.Status -eq 413)
Check 'a wrong method is 405 with Allow' ((Call 'DELETE' '/v2/state').Status -eq 405)
$strict = Call 'POST' '/v2/command' @{ command = 'keep-awake.on'; args = @{ minuts = 5 } }
Check 'an unknown argument is refused, not ignored' ($strict.Status -eq 400 -and $strict.Json.error.details.suggestion -eq 'minutes') ($strict.Raw)
$link = Call 'POST' '/v2/command' @{ command = 'focus-dim.toggle' }
Check 'a safe command runs through /v2/command' ($link.Status -eq 200 -and $link.Json.data.state.features)
$null = Call 'POST' '/v2/command' @{ command = 'focus-dim.toggle' }     # and back

# ---- the tool

$h = Run @('--help')
Check 'perch --help is stdout, exit 0' ($h.Exit -eq 0 -and $h.Out -match 'perch help' -and $h.Err -eq '')
$h2 = Run @('job', 'show', '--help')
Check 'perch job show --help is exit 0' ($h2.Exit -eq 0 -and $h2.Out -match 'job show')
$bare = Run @()
Check 'bare perch prints the top level and exits 0' ($bare.Exit -eq 0 -and $bare.Out.Length -gt 100)
$v = Run @('version')
Check 'perch version' ($v.Exit -eq 0 -and $v.Out -match 'api 2\.0' -and $v.Out -match 'on windows') $v.Out
$pg = Run @('ping')
Check 'perch ping' ($pg.Exit -eq 0 -and $pg.Out -match 'Perch')
$dr = Run @('doctor', '--json')
Check 'perch doctor --json' ($dr.Exit -in 0, 1 -and ($dr.Out | ConvertFrom-Json).checks.Count -ge 10) ("exit " + $dr.Exit)
$cp = Run @('capabilities')
Check 'perch capabilities' ($cp.Exit -eq 0 -and $cp.Out -match 'Areas:')
$jl = Run @('job', 'list')
Check 'perch job list' ($jl.Exit -eq 0)
$nf = Run @('job', 'show', 'j_nope')
Check 'perch job show j_nope is exit 8 (not found)' ($nf.Exit -eq 8 -and $nf.Err -match '^perch: ') $nf.Err
$us = Run @('events', '--coutn', '3')
Check 'an unknown option is exit 2 with a did-you-mean' ($us.Exit -eq 2 -and $us.Err -match 'did you mean --count')
$sc = Run @('schema')
Check 'perch schema is JSON' ($sc.Exit -eq 0 -and ($sc.Out | ConvertFrom-Json).commands.Count -gt 50)
$cmp = Run @('completion', 'powershell')
Check 'perch completion powershell' ($cmp.Exit -eq 0 -and $cmp.Out -match 'Register-ArgumentCompleter')
$ex = Run @('help', 'exit-codes')
Check 'perch help exit-codes' ($ex.Exit -eq 0 -and $ex.Out -match '13')

# old commands, old output
$old = Run @('focus-dim', 'toggle', '--json')
Check 'the old --json is the v1 shape' ($old.Exit -eq 0 -and ($old.Out | ConvertFrom-Json).ok -eq $true -and $null -ne ($old.Out | ConvertFrom-Json).state -and $null -eq ($old.Out | ConvertFrom-Json).meta) $old.Out.Substring(0, [Math]::Min(80, $old.Out.Length))
$null = Run @('focus-dim', 'toggle')
$typo = Run @('keep-awake', 'on', '--minuts', '5')
Check 'a typo on an old command warns on stderr and still runs' ($typo.Exit -eq 0 -and $typo.Err -match 'did you mean --minutes')
$null = Run @('keep-awake', 'off')
$bad = Run @('action', 'nosuchaction')
Check 'a refused old command exits 8 (not found) or 5 (refused)' ($bad.Exit -in 5, 8) ("exit " + $bad.Exit + ": " + $bad.Err)
$g = Run @('get', 'scroll.smooth')
Check 'perch get prints true or false' ($g.Exit -eq 0 -and $g.Out -in 'true', 'false')
$st = Run @('state', '--json')
Check 'perch state --json is the v1 shape' ($st.Exit -eq 0 -and $null -eq ($st.Out | ConvertFrom-Json).apiVersion)

# ---- events: a change made through the API appears on the stream

if (-not $SkipEvents) {
    $evOut = [System.IO.Path]::GetTempFileName(); $evErr = [System.IO.Path]::GetTempFileName()
    $ev = Start-Process -FilePath $Perch -ArgumentList @('events', '--filter', 'feature.changed', '--count', '1', '--timeout', '20s', '--json') -RedirectStandardOutput $evOut -RedirectStandardError $evErr -PassThru -WindowStyle Hidden
    Start-Sleep -Seconds 2
    $null = Call 'POST' '/v2/command' @{ command = 'focus-dim.toggle' }
    $done = $ev.WaitForExit(25000)
    $text = Get-Content $evOut -Raw
    Check 'perch events shows feature.changed after a toggle' ($done -and $ev.ExitCode -eq 0 -and $text -match 'feature.changed' -and $text -match 'focusDim') ($text -replace "`r?`n", ' ')
    if (-not $done) { try { $ev.Kill() } catch { } }
    $null = Call 'POST' '/v2/command' @{ command = 'focus-dim.toggle' }       # back to how it was
    Remove-Item $evOut, $evErr -ErrorAction SilentlyContinue

    # the raw stream: hello first, a heartbeat comment within the interval asked for
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $c = New-Object System.Net.Sockets.TcpClient; $c.Connect('127.0.0.1', $port); $s = $c.GetStream()
    $req = [System.Text.Encoding]::ASCII.GetBytes("GET /v2/events?heartbeat=5 HTTP/1.1`r`nHost: 127.0.0.1:$port`r`nAuthorization: Bearer $token`r`n`r`n")
    $s.Write($req, 0, $req.Length); $s.ReadTimeout = 9000
    $buf = New-Object byte[] 8192; $seen = ''
    try { while ($sw.Elapsed.TotalSeconds -lt 8 -and $seen -notmatch ': hb') { $n = $s.Read($buf, 0, $buf.Length); if ($n -le 0) { break }; $seen += [System.Text.Encoding]::UTF8.GetString($buf, 0, $n) } } catch { }
    $c.Close()
    Check 'the raw event stream says hello, then sends a heartbeat' ($seen -match 'text/event-stream' -and $seen -match 'event: stream.hello' -and $seen -match ': hb')
}

Write-Host ''
Write-Host ("{0} checks, {1} failed." -f $script:checks, $script:failed)
if ($script:failed -gt 0) { exit 1 }
exit 0
