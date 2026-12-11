# QA phase 5: kill the app mid-download (Stop-Process -Force), reopen the list, check the download goes on intact.
# Run in the VM from C:\kd\src (after Windows/scripts/vm-sync.sh); the shared test server must be reachable.
#   powershell -ExecutionPolicy Bypass -File Tests\Server\win-crash-probe.ps1 -Server http://192.168.206.1:47700
param([string]$Server = "http://192.168.206.1:47700")
$ErrorActionPreference = "Continue"
$dir = Join-Path $env:TEMP ("kd-crash-" + (Get-Random -Maximum 99999))
New-Item -ItemType Directory $dir | Out-Null
$tools = "C:\kd\src\Windows\dist\tools-arm64"
$env:PATH = "$tools;$tools\yt-dlp;$tools\ffmpeg;" + $env:PATH
$env:KD_TEST_SERVER = $Server
$env:KD_CRASH_PROBE = $dir
Set-Location C:\kd\src\Tests\Windows
$env:KD_CRASH_PHASE = "1"
$test = Start-Process dotnet -ArgumentList "test --nologo --no-build --filter FullyQualifiedName~CrashProbe" -PassThru -WindowStyle Hidden
for ($i = 0; $i -lt 180 -and -not (Test-Path "$dir\ready"); $i++) { Start-Sleep 1 }
$ready = (Get-Content "$dir\ready" -ErrorAction SilentlyContinue) -split " "
"--- phase 1 ready: test host $($ready[0]), $($ready[1]) bytes; aria2c running: " + @(Get-Process aria2c -ErrorAction SilentlyContinue).Count
Stop-Process -Id $ready[0] -Force
Start-Sleep 3
"--- after Stop-Process -Force, its aria2c left: " + @(Get-CimInstance Win32_Process | Where-Object { $_.Name -eq "aria2c.exe" -and $_.CommandLine -like "*stop-with-process=$($ready[0])*" }).Count
Stop-Process -Id $test.Id -Force -ErrorAction SilentlyContinue
$env:KD_CRASH_PHASE = "2"
$env:KD_TEST_RESULTS = "$dir\results.jsonl"
dotnet test --nologo --no-build --filter FullyQualifiedName~CrashProbe *>&1 | Select-Object -Last 3
Get-Content "$dir\results.jsonl" -ErrorAction SilentlyContinue
"--- done"
