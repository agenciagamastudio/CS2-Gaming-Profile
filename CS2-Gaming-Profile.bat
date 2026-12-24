<# :
@echo off
title CS2 Suite v6.0
set "SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Expression ([IO.File]::ReadAllText($env:SELF))"
pause
exit /b
#>

# ---- CS2 Suite v6.0 (parte em PowerShell) ----
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Win {
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint id);
    [DllImport("user32.dll")] public static extern int SetDisplayConfig(uint np, IntPtr p, uint nm, IntPtr m, uint flags);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern bool EnumDisplayDevicesW(string dev, uint i, IntPtr dd, uint flags);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int ChangeDisplaySettingsExW(string dev, IntPtr mode, IntPtr hwnd, uint flags, IntPtr p);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
}
'@

$dir = Join-Path $env:LOCALAPPDATA 'CS2_Suite'
$backup = Join-Path $dir 'plano.txt'
$guid = '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}'

function Get-ForegroundName {
    $id = [uint32]0
    [void][Win]::GetWindowThreadProcessId([Win]::GetForegroundWindow(), [ref]$id)
    if ($id -eq 0) { return '' }
    $p = Get-Process -Id $id -ErrorAction SilentlyContinue
    if ($p) { return $p.ProcessName } else { return '' }
}

function Log($text) {
    $line = '[{0:HH:mm:ss}] {1}' -f (Get-Date), $text
    Write-Host $line
    Add-Content -Path $log -Value $line
}

function New-Buffer($size) {
    $p = [Runtime.InteropServices.Marshal]::AllocHGlobal($size)
    [Runtime.InteropServices.Marshal]::Copy((New-Object byte[] $size), 0, $p, $size)
    return $p
}

# Telas ligadas na area de trabalho, indicando qual e a principal.
function Get-Screens {
    $dd = New-Buffer 840
    for ($i = 0; ; $i++) {
        [Runtime.InteropServices.Marshal]::WriteInt32($dd, 840)
        if (-not [Win]::EnumDisplayDevicesW([NullString]::Value, $i, $dd, 0)) { break }
        $flags = [Runtime.InteropServices.Marshal]::ReadInt32($dd, 324)
        if ($flags -band 1) {
            [pscustomobject]@{
                Name = [Runtime.InteropServices.Marshal]::PtrToStringUni([IntPtr]::Add($dd, 4))
                Primary = [bool]($flags -band 4)
            }
        }
    }
    [Runtime.InteropServices.Marshal]::FreeHGlobal($dd)
}

# Desliga todas as telas que nao sao a principal.
function Disable-Secondary {
    $others = @(Get-Screens | Where-Object { -not $_.Primary })
    if (-not $others) { Log 'Nenhuma tela secundaria ligada.'; return }
    foreach ($screen in $others) {
        $dm = New-Buffer 220
        [Runtime.InteropServices.Marshal]::WriteInt16($dm, 68, 220)
        [Runtime.InteropServices.Marshal]::WriteInt32($dm, 72, 0x180020)  # posicao e tamanho zerados
        $code = [Win]::ChangeDisplaySettingsExW($screen.Name, $dm, [IntPtr]::Zero, 0x10000001, [IntPtr]::Zero)
        Log "Desligar $($screen.Name) (codigo $code, 0 = ok)"
        [Runtime.InteropServices.Marshal]::FreeHGlobal($dm)
    }
    $code = [Win]::ChangeDisplaySettingsExW([NullString]::Value, [IntPtr]::Zero, [IntPtr]::Zero, 0, [IntPtr]::Zero)
    Log "Aplicar (codigo $code, 0 = ok)"
}

# internal = so a tela principal; extend = estender.
function Set-Screens($mode) {
    if ($mode -eq 'internal') {
        Disable-Secondary
    } else {
        $code = [Win]::SetDisplayConfig(0, [IntPtr]::Zero, 0, [IntPtr]::Zero, 0x84)
        Log "Telas: estender (codigo $code, 0 = ok)"
    }
    Start-Sleep -Seconds 3
}

# Salva o plano atual. Se ja houver backup (janela fechada no X), mantem o antigo.
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$log = Join-Path ([Environment]::GetFolderPath('Desktop')) 'cs2_suite_log.txt'
Set-Content -Path $log -Value 'CS2 Suite v6.0'
Get-Screens | ForEach-Object { Log "Tela $($_.Name) principal=$($_.Primary)" }
if (-not (Test-Path $backup)) {
    if ((powercfg /getactivescheme | Out-String) -match $guid) {
        Set-Content -Path $backup -Value $Matches[0]
    }
}

$mode = 'extend'
try {
    powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c 2>$null
    if ($LASTEXITCODE -ne 0) { Write-Host 'Aviso: plano Alto Desempenho nao disponivel.' -ForegroundColor Yellow }

    Write-Host 'Abrindo o CS2...'
    Start-Process 'steam://rungameid/730'

    $game = $null
    for ($i = 0; $i -lt 60 -and -not $game; $i++) {
        Start-Sleep -Seconds 3
        $game = Get-Process cs2 -ErrorAction SilentlyContinue
    }
    if (-not $game) { throw 'O cs2.exe nao abriu em 3 minutos.' }

    try { $game | ForEach-Object { $_.PriorityClass = 'High' } }
    catch { Write-Host 'Aviso: nao foi possivel mudar a prioridade.' -ForegroundColor Yellow }

    Log 'CS2 detectado. Monitorando; nao feche esta janela no X.'
    [void][Win]::ShowWindow([Win]::GetConsoleWindow(), 6)
    $last = ''

    while (Get-Process cs2 -ErrorAction SilentlyContinue) {
        $name = Get-ForegroundName
        if ($name -and $name -ne $last) { Log "Janela em foco: $name"; $last = $name }
        if ($name) {
            $wanted = if ($name -eq 'cs2') { 'internal' } else { 'extend' }
            if ($wanted -ne $mode) {
                Start-Sleep -Milliseconds 1200
                $again = Get-ForegroundName
                if ($again -and (($again -eq 'cs2') -eq ($wanted -eq 'internal'))) {
                    Set-Screens $wanted
                    $mode = $wanted
                }
            }
        }
        Start-Sleep -Milliseconds 400
    }
}
catch {
    Log "Erro: $_"
}
finally {
    Write-Host 'Restaurando...'
    Set-Screens 'extend'
    if (Test-Path $backup) {
        powercfg /setactive (Get-Content $backup -TotalCount 1)
        if ($LASTEXITCODE -eq 0) { Remove-Item $backup }
    }
    Write-Host 'Pronto.' -ForegroundColor Green
}
