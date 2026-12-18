# RF-35 (docs/featureplan.md): runs the probes of the Windows spike and writes the findings to <Out>\ergebnisse.md
# (Markdown table: question · finding · card). Throwaway – runs only in the job „Windows-Spike“
# (.github/workflows/windows-spike.yml) on a GitHub runner, never on a machine of your own: it maps drive letters
# (`subst`, `net use`) and shares a temp folder on the network (removed again at the end).
param(
    [Parameter(Mandatory = $true)] [string] $Out
)
$ErrorActionPreference = "Continue"
$here = $PSScriptRoot
$repo = (Resolve-Path (Join-Path $here "..\..")).Path
$bin = Join-Path $Out "proben"
New-Item -ItemType Directory -Force -Path $Out, $bin | Out-Null
$rows = [System.Collections.Generic.List[string]]::new()

# --- helpers -------------------------------------------------------------------------------------------------------

function Format-Cell([string] $text) {
    $t = ($text -replace "`r", "").Trim()
    if ($t.Length -gt 4000) { $t = $t.Substring(0, 4000) + " …" }
    $t = $t -replace "\|", "\|"
    $t = $t -replace "`n", "<br>"
    if ($t -eq "") { $t = "(keine Ausgabe)" }
    return $t
}

function Add-Row([string] $letter, [string] $question, [string] $finding, [string] $card) {
    $rows.Add("| ($letter) $question | $(Format-Cell $finding) | $card |")
}

# Runs a program with a time limit; stdout (UTF-8), and on a failure the exit code and stderr.
function Invoke-Probe([string] $exe, [string[]] $arguments = @(), [int] $seconds = 90) {
    $info = [System.Diagnostics.ProcessStartInfo]::new($exe)
    foreach ($argument in $arguments) { $info.ArgumentList.Add($argument) }
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.UseShellExecute = $false
    $info.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $info.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    try {
        $process = [System.Diagnostics.Process]::Start($info)
    } catch {
        return "startet nicht: $($_.Exception.Message)"
    }
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    $text = ""
    if (-not $process.WaitForExit($seconds * 1000)) {
        try { $process.Kill($true) } catch { }
        $text = "Zeitgrenze von $seconds s überschritten – beendet.`n"
    }
    $null = $stdout.Wait(5000)
    $null = $stderr.Wait(5000)
    if ($stdout.IsCompleted) { $text += $stdout.Result }
    if ($process.HasExited -and $process.ExitCode -ne 0) {
        $text += "`n(Exit-Code $($process.ExitCode) = 0x$('{0:x8}' -f $process.ExitCode))"
        if ($stderr.IsCompleted -and $stderr.Result.Trim() -ne "") { $text += "`nFehlerausgabe: " + $stderr.Result.Trim() }
    }
    return $text
}

# The first error lines of a compiler or build log, paths shortened.
function Get-ErrorLines([string] $log, [int] $count = 8) {
    $lines = $log -split "`n" | Where-Object { $_ -match "error:" } | ForEach-Object { $_.Replace($repo + "\", "").Trim() }
    return ($lines | Select-Object -Unique | Select-Object -First $count) -join "`n"
}

# Builds one probe of proben\ with swiftc: @{ ok; exe } or @{ ok = $false; text }.
function Build-Probe([string] $name, [string[]] $extra = @()) {
    $source = Join-Path $here "proben\$name.swift"
    $exe = Join-Path $bin "$name.exe"
    $log = (& swiftc $source -o $exe @extra 2>&1 | Out-String)
    $log | Set-Content -Path (Join-Path $Out "uebersetzen-$name.log") -Encoding utf8
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $exe)) {
        return @{ ok = $false; text = "ließ sich nicht übersetzen:`n" + (Get-ErrorLines $log) }
    }
    return @{ ok = $true; exe = $exe }
}

# Builds and runs one probe; the finding for the table.
function Test-Probe([string] $name, [string[]] $arguments = @(), [string[]] $extra = @(), [int] $seconds = 90) {
    $built = Build-Probe $name $extra
    if (-not $built.ok) { return $built.text }
    return Invoke-Probe $built.exe $arguments $seconds
}

function Find-Dumpbin {
    $command = Get-Command dumpbin.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
        $found = & $vswhere -latest -products * -find "VC\Tools\MSVC\**\bin\Hostx64\x64\dumpbin.exe" | Select-Object -First 1
        if ($found) { return $found }
    }
    return $null
}

# The DLLs an .exe needs, from `dumpbin /dependents`.
function Get-Dependents([string] $exe) {
    $dumpbin = Find-Dumpbin
    if (-not $dumpbin) { return "dumpbin nicht gefunden" }
    $output = & $dumpbin /nologo /dependents $exe 2>&1 | Out-String
    $dlls = $output -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match "^\S+\.dll$" }
    return "braucht: " + ($dlls -join ", ")
}

# --- drives for (b), (g), (l): a `subst` drive and a network drive ---------------------------------------------------

$scratch = Join-Path ([System.IO.Path]::GetTempPath()) "rbspike"
$substFolder = Join-Path $scratch "subst-ziel"
$shareFolder = Join-Path $scratch "netz-freigabe"
New-Item -ItemType Directory -Force -Path $substFolder, $shareFolder | Out-Null

$substDrive = $null
foreach ($letter in "R", "Q", "P") {
    if (Test-Path "${letter}:\") { continue }
    & subst.exe "${letter}:" $substFolder
    if ($LASTEXITCODE -eq 0) { $substDrive = "${letter}:"; break }
}
$driveNotes = @("subst-Laufwerk: $(if ($substDrive) { $substDrive } else { 'ließ sich nicht anlegen' })")

$netDrive = $null
$shareMade = $false
try {
    $everyone = [System.Security.Principal.SecurityIdentifier]::new("S-1-1-0").Translate([System.Security.Principal.NTAccount]).Value
    New-SmbShare -Name "rbspike" -Path $shareFolder -FullAccess $everyone -ErrorAction Stop | Out-Null
    $shareMade = $true
} catch {
    $driveNotes += "New-SmbShare: $($_.Exception.Message)"
}
$shareTargets = @()
if ($shareMade) { $shareTargets += "\\localhost\rbspike" }
$shareTargets += "\\localhost\C$"
foreach ($target in $shareTargets) {
    foreach ($letter in "S", "T", "U") {
        if (Test-Path "${letter}:\") { continue }
        $null = & net.exe use "${letter}:" $target /persistent:no 2>&1
        if ($LASTEXITCODE -eq 0) { $netDrive = "${letter}:"; $driveNotes += "Netzlaufwerk: $netDrive → $target"; break }
    }
    if ($netDrive) { break }
}
if (-not $netDrive) { $driveNotes += "Netzlaufwerk: ließ sich nicht verbinden" }

$extraFolders = @()
if ($substDrive) { $extraFolders += "$substDrive\" }
if ($netDrive) { $extraFolders += "$netDrive\" }

# --- questions (a) – (l) ---------------------------------------------------------------------------------------------

Add-Row "a" 'Form von `URL(fileURLWithPath: "C:\\Users\\a").path` und verwandten Werten' (Test-Probe "a-pfade") "RF-32, RF-36a, RF-36b"

$trash = Build-Probe "b-trashitem"
if ($trash.ok) {
    $finding = "übersetzt (gibt es)`n" + (Invoke-Probe $trash.exe $extraFolders)
} else {
    $finding = "gibt es nicht – " + $trash.text
}
Add-Row "b" 'Gibt es `FileManager.trashItem`?' $finding "RF-39"

Add-Row "c" 'Ersetzt atomares Schreiben eine Datei, die ein anderer Prozess offen hat?' (Test-Probe "c-atomar" @() @() 60) "RF-36c"

Add-Row "d" 'Wie behandelt `Process` eine `.cmd` mit dem Argument `a&echo X`?' (Test-Probe "d-cmd") "RF-38"

# (e) static build: a small Foundation program, and rb itself when its plain build worked
$staticNotes = @()
Push-Location (Join-Path $here "statisch")
$log = (& swift build -c release --static-swift-stdlib 2>&1 | Out-String)
$log | Set-Content -Path (Join-Path $Out "statisch-probe.log") -Encoding utf8
if ($LASTEXITCODE -eq 0) {
    $exe = Join-Path (Get-Location) ".build\release\statisch.exe"
    $staticNotes += "Probe-Programm mit Foundation: baut · $(Get-Dependents $exe) · Start: $((Invoke-Probe $exe).Trim())"
} else {
    $staticNotes += "Probe-Programm mit Foundation: baut nicht`n" + (Get-ErrorLines $log)
}
Pop-Location
$rbExit = Get-Content -Path (Join-Path $Out "build-rb.exit") -ErrorAction SilentlyContinue
if ("$rbExit".Trim() -eq "0") {
    Push-Location $repo
    $log = (& swift build -c release --static-swift-stdlib --product rb 2>&1 | Out-String)
    $log | Set-Content -Path (Join-Path $Out "statisch-rb.log") -Encoding utf8
    if ($LASTEXITCODE -eq 0) {
        $staticNotes += "rb.exe: baut · $(Get-Dependents (Join-Path $repo '.build\release\rb.exe'))"
    } else {
        $staticNotes += "rb.exe: baut statisch nicht`n" + (Get-ErrorLines $log)
    }
    Pop-Location
} else {
    # single quotes: PowerShell takes „ and “ for a double quote and would end a "…" string there
    $staticNotes += 'rb.exe: übersprungen – rb baut unter Windows noch nicht (Schritt „Build rb“)'
}
Add-Row "e" 'Baut `swift build -c release --static-swift-stdlib`, und welche DLLs braucht das Ergebnis (`dumpbin /dependents`)?' ($staticNotes -join "`n") "RF-44"

Add-Row "f" 'Gibt es `Get-Clipboard -Format Image` in `powershell.exe`?' (Invoke-Probe "powershell.exe" @("-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", (Join-Path $here "proben\f-zwischenablage.ps1"))) "RF-42"

Add-Row "g" '`SHFileOperationW` mit `FOF_ALLOWUNDO` auf einem Temp-Ordner, einem `subst`-Laufwerk und einem Netzlaufwerk' ((Test-Probe "g-papierkorb" $extraFolders @("-lShell32")) + "`n" + ($driveNotes -join "`n")) "RF-39"

Add-Row "h" 'Übersetzt `_write` im Textmodus `\n` → `\r\n`?' (Test-Probe "h-textmodus") "RF-37"

$env:SPIKE_KONSOLE_DATEI = Join-Path $Out "konsole.txt"
$consoleRun = Test-Probe "i-konsole" @() @() 60
$consoleFile = $env:SPIKE_KONSOLE_DATEI
$finding = if (Test-Path $consoleFile) { Get-Content -Path $consoleFile -Raw -Encoding utf8 } else { $consoleRun }
Add-Row "i" 'Kann conhost 24-Bit-Farbe und markiertes Einfügen (`?2004`)?' ($finding + "`n(Einfügen selbst nur von Hand – RF-47)") "RF-37, RF-40"

Add-Row "j" 'Öffnet `CreateFileW(…, FILE_FLAG_OPEN_NO_RECALL)` eine Nur-online-Datei, ohne das Laden auszulösen; was liefert `ReadFile`?' ((Test-Probe "j-nur-online") + "`n(mit echtem Sync-Dienst: RF-47)") "RF-41"

$dynamic = Test-Probe "k-cfapi-dynamisch"
$direct = Build-Probe "k-cfapi-direkt" @("-lcldapi")
$directText = if ($direct.ok) { "aus dem WinSDK-Modul: übersetzt`n" + (Invoke-Probe $direct.exe) } else { "aus dem WinSDK-Modul: " + $direct.text }
Add-Row "k" 'Lässt sich `CfGetSyncRootInfoByPath` aus Swift aufrufen, und was liefert es für einen gewöhnlichen Ordner?' ("zur Laufzeit geladen: $dynamic`n$directText") "RF-41, RF-72"

Add-Row "l" 'Was melden `GetDriveTypeW` und `GetVolumeInformationW` für ein `subst`-Laufwerk und ein Netzlaufwerk?' ((Test-Probe "l-laufwerke" $extraFolders) + "`n" + ($driveNotes -join "`n")) "RF-72"

# --- clean up the drives ----------------------------------------------------------------------------------------------

if ($netDrive) { $null = & net.exe use $netDrive /delete /y 2>&1 }
if ($shareMade) { Remove-SmbShare -Name "rbspike" -Force -ErrorAction SilentlyContinue }
if ($substDrive) { & subst.exe $substDrive /D }

# --- the report ------------------------------------------------------------------------------------------------------

$report = [System.Collections.Generic.List[string]]::new()
$report.Add("# Windows-Spike (RF-35) – Ergebnisse")
$report.Add("")
$swiftVersion = (Get-Content -Path (Join-Path $Out "swift-version.txt") -ErrorAction SilentlyContinue | Select-Object -First 1)
$system = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue)
$report.Add("Swift: $swiftVersion · System: $($system.Caption) $($system.Version) · Lauf: $env:GITHUB_SHA")
$report.Add("")
$report.Add("## Bauen")
$report.Add("")
$report.Add("| Schritt | Ergebnis |")
$report.Add("|---|---|")
$details = [System.Collections.Generic.List[string]]::new()
foreach ($step in @(@("relayboxcore", 'swift build --target RelayboxCore'), @("rb", 'swift build --product rb'), @("tests", 'swift build --build-tests'))) {
    $exitFile = Join-Path $Out "build-$($step[0]).exit"
    $logFile = Join-Path $Out "build-$($step[0]).log"
    if (-not (Test-Path $exitFile)) {
        $report.Add("| ``$($step[1])`` | lief nicht |")
        continue
    }
    $code = (Get-Content -Path $exitFile -Raw).Trim()
    $log = if (Test-Path $logFile) { Get-Content -Path $logFile -Raw } else { "" }
    $errors = @($log -split "`n" | Where-Object { $_ -match "error:" } | ForEach-Object { $_.Replace($repo + "\", "").Trim() } | Select-Object -Unique)
    $errors | Set-Content -Path (Join-Path $Out "fehler-$($step[0]).txt") -Encoding utf8
    if ($code -eq "0") {
        $report.Add("| ``$($step[1])`` | baut |")
    } else {
        $report.Add("| ``$($step[1])`` | baut nicht (Exit-Code $code, $($errors.Count) verschiedene Fehlerzeilen – fehler-$($step[0]).txt im Artefakt) |")
        $details.Add("<details><summary>Fehler bei $($step[1]) (die ersten 80)</summary>")
        $details.Add("")
        $details.Add('```')
        $errors | Select-Object -First 80 | ForEach-Object { $details.Add($_) }
        $details.Add('```')
        $details.Add("</details>")
        $details.Add("")
    }
}
$report.Add("")
$details | ForEach-Object { $report.Add($_) }
$report.Add("## Fragen")
$report.Add("")
$report.Add("| Frage | Ergebnis | betrifft |")
$report.Add("|---|---|---|")
$rows | ForEach-Object { $report.Add($_) }
$report | Set-Content -Path (Join-Path $Out "ergebnisse.md") -Encoding utf8
Write-Host ($report -join "`n")
exit 0
