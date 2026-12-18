# Installs rb on Windows (docs/featureplan.md, RF-44): loads Relaybox-windows-x64.zip of the newest release (or takes
# -Quelle <ZIP>, or builds from this clone with -AusQuelle), unpacks it to %LOCALAPPDATA%\Programs\Relaybox and lets
# `rb install` put that folder into the search path (PATH) of the user account.
#
#   irm https://raw.githubusercontent.com/WombatFirst220/relaybox/main/scripts/install-windows.ps1 | iex
#   powershell -ExecutionPolicy Bypass -File scripts\install-windows.ps1 [-Quelle <ZIP>] [-AusQuelle]
#
# Windows PowerShell 5.1 and PowerShell 7. The file stays ASCII (Windows PowerShell 5.1 reads scripts without BOM in the
# ANSI code page): umlauts in the messages are built from their code points. Started with `iex`, the script runs in the
# caller's session - so everything happens inside a function (no settings leak into the session) and it never calls
# `exit` there (that would close the window).
param(
    # a ZIP on this machine instead of the download (the CI passes its own package)
    [string] $Quelle = '',
    # build rb from this clone (swift build -c release --product rb) and install that
    [switch] $AusQuelle,
    [string] $Repo = 'WombatFirst220/relaybox'
)

function Install-Relaybox([string] $Quelle, [bool] $AusQuelle, [string] $Repo, [string] $ScriptFolder) {
    # 'Continue' on purpose: in Windows PowerShell 5.1, 'Stop' can turn a line on stderr of rb or swift into an abort;
    # every step that has to stop says -ErrorAction Stop itself
    $ErrorActionPreference = 'Continue'
    $ProgressPreference = 'SilentlyContinue'  # the progress bar makes Invoke-WebRequest in Windows PowerShell 5.1 very slow
    # the first message along the chain of exceptions (Expand-Archive, for one, throws an empty outer one)
    function Get-Reason($record) {
        $e = $record.Exception
        while ($e) {
            if ($e.Message) { return $e.Message.Trim() }
            $e = $e.InnerException
        }
        return 'unbekannter Fehler'
    }
    $ae = [char]0x00E4; $oe = [char]0x00F6; $ue = [char]0x00FC; $ss = [char]0x00DF; $dash = [char]0x2013

    if (-not $env:LOCALAPPDATA) {
        Write-Host "LOCALAPPDATA ist nicht gesetzt $dash wohin installiert werden soll, ist unklar."
        return $false
    }
    $target = Join-Path $env:LOCALAPPDATA 'Programs\Relaybox'
    $work = Join-Path ([IO.Path]::GetTempPath()) ('relaybox-install-' + [guid]::NewGuid())
    New-Item -ItemType Directory -Force -Path $work -ErrorAction Stop | Out-Null
    try {
        # --- the ZIP ---------------------------------------------------------------------------------------------------
        $zip = $null
        if ($AusQuelle) {
            if (-not $ScriptFolder -or -not (Test-Path -LiteralPath (Join-Path $ScriptFolder '..\Package.swift'))) {
                Write-Host "-AusQuelle geht nur aus einem Klon von Relaybox: dort scripts\install-windows.ps1 -AusQuelle starten."
                return $false
            }
            if (-not (Get-Command swift -ErrorAction SilentlyContinue)) {
                Write-Host "Swift fehlt. Zum Bauen aus dem Quellcode braucht es Swift 6.2: https://www.swift.org/install/windows/ $dash danach dieses Skript nochmal starten."
                return $false
            }
            $root = (Resolve-Path -LiteralPath (Join-Path $ScriptFolder '..')).Path
            Write-Host "Baue rb aus dem Quellcode ($root) $dash das dauert einige Minuten $([char]0x2026)"
            Push-Location -LiteralPath $root
            try {
                & swift build -c release --product rb | Out-Host
                $built = $LASTEXITCODE
            } finally {
                Pop-Location
            }
            if ($built -ne 0) {
                Write-Host "rb lie$($ss) sich nicht bauen (siehe Meldungen oben)."
                return $false
            }
            $zip = Join-Path $work 'Relaybox-windows-x64.zip'
            & (Join-Path $ScriptFolder 'paket-windows.ps1') -Rb (Join-Path $root '.build\release\rb.exe') -Ziel $zip
            if ($LASTEXITCODE -ne 0) {
                Write-Host "rb lie$($ss) sich nicht packen (siehe Meldungen oben)."
                return $false
            }
        } elseif ($Quelle) {
            if (-not (Test-Path -LiteralPath $Quelle -PathType Leaf)) {
                Write-Host "Die ZIP gibt es nicht: $Quelle"
                return $false
            }
            $zip = (Resolve-Path -LiteralPath $Quelle).Path
        } else {
            $url = "https://github.com/$Repo/releases/latest/download/Relaybox-windows-x64.zip"
            $zip = Join-Path $work 'Relaybox-windows-x64.zip'
            Write-Host "Lade $url"
            try {
                # Windows PowerShell 5.1 doesn't always offer TLS 1.2 by itself
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing -ErrorAction Stop
            } catch {
                Write-Host "Die ZIP lie$($ss) sich nicht laden ($(Get-Reason $_)). Gibt es schon eine Fassung f$($ue)r Windows? https://github.com/$Repo/releases"
                return $false
            }
        }

        # --- unpack ----------------------------------------------------------------------------------------------------
        $unpacked = Join-Path $work 'entpackt'
        try {
            Expand-Archive -LiteralPath $zip -DestinationPath $unpacked -Force -ErrorAction Stop
        } catch {
            Write-Host "Die ZIP lie$($ss) sich nicht entpacken ($(Get-Reason $_)): $zip"
            return $false
        }
        $exe = Get-ChildItem -LiteralPath $unpacked -Filter 'rb.exe' -File -Recurse | Select-Object -First 1
        if (-not $exe) {
            Write-Host "In der ZIP liegt kein rb.exe: $zip"
            return $false
        }
        $source = $exe.DirectoryName

        # --- replace the installed files -------------------------------------------------------------------------------
        $installed = Join-Path $target 'rb.exe'
        if (Test-Path -LiteralPath $installed) {
            # a running rb.exe can't be opened for writing: then nothing is touched, not even the DLLs next to it
            try {
                $handle = [IO.File]::Open($installed, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
                $handle.Close()
            } catch {
                Write-Host "rb l$($ae)uft noch ($installed ist ge$($oe)ffnet). Bitte alle Fenster mit rb schlie$($ss)en und das Skript nochmal starten."
                return $false
            }
        }
        if (Test-Path -LiteralPath $target) {
            try {
                Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction Stop
            } catch {
                Write-Host "Die alte Fassung lie$($ss) sich nicht entfernen ($(Get-Reason $_)): $target"
                return $false
            }
        }
        try {
            New-Item -ItemType Directory -Force -Path $target -ErrorAction Stop | Out-Null
            Copy-Item -Path (Join-Path $source '*') -Destination $target -Recurse -Force -ErrorAction Stop
        } catch {
            Write-Host "rb lie$($ss) sich nicht nach $target kopieren ($(Get-Reason $_))."
            return $false
        }
        Write-Host "rb liegt in $target"

        # --- search path, version ----------------------------------------------------------------------------------------
        & $installed install | Out-Host
        $setUp = ($LASTEXITCODE -eq 0)
        $version = (& $installed --version | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $version -notmatch '^relaybox (\S+)$') {
            Write-Host "rb.exe startet nicht ($version). Fehlt eine DLL? Bitte das Paket erneut laden."
            return $false
        }
        $fassung = $Matches[1]
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
            Write-Host "Hinweis: git fehlt $dash rb braucht es zum Arbeiten. Bitte Git for Windows installieren: https://git-scm.com/download/win"
        }
        if (-not $setUp) {
            Write-Host "Relaybox $fassung liegt in $target, aber der Suchpfad ist nicht eingerichtet (siehe Meldung oben)."
            return $false
        }
        Write-Host "Relaybox $fassung ist installiert. Bitte ein neues Terminal $($oe)ffnen und ``rb pool`` starten."
        return $true
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# the last value the function gives is its answer (anything else would be output that slipped through)
$installResult = @(Install-Relaybox -Quelle $Quelle -AusQuelle $AusQuelle.IsPresent -Repo $Repo -ScriptFolder $PSScriptRoot)
$installedOk = ($installResult.Count -gt 0 -and $installResult[-1] -eq $true)
# only as a file (powershell -File ...), never under `iex`: there `exit` would close the window
if (-not $installedOk -and $PSCommandPath) { exit 1 }
