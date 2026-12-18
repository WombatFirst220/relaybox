# Packs rb for Windows (docs/featureplan.md, RF-44): rb.exe, the DLLs of the Swift runtime it needs, LICENSE and
# HINWEISE-Swift-Laufzeit.txt into a folder Relaybox\, then into a ZIP (Relaybox-windows-x64.zip).
# - The DLLs come from `dumpbin /dependents`, followed recursively: what lies in the runtime folder of the Swift
#   toolchain is copied (and its own dependencies followed). The Microsoft C/C++ runtime (vcruntime140*.dll,
#   msvcp140*.dll) is copied from the redistributable folder of Visual Studio, so rb.exe also starts on a machine without
#   the Visual C++ Redistributable; without that folder it is left out with a warning. Everything else must be a DLL of
#   Windows itself (System32 or an api-ms-win-* API set) - an unknown DLL stops the script.
# - Runs in the CI job test-windows and from scripts\install-windows.ps1 -AusQuelle; Windows PowerShell 5.1 and
#   PowerShell 7. The file stays ASCII (Windows PowerShell 5.1 reads scripts without BOM in the ANSI code page).
# Call: scripts\paket-windows.ps1 -Rb <path to rb.exe> -Ziel <path of the ZIP> [-Laufzeit <runtime folder>] [-Streng]
param(
    [Parameter(Mandatory = $true)] [string] $Rb,
    [Parameter(Mandatory = $true)] [string] $Ziel,
    # the folder with swiftCore.dll; default: the first such folder in PATH, else the usual install folders
    [string] $Laufzeit = '',
    # the CI: a missing C/C++ runtime stops the script instead of a warning (a release package always carries it)
    [switch] $Streng
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

function Fail([string] $text) {
    Write-Host "FEHLER: $text"
    exit 1
}

function Find-Vswhere {
    $programs = ${env:ProgramFiles(x86)}
    if (-not $programs) { return $null }
    $vswhere = Join-Path $programs 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path -LiteralPath $vswhere) { return $vswhere }
    return $null
}

function Find-Dumpbin {
    $command = Get-Command dumpbin.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    $vswhere = Find-Vswhere
    if ($vswhere) {
        $found = & $vswhere -latest -products * -find 'VC\Tools\MSVC\**\bin\Hostx64\x64\dumpbin.exe' | Select-Object -First 1
        if ($found) { return $found }
    }
    return $null
}

function Find-Runtime {
    foreach ($entry in ($env:Path -split ';')) {
        if ($entry -and (Test-Path -LiteralPath (Join-Path $entry 'swiftCore.dll'))) { return $entry }
    }
    $patterns = @()
    if ($env:LOCALAPPDATA) { $patterns += (Join-Path $env:LOCALAPPDATA 'Programs\Swift\Runtimes\*\usr\bin') }
    if ($env:ProgramFiles) { $patterns += (Join-Path $env:ProgramFiles 'Swift\Runtimes\*\usr\bin') }
    foreach ($pattern in $patterns) {
        $found = Get-ChildItem -Path $pattern -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'swiftCore.dll') } |
            Sort-Object FullName -Descending | Select-Object -First 1
        if ($found) { return $found.FullName }
    }
    return $null
}

# The folder with the redistributable C/C++ runtime of Visual Studio (VC\Redist\MSVC\<Fassung>\x64\Microsoft.VC*.CRT)
function Find-CrtRedist {
    $vswhere = Find-Vswhere
    if (-not $vswhere) { return $null }
    $vs = & $vswhere -latest -products * -property installationPath | Select-Object -First 1
    if (-not $vs) { return $null }
    $found = Get-ChildItem -Path (Join-Path $vs 'VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT') -Directory -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1
    if ($found) { return $found.FullName }
    return $null
}

# The DLL names an .exe or .dll imports (also delay-loaded ones)
function Get-Dependents([string] $file) {
    $ErrorActionPreference = 'Continue'  # a line on stderr is no reason to stop - the exit code is
    $output = & $script:dumpbin /nologo /dependents $file 2>&1 | Out-String
    if ($LASTEXITCODE -ne 0) { Fail "dumpbin konnte $file nicht lesen:`n$output" }
    return @($output -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^[^\s]+\.dll$' })
}

function Test-CrtName([string] $name) {
    return ($name -match '^(vcruntime140(_\d+)?|msvcp140(_\d+|_[a-z_]+)?|concrt140)\.dll$')
}

function Test-WindowsDll([string] $name) {
    if ($name -match '^(api|ext)-ms-win-') { return $true }
    return (Test-Path -LiteralPath (Join-Path $env:SystemRoot "System32\$name"))
}

# --- inputs ----------------------------------------------------------------------------------------------------------

if (-not (Test-Path -LiteralPath $Rb)) { Fail "rb.exe gibt es nicht: $Rb" }
$Rb = (Resolve-Path -LiteralPath $Rb).Path
$script:dumpbin = Find-Dumpbin
if (-not $script:dumpbin) { Fail 'dumpbin.exe nicht gefunden (kommt mit den C++-Werkzeugen von Visual Studio, die Swift unter Windows ohnehin braucht).' }
if (-not $Laufzeit) { $Laufzeit = Find-Runtime }
if (-not $Laufzeit -or -not (Test-Path -LiteralPath (Join-Path $Laufzeit 'swiftCore.dll'))) {
    Fail 'Laufzeit-Ordner der Swift-Toolchain (mit swiftCore.dll) nicht gefunden - mit -Laufzeit <Ordner> angeben.'
}
$crt = Find-CrtRedist
Write-Host "rb.exe:         $Rb"
Write-Host "dumpbin:        $($script:dumpbin)"
Write-Host "Swift-Laufzeit: $Laufzeit"
if ($crt) { Write-Host "C/C++-Laufzeit: $crt" } else { Write-Host 'C/C++-Laufzeit: Ordner von Visual Studio nicht gefunden' }

# --- collect ---------------------------------------------------------------------------------------------------------

$work = Join-Path ([IO.Path]::GetTempPath()) ('relaybox-paket-' + [guid]::NewGuid())
$folder = Join-Path $work 'Relaybox'
New-Item -ItemType Directory -Force -Path $folder | Out-Null
try {
    Copy-Item -LiteralPath $Rb -Destination (Join-Path $folder 'rb.exe')
    Copy-Item -LiteralPath (Join-Path $repo 'LICENSE') -Destination $folder
    Copy-Item -LiteralPath (Join-Path $repo 'scripts\windows\HINWEISE-Swift-Laufzeit.txt') -Destination $folder

    $seen = @{}
    $copied = New-Object System.Collections.Generic.List[string]
    $fromWindows = New-Object System.Collections.Generic.List[string]
    $missingCrt = New-Object System.Collections.Generic.List[string]
    $queue = New-Object System.Collections.Generic.Queue[string]
    $queue.Enqueue($Rb)
    while ($queue.Count -gt 0) {
        $file = $queue.Dequeue()
        foreach ($dll in (Get-Dependents $file)) {
            $key = $dll.ToLowerInvariant()
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            $fromRuntime = Join-Path $Laufzeit $dll
            if (Test-Path -LiteralPath $fromRuntime) {
                Copy-Item -LiteralPath $fromRuntime -Destination $folder
                $copied.Add($dll)
                $queue.Enqueue($fromRuntime)
            } elseif (Test-CrtName $dll) {
                $fromCrt = $null
                if ($crt) { $fromCrt = Join-Path $crt $dll }
                if ($fromCrt -and (Test-Path -LiteralPath $fromCrt)) {
                    Copy-Item -LiteralPath $fromCrt -Destination $folder
                    $copied.Add($dll)
                    $queue.Enqueue($fromCrt)
                } else {
                    $missingCrt.Add($dll)
                }
            } elseif (Test-WindowsDll $dll) {
                $fromWindows.Add($dll)
            } else {
                Fail "$file braucht $dll - weder in der Swift-Laufzeit noch eine DLL von Windows."
            }
        }
    }
    if (-not ($copied | Where-Object { $_ -ieq 'swiftCore.dll' })) {
        Fail 'rb.exe braucht swiftCore.dll nicht - ist es statisch gebaut? Das Paket erwartet die Laufzeit als DLLs.'
    }
    Write-Host "Beigelegt ($($copied.Count)): $(($copied | Sort-Object) -join ', ')"
    Write-Host "Von Windows ($($fromWindows.Count)): $(($fromWindows | Sort-Object) -join ', ')"
    if ($missingCrt.Count -gt 0 -and $Streng) {
        Fail "nicht beigelegt (C/C++-Laufzeit von Visual Studio nicht gefunden): $(($missingCrt | Sort-Object) -join ', ')"
    }
    if ($missingCrt.Count -gt 0) {
        Write-Host "WARNUNG: nicht beigelegt (C/C++-Laufzeit von Visual Studio fehlt): $(($missingCrt | Sort-Object) -join ', ') - rb.exe braucht dann das Visual C++ Redistributable auf dem Rechner."
    }

    # --- pack ----------------------------------------------------------------------------------------------------------

    $Ziel = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Ziel)
    $zielOrdner = Split-Path -Parent $Ziel
    if ($zielOrdner) { New-Item -ItemType Directory -Force -Path $zielOrdner | Out-Null }
    if (Test-Path -LiteralPath $Ziel) { Remove-Item -LiteralPath $Ziel -Force }
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    # includeBaseDirectory: the ZIP holds the folder Relaybox\ itself
    [IO.Compression.ZipFile]::CreateFromDirectory($folder, $Ziel, [IO.Compression.CompressionLevel]::Optimal, $true)
    Write-Host "Gepackt: $Ziel ($([math]::Round((Get-Item -LiteralPath $Ziel).Length / 1MB, 1)) MB)"
}
finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
