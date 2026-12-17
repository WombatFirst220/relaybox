# Rauchtest von rb ohne Cockpit unter Windows (docs/featureplan.md, RF-37), laeuft im CI-Job test-windows.
# Pool, Projekte, Konfiguration und Zustand liegen in einem Temp-Ordner - nie die echte Einrichtung.
# Geprueft: rb --version, rb hilfe, rb neu mit Umlauten, rb status, rb show V-1; die Ausgabe Byte fuer Byte als UTF-8
# (in eine Pipe umgeleitet: keine Escape-Folgen), NO_COLOR=1, rb hilfe nennt keinen Unix-Pfad.
# Aufruf: pwsh ./scripts/rauchtest-windows.ps1 [-Rb <Pfad zu rb.exe>]   (ohne -Rb: .build\debug\rb.exe)
# Die Datei bleibt ASCII: Umlaute stehen als `u{...}, damit es nicht darauf ankommt, wie PowerShell sie liest.
param([string]$Rb = (Join-Path $PSScriptRoot '..\.build\debug\rb.exe'))

$ErrorActionPreference = 'Stop'
$Rb = (Resolve-Path $Rb).Path
$work = Join-Path ([IO.Path]::GetTempPath()) ("relaybox-rauchtest-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $work | Out-Null
foreach ($sub in 'pool', 'projekte', 'state') { New-Item -ItemType Directory -Path (Join-Path $work $sub) | Out-Null }
$baseEnv = @{
    RELAYBOX_POOL     = (Join-Path $work 'pool')
    RELAYBOX_PROJECTS = (Join-Path $work 'projekte')
    RELAYBOX_CONFIG   = (Join-Path $work 'config')
    RELAYBOX_STATE    = (Join-Path $work 'state')
}
$failures = New-Object System.Collections.Generic.List[string]

# rb mit eigenen Argumenten (jedes ein Element, ohne Shell) - stdout als rohe Bytes, stderr als Text
function Invoke-Rb([string[]]$Arguments, [hashtable]$Extra = @{}) {
    $psi = [System.Diagnostics.ProcessStartInfo]::new($Rb)
    foreach ($a in $Arguments) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardErrorEncoding = [Text.UTF8Encoding]::new($false)
    foreach ($k in $baseEnv.Keys) { $psi.Environment[$k] = $baseEnv[$k] }
    foreach ($k in $Extra.Keys) { $psi.Environment[$k] = $Extra[$k] }
    $p = [System.Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $buffer = [IO.MemoryStream]::new()
    $p.StandardOutput.BaseStream.CopyTo($buffer)
    $p.WaitForExit()
    [pscustomobject]@{ Code = $p.ExitCode; Out = $buffer.ToArray(); Err = $errTask.Result }
}

function Check([bool]$ok, [string]$what) {
    if ($ok) { Write-Host "ok    $what" } else { Write-Host "FEHLER $what"; $failures.Add($what) }
}

function Same-Bytes([byte[]]$actual, [string]$expected, [string]$what) {
    $want = [Text.UTF8Encoding]::new($false).GetBytes($expected)
    $same = [System.Linq.Enumerable]::SequenceEqual([byte[]]$actual, [byte[]]$want)
    if (-not $same) {
        Write-Host "  erwartet: $([BitConverter]::ToString($want))"
        Write-Host "  bekommen: $([BitConverter]::ToString($actual))"
    }
    Check $same $what
}

function No-Escape([byte[]]$bytes, [string]$what) {
    Check (-not ($bytes -contains 0x1B)) "$what - keine Escape-Folgen"
}

try {
    $title = "Gr`u{00F6}`u{00DF}e pr`u{00FC}fen `u{2013} `u{00E4}`u{00F6}`u{00FC}"

    $r = Invoke-Rb @('--version')
    Check ($r.Code -eq 0) 'rb --version: Exit 0'
    $text = [Text.Encoding]::UTF8.GetString($r.Out)
    Check ($text -match '\Arelaybox \d+\.\d+\.\d+\n\z') "rb --version: eine Zeile mit \n ($($text.Trim()))"

    $r = Invoke-Rb @('hilfe')
    Check ($r.Code -eq 0) 'rb hilfe: Exit 0'
    No-Escape $r.Out 'rb hilfe'
    $help = [Text.Encoding]::UTF8.GetString($r.Out)
    Check ($help.Contains("Windows: PATH-Eintrag")) 'rb hilfe: nennt den PATH-Eintrag unter Windows'
    foreach ($unix in '~/', '/usr/', '/bin', '.local', '/opt/', '$HOME') {
        Check (-not $help.Contains($unix)) "rb hilfe: kein Unix-Pfad ($unix)"
    }
    Check (-not $help.Contains("`r")) 'rb hilfe: Zeilenenden \n (kein \r)'

    $r = Invoke-Rb @('neu', $title)
    Check ($r.Code -eq 0) "rb neu: Exit 0 $($r.Err)"
    Same-Bytes $r.Out "  `u{2713} V-1 angelegt in Eingang: $title`n" 'rb neu: Ausgabe Byte fuer Byte'

    $r = Invoke-Rb @('status')
    Check ($r.Code -eq 0) "rb status: Exit 0 $($r.Err)"
    No-Escape $r.Out 'rb status'

    $r = Invoke-Rb @('show', 'V-1')
    Check ($r.Code -eq 0) "rb show V-1: Exit 0 $($r.Err)"
    $rule = "`u{2500}" * 64
    Same-Bytes $r.Out "`n  V-1 `u{00B7} $title  `u{00B7}  Eingang `u{00B7} Ideen`n  $rule`n`n" 'rb show V-1: Ausgabe Byte fuer Byte'

    $r = Invoke-Rb @('ideen', '--alle') @{ NO_COLOR = '1' }
    Check ($r.Code -eq 0) "rb ideen --alle mit NO_COLOR=1: Exit 0 $($r.Err)"
    No-Escape $r.Out 'rb ideen --alle mit NO_COLOR=1'
    Check ([Text.Encoding]::UTF8.GetString($r.Out).Contains($title)) 'rb ideen --alle: Titel mit Umlauten'
}
finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) {
    Write-Host "$($failures.Count) Pruefung(en) fehlgeschlagen."
    exit 1
}
Write-Host 'Rauchtest bestanden.'
