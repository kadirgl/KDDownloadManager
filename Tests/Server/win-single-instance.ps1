# QA phase 5: a second copy of the app must hand its link over to the running copy and exit (AppInstance redirect).
# Starts the installed app through one-off scheduled tasks (an SSH session has no desktop: WinUI fails there), the
# second time with a test magnet link; the link must show up in the running copy's list. The test row is removed and
# the app restarted at the end, so the VM's list is left as it was.
#   powershell -ExecutionPolicy Bypass -File Tests\Server\win-single-instance.ps1
$ErrorActionPreference = "Stop"
$exe = Join-Path $env:LOCALAPPDATA "Programs\KD Download Manager\KDDownloadManager.exe"
$list = Join-Path $env:LOCALAPPDATA "KDDownloadManager\downloads.json"
$tag = "kdqa-single-" + (Get-Random -Maximum 99999)
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive
$settings = New-ScheduledTaskSettingsSet -MultipleInstances Parallel
function Launch([string]$argument) {
    $action = if ($argument) { New-ScheduledTaskAction -Execute $exe -Argument $argument } else { New-ScheduledTaskAction -Execute $exe }
    Register-ScheduledTask -TaskName KDQA-Launch -Action $action -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName KDQA-Launch
    Start-Sleep 8
    Unregister-ScheduledTask -TaskName KDQA-Launch -Confirm:$false
}
function Copies { @(Get-Process KDDownloadManager -ErrorAction SilentlyContinue | ForEach-Object Id) }
# Records of the list: Windows PowerShell 5.1 passes a JSON array on as one object, ForEach-Object unrolls it.
function Records { @(Get-Content $list -Raw | ConvertFrom-Json | ForEach-Object { $_ }) }
function StopApp { Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Stop-Process; Start-Sleep 3
    Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Stop-Process -Force }

if ((Copies).Count -eq 0) { Launch "" }
$first = Copies
"--- running copy: $($first -join ', ')"
Launch "magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=$tag"
"--- after the second start: $((Copies) -join ', ')"
$handed = (Get-Content $list -Raw).Contains($tag)
"--- link handed to the running copy: $handed"
"RESULT single-instance: " + $(if ((Copies).Count -eq 1 -and "$(Copies)" -eq "$first" -and $handed) { "OK" } else { "FAIL" })

StopApp
$records = Records
$kept = [object[]]@($records | Where-Object { $_.url -notlike "*$tag*" })
[IO.File]::WriteAllText($list, (ConvertTo-Json -InputObject $kept -Depth 10), (New-Object Text.UTF8Encoding $false))
"--- test row removed: $($records.Count) -> $((Records).Count) records"
Launch ""
"--- app running again: $((Copies) -join ', ')"
