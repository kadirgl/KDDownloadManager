# QA phase 8 (KDDM-W-013): a copy of the app in another folder must not run next to the running copy.
# AppInstance only redirects launches of the same .exe; the portable zip next to the installed app (or the x64 package
# on an ARM PC) started a second copy on the same list. The probe copies a debug build to a second folder, starts the
# first copy, then the second one with a test magnet link: only the first copy may be running and the link must be in
# its list. Both copies use an isolated data folder (KD_SUPPORT_DIR), so the installed app is not touched.
#
#   powershell -ExecutionPolicy Bypass -File win-two-folders-probe.ps1 -Build C:\kd\dupA
param([Parameter(Mandatory)][string]$Build, [string]$Root = "C:\kd\two-folders")
$ErrorActionPreference = "Stop"
if (Test-Path $Root) { Remove-Item -Recurse -Force $Root }
New-Item -ItemType Directory "$Root\support", "$Root\dl" | Out-Null
robocopy $Build "$Root\A" /E /NFL /NDL /NJH /NJS | Out-Null
robocopy $Build "$Root\B" /E /NFL /NDL /NJH /NJS | Out-Null
'{"onboardingSkipped":true,"firstRunDefaultsApplied":true}' | Set-Content "$Root\support\settings.json"
"[]" | Set-Content "$Root\downloads.json"
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive
function Launch([string]$exe, [string]$argument) {
    @("set KD_SUPPORT_DIR=$Root\support", "set KD_ARCHIVE=$Root\downloads.json", "set KD_DOWNLOAD_FOLDER=$Root\dl",
      "set KD_BRIDGE_PORT=47698", "start `"`" `"$exe`" $argument") | Set-Content "$Root\launch.cmd" -Encoding ASCII
    Register-ScheduledTask -TaskName KDQA-TwoFolders -Action (New-ScheduledTaskAction -Execute cmd.exe -Argument "/c `"$Root\launch.cmd`"") -Principal $principal -Force | Out-Null
    Start-ScheduledTask -TaskName KDQA-TwoFolders; Start-Sleep 1; Unregister-ScheduledTask -TaskName KDQA-TwoFolders -Confirm:$false
    Start-Sleep 10
}
function Copies { @(Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$Root\*" }) }
$tag = "kdqa-two-folders-" + (Get-Random -Maximum 99999)
$magnet = "magnet:?xt=urn:btih:" + ("0" * 39) + "1&dn=$tag"
try {
    Launch "$Root\A\KDDownloadManager.exe" "--background"
    "after A: " + ((Copies | ForEach-Object { $_.Path }) -join ", ")
    Launch "$Root\B\KDDownloadManager.exe" "`"$magnet`""
    $running = Copies
    "after B: " + (($running | ForEach-Object { $_.Path }) -join ", ")
    Start-Sleep 3
    $listed = (Get-Content "$Root\downloads.json" -Raw) -match $tag
    "link in list: $listed"
} finally {
    Copies | Stop-Process -Force
    Get-Process aria2c -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$Root\*" } | Stop-Process -Force
}
if ($running.Count -ne 1 -or $running[0].Path -notlike "$Root\A\*") { "FAIL: copies running: $($running.Count)"; exit 1 }
if (-not $listed) { "FAIL: the second copy's link did not reach the running copy"; exit 1 }
"PASS: the second copy handed its link to the running copy and exited"
