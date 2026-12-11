# UI tests (FlaUI) on the Windows VM. Run from an SSH session (scripts/win-test.sh --ui does this):
#   1. publishes a Debug build of the app (test hooks only exist in Debug) with the ARM64 tools to C:\kd\uitest-app
#   2. builds Tests\WindowsUI
#   3. runs "dotnet test" in the signed-in user's session through a short-lived scheduled task (an SSH session has no
#      desktop), waits for it, and prints the console output. Results: C:\kd\test-results-ui\windows-ui.trx
#
#   powershell -ExecutionPolicy Bypass -File Tests\WindowsUI\run-ui-tests.ps1 -Server http://192.168.206.1:47700
param([Parameter(Mandatory)][string]$Server, [string]$Filter = "", [string]$Arch = "arm64")
$ErrorActionPreference = "Stop"
$src = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$app = "C:\kd\uitest-app"
$results = "C:\kd\test-results-ui"
$dotnet = (Get-Command dotnet).Source
$platform = if ($Arch -eq "arm64") { "ARM64" } else { "x64" }
# Results of an earlier run must not be reported if this one fails to build.
if (Test-Path $results) { Remove-Item -Recurse -Force $results }

"-> Building the app (Debug, $Arch)"
& $dotnet publish "$src\Windows\KDDownloadManager" -c Debug -r "win-$Arch" "-p:Platform=$platform" --self-contained true -o $app -clp:ErrorsOnly -v quiet
if ($LASTEXITCODE) { throw "app build failed" }
$tools = "$src\Windows\dist\tools-$Arch"
if (-not (Test-Path "$tools\aria2c.exe")) { throw "$tools missing: run Windows\scripts\bundle-tools.ps1 -Arch $Arch" }
if (-not (Test-Path "$app\tools\aria2c.exe")) { Copy-Item -Recurse $tools "$app\tools" }

"-> Building the UI tests"
& $dotnet build "$src\Tests\WindowsUI" -c Debug -clp:ErrorsOnly -v quiet
if ($LASTEXITCODE) { throw "UI test build failed" }

if (Test-Path $results) { Remove-Item -Recurse -Force $results }
New-Item -ItemType Directory $results | Out-Null
$filterArg = if ($Filter) { "--filter `"DisplayName~$Filter`"" } else { "" }
@(
  "@echo off",
  "set KD_UI_APP=$app\KDDownloadManager.exe",
  "set KD_TEST_SERVER=$Server",
  "set DOTNET_CLI_TELEMETRY_OPTOUT=1",
  "set DOTNET_NOLOGO=1",
  "`"$dotnet`" test `"$src\Tests\WindowsUI`" --no-build $filterArg --logger `"trx;LogFileName=windows-ui.trx`" --logger `"console;verbosity=normal`" --results-directory `"$results`" > `"$results\console.log`" 2>&1",
  "echo %ERRORLEVEL% > `"$results\exit.txt`""
) | Set-Content "$results\run.cmd" -Encoding ASCII

"-> Running in the desktop session"
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive
$action = New-ScheduledTaskAction -Execute "cmd.exe" -Argument "/c `"$results\run.cmd`""
Register-ScheduledTask -TaskName KDQA-UITests -Action $action -Principal $principal -Force | Out-Null
try {
  Start-ScheduledTask -TaskName KDQA-UITests
  $t0 = Get-Date
  while (-not (Test-Path "$results\exit.txt") -and ((Get-Date) - $t0).TotalMinutes -lt 15) { Start-Sleep 2 }
} finally {
  Unregister-ScheduledTask -TaskName KDQA-UITests -Confirm:$false
  # A copy left by a crashed test (only this build's process, never the installed app).
  Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq "$app\KDDownloadManager.exe" } | Stop-Process -Force
}
if (Test-Path "$results\console.log") {
  Get-Content "$results\console.log" | Where-Object { $_ -match "Passed |Failed |Skipped |Total tests|error|Assert|Timeout|olmad" }
}
if (-not (Test-Path "$results\exit.txt")) { "FAIL: the test run did not finish in 15 minutes"; exit 1 }
exit [int](Get-Content "$results\exit.txt").Trim()
