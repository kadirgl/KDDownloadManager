# QA phase 3: do yt-dlp and its children (aria2c, ffmpeg) die when a download is cancelled and when the app crashes?
# Run in the VM from C:\kd\src (after Windows/scripts/vm-sync.sh); the shared test server must be reachable.
#   powershell -File Tests\Server\win-orphan-probe.ps1 -Server http://192.168.206.1:47700
param([string]$Server = "http://192.168.206.1:47700")
$ErrorActionPreference = "Continue"
$token = "orph" + (Get-Random -Maximum 99999)
$tools = "C:\kd\src\Windows\dist\tools-arm64"
$env:PATH = "$tools;$tools\yt-dlp;$tools\ffmpeg;" + $env:PATH
$env:KD_TEST_SERVER = $Server
$env:KD_ORPHAN_PROBE = $token
$env:KD_VIDEO_HOSTS = ([Uri]$Server).Host
function Alive([string]$pattern) {
    Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like "*$pattern*" -and $_.Name -ne "powershell.exe" } |
        ForEach-Object { "$($_.ProcessId) $($_.Name)" }
}
Set-Location C:\kd\src\Tests\Windows
$test = Start-Process dotnet -ArgumentList "test --nologo --no-build --filter FullyQualifiedName~OrphanProbe" -PassThru -WindowStyle Hidden
Start-Sleep 12
"--- 12 s, the second download cancelled at 4 s; processes for it:"
Alive "v-cancel-$token"
"--- processes for the running download:"
Alive "v-crash-$token"
# The test host is the parent of yt-dlp (its name differs by architecture: testhost.exe, testhost.arm64.exe, dotnet.exe).
$ytdlp = Get-CimInstance Win32_Process | Where-Object { $_.Name -eq "yt-dlp.exe" -and $_.CommandLine -like "*v-crash-$token*" } | Select-Object -First 1
$host_ = Get-CimInstance Win32_Process | Where-Object { $_.ProcessId -eq $ytdlp.ParentProcessId }
"--- killing the test host (crash): " + ($host_ | ForEach-Object { "$($_.ProcessId) $($_.Name)" })
$host_ | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Start-Sleep 5
"--- 5 s after the crash, still alive:"
Alive $token
Stop-Process -Id $test.Id -Force -ErrorAction SilentlyContinue
# Whatever is left (a failed run) is cleaned up, so the VM is not left downloading.
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like "*$token*" -and $_.Name -ne "powershell.exe" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
"--- done"
