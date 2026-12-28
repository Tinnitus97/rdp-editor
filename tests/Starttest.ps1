<#
 Startet die fertige EXE und prueft, was erst an der EXE selbst zu sehen ist.

 WOZU: Mit Native AOT wird ungenutzter Code weggelassen und die Grafik-DLLs
 stecken in der EXE. Fehlt dort etwas, uebersetzt alles fehlerfrei - und erst
 beim Start bleibt das Fenster aus. Das faellt sonst niemandem auf, bis die EXE
 verteilt ist.

 Laeuft unter Windows PowerShell 5.1 und PowerShell 7. Das Programm wird am
 Ende beendet. Uebernommen vom COMPULAN Skript-Launcher.
#>
param(
    [string]$Exe = (Join-Path (Get-Location) 'publish\RdpEditor.exe'),
    [ValidateSet('aot', 'selfcontained')]
    [string]$Bauart = 'aot'
)
$ErrorActionPreference = 'Stop'
$script:fehler = 0
function Pruefe($text, $ok, $detail) {
    if ($ok) { Write-Host "  [OK]   $text" }
    else { $script:fehler++; Write-Host "  [FAIL] $text$(if ($detail) { "  -> $detail" })" }
}

$soll = ([xml](Get-Content 'RdpEditor.csproj')).Project.PropertyGroup.Version | Where-Object { $_ }

function Teste($exe, $titel, $rechte, $absturz, $ordner) {
    Write-Host "== $(Split-Path $exe -Leaf) ($([math]::Round((Get-Item $exe).Length / 1MB, 1)) MB)"
    Pruefe 'keine DLL liegt daneben' (-not (Get-ChildItem (Split-Path $exe) -Filter *.dll))

    $nummer = (Get-Item $exe).VersionInfo.ProductVersion
    Pruefe "Dateieigenschaften nennen $soll" ("$nummer".StartsWith($soll)) $nummer
    $text = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($exe))
    Pruefe "Manifest verlangt $rechte" ($text.Contains("requestedExecutionLevel level=`"$rechte`""))

    Remove-Item $absturz -ErrorAction SilentlyContinue
    $uhr = [Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process $exe -PassThru
    while ($uhr.Elapsed.TotalSeconds -lt 60 -and -not $p.HasExited) {
        $p.Refresh()
        if ($p.MainWindowHandle -ne 0 -and $p.MainWindowTitle) { break }
        Start-Sleep -Milliseconds 50
    }
    $dauer = $uhr.ElapsedMilliseconds
    Pruefe "Fenster `"$titel...`" erscheint" ("$($p.MainWindowTitle)".StartsWith($titel)) "$($p.MainWindowTitle)"
    Write-Host "         nach $dauer ms"

    if (-not $p.HasExited) {
        Start-Sleep -Seconds 3      # zeichnen, Bildschirme ermitteln
        $p.Refresh()
        Pruefe 'laeuft nach drei Sekunden noch' (-not $p.HasExited)
        $geladen = @($p.Modules | Where-Object { $_.ModuleName -match '^(libSkiaSharp|libHarfBuzzSharp|av_libglesv2)\.dll$' })
        Pruefe 'Grafik-DLLs sind geladen' ($geladen.Count -eq 3) ($geladen.ModuleName -join ', ')
        if ($Bauart -eq 'aot') {
            $falsch = @($geladen | Where-Object { $_.FileName -notmatch "\\$ordner\\nativ\\[0-9a-f]{16}\\" })
            Pruefe '... und zwar die aus der EXE' ($geladen.Count -and -not $falsch) ($falsch.FileName -join ', ')
        }
        $p | Stop-Process -Force
        $p.WaitForExit()
    }
    Pruefe 'kein Absturzbericht' (-not (Test-Path $absturz))
    if (Test-Path $absturz) { Get-Content $absturz | Select-Object -First 25 | Out-Host }
}

<#
 Eine fremde DLL mit dem Namen einer Grafik-DLL neben der EXE - auf dem Stick,
 im Download-Ordner - darf nie geladen werden: Ihr Code liefe im Programm.
 Als Fremde dient eine Kopie von version.dll aus System32 - ladbar, aber ohne
 Skia. Wird sie geladen, faellt der erste Aufruf von Skia, und das Fenster
 bleibt aus.
#>
function TesteFremdeDll($exe, $titel, $absturz) {
    Write-Host "== $(Split-Path $exe -Leaf) mit fremder libSkiaSharp.dll daneben"
    $fremd = Join-Path (Split-Path $exe) 'libSkiaSharp.dll'
    Copy-Item (Join-Path $env:SystemRoot 'System32\version.dll') $fremd -Force
    try {
        Remove-Item $absturz -ErrorAction SilentlyContinue
        $uhr = [Diagnostics.Stopwatch]::StartNew()
        $p = Start-Process $exe -PassThru
        while ($uhr.Elapsed.TotalSeconds -lt 60 -and -not $p.HasExited) {
            $p.Refresh()
            if ($p.MainWindowHandle -ne 0 -and $p.MainWindowTitle) { break }
            Start-Sleep -Milliseconds 50
        }
        Pruefe "Fenster `"$titel...`" erscheint trotzdem" ("$($p.MainWindowTitle)".StartsWith($titel)) "$($p.MainWindowTitle)"
        if (-not $p.HasExited) {
            Start-Sleep -Seconds 2
            $p.Refresh()
            $geladen = @($p.Modules | Where-Object { $_.FileName -ieq $fremd })
            Pruefe '... und die fremde DLL ist nicht geladen' ($geladen.Count -eq 0) ($geladen.FileName -join ', ')
            $p | Stop-Process -Force
            $p.WaitForExit()
        }
        Pruefe '... kein Absturzbericht' (-not (Test-Path $absturz))
        if (Test-Path $absturz) { Get-Content $absturz | Select-Object -First 25 | Out-Host }
    }
    finally { Remove-Item $fremd -Force -ErrorAction SilentlyContinue }
}

$absturz = Join-Path ([IO.Path]::GetTempPath()) 'RdpEditor_Absturz.log'
Teste $Exe 'RDP-Editor' 'asInvoker' $absturz 'RdpEditor'
TesteFremdeDll $Exe 'RDP-Editor' $absturz

Write-Host ''
if ($script:fehler) { Write-Host "::error::Starttest: $script:fehler Fehler."; exit 1 }
Write-Host 'Starttest bestanden.'
exit 0
