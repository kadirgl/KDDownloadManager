# QA phase 5: what happens to a running download when Windows restarts (shutdown /r)?
# Uses the installed app (it starts at sign-in with --background) and the shared test server.
#   1) powershell -ExecutionPolicy Bypass -File Tests\Server\win-reboot-probe.ps1 -Phase start -Server http://192.168.206.1:47700
#      adds a slow 120 MB file through the extension bridge, waits until part of it is on disk, records the state in
#      C:\kd\reboot-state.json and restarts Windows.
#   2) after signing in again: ... -Phase check
#      the row must still be in the list, the download must go on (not from zero when the .aria2 file survived) and
#      end with the right SHA-256. Then the test row and file are removed and the app restarted.
# Take a VM snapshot first: this restarts the machine.
param([ValidateSet("start", "check")][string]$Phase, [string]$Server = "http://192.168.206.1:47700")
$ErrorActionPreference = "Stop"
$exe = Join-Path $env:LOCALAPPDATA "Programs\KD Download Manager\KDDownloadManager.exe"
$list = Join-Path $env:LOCALAPPDATA "KDDownloadManager\downloads.json"
$stateFile = "C:\kd\reboot-state.json"
$size = 120000000
$seed = "reboot"
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive
$settings = New-ScheduledTaskSettingsSet -MultipleInstances Parallel
function Launch {
    Register-ScheduledTask -TaskName KDQA-Launch -Action (New-ScheduledTaskAction -Execute $exe) -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName KDQA-Launch
    Start-Sleep 8
    Unregister-ScheduledTask -TaskName KDQA-Launch -Confirm:$false
}
function Copies { @(Get-Process KDDownloadManager -ErrorAction SilentlyContinue | ForEach-Object Id) }
# Windows PowerShell 5.1 passes a JSON array on as one object; ForEach-Object unrolls it.
function Records { @(Get-Content $list -Raw | ConvertFrom-Json | ForEach-Object { $_ }) }
function Row([string]$tag) { Records | Where-Object { $_.url -like "*$tag*" } | Select-Object -First 1 }
function OnDisk($row) {
    $file = Join-Path $row.folder $row.fileName
    [pscustomobject]@{ File = $file; Bytes = $(if (Test-Path $file) { (Get-Item $file).Length } else { -1 }); Control = (Test-Path "$file.aria2") }
}

if ($Phase -eq "start") {
    if ((Copies).Count -eq 0) { Launch }
    $tag = "kd-reboot-" + (Get-Random -Maximum 99999)
    $url = "$Server/slow/$tag.bin?size=$size&seed=$seed&rate=150000"
    $body = @{ links = @(@{ url = $url }) } | ConvertTo-Json -Depth 4
    Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:47615/add" -ContentType "application/json" -Body $body `
        -Headers @{ Origin = "chrome-extension://cfpaffdmeoohjngkkfabjdcjhlgjaedd" } | Out-Null
    $deadline = (Get-Date).AddSeconds(90)
    do { Start-Sleep 2; $row = Row $tag; $disk = if ($row) { OnDisk $row } } while ((Get-Date) -lt $deadline -and (-not $disk -or $disk.Bytes -lt 25000000))
    if (-not $disk -or $disk.Bytes -lt 25000000) { throw "download did not get going: $($disk | Out-String)" }
    Start-Sleep 11   # past aria2's --auto-save-interval=10, so the control file has real progress in it
    $disk = OnDisk $row
    $state = [ordered]@{ tag = $tag; url = $url; file = $disk.File; bytesBefore = $disk.Bytes; controlBefore = $disk.Control
        stateInList = (Row $tag).state; time = (Get-Date).ToString("o"); backups = @(Get-ChildItem (Split-Path $list) -Filter "bozuk-*" | ForEach-Object Name) }
    $state | ConvertTo-Json | Set-Content $stateFile
    "--- before restart: $($state | ConvertTo-Json -Compress)"
    shutdown /r /t 5 /c "KD QA: yeniden baslatma testi"
    return
}

$state = Get-Content $stateFile -Raw | ConvertFrom-Json
$boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
"--- booted $boot (restart asked $($state.time))"
$deadline = (Get-Date).AddSeconds(60)
while ((Copies).Count -eq 0 -and (Get-Date) -lt $deadline) { Start-Sleep 2 }
$autostarted = (Copies).Count -gt 0
"--- app started by itself at sign-in: $autostarted"
if (-not $autostarted) { Launch }
$row = Row $state.tag
"--- row in the list after restart: $([bool]$row) (state $($row.state), downloadedBytes $($row.downloadedBytes))"
$firstSeen = OnDisk ([pscustomobject]@{ folder = Split-Path $state.file; fileName = Split-Path $state.file -Leaf })
"--- on disk after restart: $($firstSeen.Bytes) bytes, control file $($firstSeen.Control) (before: $($state.bytesBefore), $($state.controlBefore))"
$deadline = (Get-Date).AddSeconds(240)
do { Start-Sleep 3; $row = Row $state.tag } while ((Get-Date) -lt $deadline -and $row -and $row.state -notin @("completed", "failed"))
$expected = (Invoke-RestMethod "$Server/_sha?size=$size&seed=$seed").sha256
$hash = if (Test-Path $state.file) { (Get-FileHash $state.file -Algorithm SHA256).Hash.ToLower() } else { "" }
$backups = @(Get-ChildItem (Split-Path $list) -Filter "bozuk-*" | ForEach-Object Name)
"--- end state: $($row.state) $($row.error); hash ok: $($hash -eq $expected); new damaged-list backups: $(@($backups | Where-Object { $_ -notin $state.backups }).Count)"
$ok = $row -and $row.state -eq "completed" -and $hash -eq $expected
"RESULT reboot: " + $(if ($ok) { "OK" } else { "FAIL" })

# Leave the VM's list and Downloads folder as they were.
Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Stop-Process; Start-Sleep 3
Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Stop-Process -Force
$records = Records
$kept = [object[]]@($records | Where-Object { $_.url -notlike "*$($state.tag)*" })
[IO.File]::WriteAllText($list, (ConvertTo-Json -InputObject $kept -Depth 10), (New-Object Text.UTF8Encoding $false))
Remove-Item $state.file, "$($state.file).aria2" -ErrorAction SilentlyContinue
"--- test row removed: $($records.Count) -> $((Records).Count) records; test file removed"
Launch
"--- app running again: $((Copies) -join ', ')"
