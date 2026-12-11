# QA phase 6, KDDM-W-007: finished downloads must not leave work behind while the panel is open. A slow download runs
# with the panel open; CPU per minute is measured for 2 minutes, then 60 small downloads are added (each changes the
# list's order: rows are made and dropped again), then CPU is measured for 2 minutes more. With the bug every dropped
# row of the slow download stayed alive and kept updating: CPU 3.6 → 12.7 s/min, private memory +78 MB, 292 RowViews.
# Build first (Debug: the KD_* hooks), as for win-perf-probe.ps1:
#   dotnet publish Windows\KDDownloadManager\KDDownloadManager.csproj -c Debug -r win-arm64 -p:Platform=ARM64 `
#       --self-contained true -o C:\kd\perfapp   (and copy dist\tools-arm64 to C:\kd\perfapp\tools)
#   powershell -ExecutionPolicy Bypass -File Tests\Server\win-leak-probe.ps1 -Server http://192.168.206.1:47700
# -Closed runs it with the panel closed. Exit code 1 when CPU after / before > 1.5 or more than 20 rows are alive.
# The installed app is stopped meanwhile (one copy per user) and started again at the end.
param([string]$Server = "http://192.168.206.1:47700", [string]$Exe = "C:\kd\perfapp\KDDownloadManager.exe", [int]$Small = 60,
      [switch]$Closed, [string]$Gcdump = "$env:USERPROFILE\.dotnet\tools\dotnet-gcdump.exe")
$ErrorActionPreference = "Stop"
$origin = @{ Origin = "chrome-extension://cfpaffdmeoohjngkkfabjdcjhlgjaedd" }
$installed = Join-Path $env:LOCALAPPDATA "Programs\KD Download Manager\KDDownloadManager.exe"
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive
$settings = New-ScheduledTaskSettingsSet -MultipleInstances Parallel
function Launch([string]$exe, [string]$argument) {
    Register-ScheduledTask -TaskName KDQA-Leak -Action (New-ScheduledTaskAction -Execute $exe -Argument $argument) -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName KDQA-Leak; Start-Sleep 1; Unregister-ScheduledTask -TaskName KDQA-Leak -Confirm:$false
}
function StopAll { Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Stop-Process; Start-Sleep 3
    Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 1 }
function Ping { try { (Invoke-WebRequest -UseBasicParsing -Method Post -Uri "http://127.0.0.1:47698/ping" -Headers $origin -TimeoutSec 1).StatusCode -eq 200 } catch { $false } }
function Add([string]$url) { $json = @{ links = @(@{ url = $url }) } | ConvertTo-Json -Depth 4
    Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:47698/add" -Headers $origin -ContentType "application/json" -Body $json | Out-Null }
function Cpu { $proc.Refresh(); $proc.TotalProcessorTime.TotalSeconds }
function Line([string]$label) { $proc.Refresh(); "{0,-8} private {1:0.0} MB, handles {2}, cpu {3:0.00} s" -f $label, ($proc.PrivateMemorySize64 / 1MB), $proc.HandleCount, (Cpu) }
# Live RowViews in a heap snapshot (dotnet-gcdump; it warns on stderr on .NET 10, not an error).
function Rows([string]$name) {
    if (-not (Test-Path $Gcdump)) { return -1 }
    $ErrorActionPreference = "Continue"
    if (-not $env:DOTNET_ROOT) { $env:DOTNET_ROOT = Split-Path (Get-Command dotnet).Source }
    & $Gcdump collect -p $proc.Id -o "$run\$name.gcdump" 2>&1 | Out-Null
    $line = & $Gcdump report "$run\$name.gcdump" 2>&1 | Select-String "KDDownloadManager\.Views\.RowView\b" | Select-Object -First 1
    if ($line) { [int](($line.Line.Trim() -split "\s+")[1]) } else { 0 }
}

StopAll
$run = "C:\kd\perf\leak-probe"
if (Test-Path $run) { Remove-Item -Recurse -Force $run }
New-Item -ItemType Directory "$run\dl", "$run\support" | Out-Null
'{"maxConcurrent":10,"onboardingSkipped":true,"firstRunDefaultsApplied":true}' | Set-Content "$run\support\settings.json"
"[]" | Set-Content "$run\downloads.json"
@("set KD_SUPPORT_DIR=$run\support", "set KD_ARCHIVE=$run\downloads.json", "set KD_DOWNLOAD_FOLDER=$run\dl", "set KD_BRIDGE_PORT=47698",
  $(if (-not $Closed) { "set KD_OPEN_PANEL=completed" }), "start `"`" `"$Exe`" $(if ($Closed) { '--background' })") | Set-Content "$run\launch.cmd" -Encoding ASCII
$t0 = Get-Date
Launch "cmd.exe" "/c `"$run\launch.cmd`""
while (-not (Ping) -and ((Get-Date) - $t0).TotalSeconds -lt 60) { Start-Sleep -Milliseconds 100 }
$proc = Get-Process KDDownloadManager | Select-Object -First 1
Add "$Server/slow/kd-leak-slow.bin?size=900000000&seed=l&rate=20000"
Start-Sleep 30
Line "start"; $c0 = Cpu; Start-Sleep 120; $before = ((Cpu) - $c0) / 2; Line "before"
for ($i = 1; $i -le $Small; $i++) { Add "$Server/file/kd-leak-$i.bin?size=200000&seed=m$i"; Start-Sleep -Milliseconds 1500 }
Start-Sleep 30
$finished = @(Get-ChildItem "$run\dl" -Filter "kd-leak-*.bin" | Where-Object Name -ne "kd-leak-slow.bin").Count
Line "added"; $c0 = Cpu; Start-Sleep 120; $after = ((Cpu) - $c0) / 2; Line "after"
$rows = Rows "after"
StopAll
Launch $installed "--background"

$ratio = if ($before -gt 0) { $after / $before } else { 0 }
"finished small downloads: $finished of $Small"
"cpu per minute: before {0:0.00} s, after {1:0.00} s (x{2:0.00}); live RowViews: {3}" -f $before, $after, $ratio, $rows
if ($finished -lt $Small) { "FAIL: not every small download finished"; exit 1 }
if ($ratio -gt 1.5 -or $rows -gt 20) { "FAIL: work grows with finished downloads"; exit 1 }
"PASS"
