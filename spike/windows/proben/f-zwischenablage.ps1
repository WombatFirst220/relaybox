# RF-35 (f): Is there `Get-Clipboard -Format Image` in Windows PowerShell (powershell.exe, 5.1)? Puts a small test image
# into the clipboard first and reads it back as a PNG. Throwaway probe (spike/windows). For RF-42.
$ErrorActionPreference = "Continue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
"Windows PowerShell $($PSVersionTable.PSVersion) · Apartment $([System.Threading.Thread]::CurrentThread.GetApartmentState())"
$command = Get-Command Get-Clipboard -ErrorAction SilentlyContinue
if (-not $command) {
    "Get-Clipboard gibt es hier nicht"
    exit 0
}
$hasFormat = $command.Parameters.ContainsKey("Format")
"Get-Clipboard ist da · Parameter -Format: $hasFormat"
if ($hasFormat) {
    "Werte für -Format: " + ($command.Parameters["Format"].ParameterType.GetEnumNames() -join ", ")
}
try {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $bitmap = New-Object System.Drawing.Bitmap 3, 2
    $bitmap.SetPixel(0, 0, [System.Drawing.Color]::Red)
    [System.Windows.Forms.Clipboard]::SetImage($bitmap)
    "Testbild (3 × 2) in die Zwischenablage gelegt"
} catch {
    "Testbild ließ sich nicht in die Zwischenablage legen: $($_.Exception.Message)"
}
if ($hasFormat) {
    try {
        $image = Get-Clipboard -Format Image -ErrorAction Stop
        if ($image) {
            $file = Join-Path $env:TEMP "rbspike-f.png"
            $image.Save($file, [System.Drawing.Imaging.ImageFormat]::Png)
            "Get-Clipboard -Format Image: $($image.GetType().FullName) $($image.Width) × $($image.Height) · als PNG $((Get-Item $file).Length) Bytes"
            Remove-Item $file -ErrorAction SilentlyContinue
        } else {
            "Get-Clipboard -Format Image: ohne Fehler, aber kein Bild"
        }
    } catch {
        "Get-Clipboard -Format Image: Fehler – $($_.Exception.Message)"
    }
}
