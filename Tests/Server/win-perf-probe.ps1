# QA phase 6: performance of a Debug build of this branch on the VM (absolute numbers do not reflect real hardware;
# look at trends). Build first:
#   dotnet publish Windows\KDDownloadManager\KDDownloadManager.csproj -c Debug -r win-arm64 -p:Platform=ARM64 `
#       --self-contained true -o C:\kd\perfapp   (and copy dist\tools-arm64 to C:\kd\perfapp\tools)
#   powershell -ExecutionPolicy Bypass -File Tests\Server\win-perf-probe.ps1 -Server http://192.168.206.1:47700 -Rows 0,490
# -Rows -1 measures the app started at sign-in (--background, panel closed) while idle.
# -Minutes 60 instead: memory over a long download (600 MB, plus a 5 MB one every 2 minutes), panel open, one line a
# minute; with -Gcdump, heap snapshots after 2 minutes and at the end, compared by type.
# The test copy runs with its own list, settings and folders (KD_SUPPORT_DIR, KD_ARCHIVE, port 47698), in the signed-in
# user's session through a scheduled task. The installed app is stopped meanwhile (one copy per user) and started again
# at the end; its Start menu shortcut and sign-in start entry must be unchanged.
param([string]$Server = "http://192.168.206.1:47700", [string]$Rows = "0,490", [string]$Exe = "C:\kd\perfapp\KDDownloadManager.exe",
      [string]$Counters = "", [int]$Minutes = 0, [string]$Gcdump = "")
$ErrorActionPreference = "Stop"
$root = "C:\kd\perf"
$installed = Join-Path $env:LOCALAPPDATA "Programs\KD Download Manager\KDDownloadManager.exe"
$runKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$shortcut = Join-Path ([Environment]::GetFolderPath("Programs")) "KD Download Manager.lnk"
$origin = @{ Origin = "chrome-extension://cfpaffdmeoohjngkkfabjdcjhlgjaedd" }
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive
$settings = New-ScheduledTaskSettingsSet -MultipleInstances Parallel

function Launch([string]$exe, [string]$argument) {
    $action = if ($argument) { New-ScheduledTaskAction -Execute $exe -Argument $argument } else { New-ScheduledTaskAction -Execute $exe }
    Register-ScheduledTask -TaskName KDQA-Perf -Action $action -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName KDQA-Perf
    Start-Sleep 1
    Unregister-ScheduledTask -TaskName KDQA-Perf -Confirm:$false
}
function StopAll { Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Stop-Process; Start-Sleep 3
    Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 1 }
function ShortcutTarget { if (Test-Path $shortcut) { (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut).TargetPath } }
function Ping { try { (Invoke-WebRequest -UseBasicParsing -Method Post -Uri "http://127.0.0.1:47698/ping" -Headers $origin -TimeoutSec 1).StatusCode -eq 200 } catch { $false } }
function Cpu($p) { $p.Refresh(); $p.TotalProcessorTime.TotalSeconds }
function Sample([System.Diagnostics.Process]$target, [int]$seconds) {
    $aria = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($target.Id) AND Name='aria2c.exe'" | Select-Object -First 1
    $ariaProcess = if ($aria) { Get-Process -Id $aria.ProcessId } else { $null }
    $c0 = Cpu $target; $a0 = if ($ariaProcess) { Cpu $ariaProcess } else { 0 }; $t0 = Get-Date
    $peak = 0
    for ($i = 0; $i -lt $seconds; $i++) { Start-Sleep 1; $target.Refresh(); $peak = [Math]::Max($peak, $target.WorkingSet64) }
    $elapsed = ((Get-Date) - $t0).TotalSeconds; $cores = [Environment]::ProcessorCount
    $appCpu = ((Cpu $target) - $c0) / $elapsed * 100
    $line = "app cpu {0:0.0}% of one core, ws {1:0} MB (peak {2:0})" -f $appCpu, ($target.WorkingSet64 / 1MB), ($peak / 1MB)
    if ($ariaProcess) {
        $conns = @(Get-NetTCPConnection -OwningProcess $ariaProcess.Id -State Established -ErrorAction SilentlyContinue | Where-Object RemotePort -eq 47700).Count
        $ariaCpu = ((Cpu $ariaProcess) - $a0) / $elapsed * 100
        $line += "; aria2 cpu {0:0.0}%, ws {1:0} MB, conns {2}" -f $ariaCpu, ($ariaProcess.WorkingSet64 / 1MB), $conns
    }
    $line + " ($cores cores)"
}

$runBefore = (Get-ItemProperty $runKey -ErrorAction SilentlyContinue)."KD Download Manager"
$shortcutBefore = ShortcutTarget
StopAll

foreach ($count in @($Rows -split "," | ForEach-Object { [int]$_ })) {
    $run = Join-Path $root "run-$count"
    if (Test-Path $run) { Remove-Item -Recurse -Force $run }
    $dl = New-Item -ItemType Directory (Join-Path $run "dl")
    New-Item -ItemType Directory (Join-Path $run "support") | Out-Null
    # Not a first run (no onboarding, no first-run defaults); 10 downloads at once.
    '{"maxConcurrent":10,"onboardingSkipped":true,"firstRunDefaultsApplied":true}' | Set-Content (Join-Path $run "support\settings.json")
    $records = for ($i = 0; $i -lt $count; $i++) {
        $name = "perf-dosya-{0:0000}.{1}" -f $i, @("zip", "pdf", "mp4", "msi", "mp3", "png", "iso", "txt")[$i % 8]
        $path = Join-Path $dl.FullName $name
        [IO.File]::WriteAllBytes($path, (New-Object byte[] 1024))
        [ordered]@{ id = [guid]::NewGuid().ToString(); url = "$Server/file/$name"; fileName = $name; folder = $dl.FullName
            totalBytes = 1000000 + $i * 7919; downloadedBytes = 1000000 + $i * 7919; state = "completed"; destination = $path
            completedAt = (Get-Date).AddHours(-$i).ToString("o") }
    }
    [IO.File]::WriteAllText((Join-Path $run "downloads.json"), (ConvertTo-Json -InputObject @($records) -Depth 4), (New-Object Text.UTF8Encoding $false))
    $cmd = Join-Path $run "launch.cmd"
    @(
        "set KD_SUPPORT_DIR=$run\support", "set KD_ARCHIVE=$run\downloads.json", "set KD_DOWNLOAD_FOLDER=$($dl.FullName)",
        "set KD_BRIDGE_PORT=47698", "set KD_OPEN_PANEL=completed", "set KD_PERF=1", "start `"`" `"$Exe`" $(if ($count -lt 0) { '--background' })"
    ) | Set-Content $cmd -Encoding ASCII

    $t0 = Get-Date
    Launch "cmd.exe" "/c `"$cmd`""
    while (-not (Ping) -and ((Get-Date) - $t0).TotalSeconds -lt 60) { Start-Sleep -Milliseconds 50 }
    $ready = ((Get-Date) - $t0).TotalMilliseconds
    $proc = Get-Process KDDownloadManager | Select-Object -First 1
    Start-Sleep 5
    if ($count -lt 0) {
        # -1: started at sign-in (--background, no panel), empty list: the state the app spends most of its time in.
        "--- background, panel closed: bridge ready after {0:0} ms; idle 60 s:  {1}" -f $ready, (Sample $proc 60)
        StopAll
        continue
    }
    if ($Minutes -gt 0) {
        if (-not $env:DOTNET_ROOT) { $env:DOTNET_ROOT = Split-Path (Get-Command dotnet).Source }
        function Add([string]$url) { $json = @{ links = @(@{ url = $url }) } | ConvertTo-Json -Depth 4
            Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:47698/add" -Headers $origin -ContentType "application/json" -Body $json | Out-Null }
        # dotnet-gcdump writes a warning to stderr on .NET 10 (lossy buffering): not an error here.
        function Dump([string]$name) { if ($Gcdump) { $ErrorActionPreference = "Continue"
            & $Gcdump collect -p $proc.Id -o (Join-Path $run "$name.gcdump") 2>&1 | Out-Null } }
        Add "$Server/slow/kd-hour.bin?size=600000000&seed=h&rate=20000"
        "--- $Minutes minutes, $count completed rows at start; minute ws_mb private_mb app_cpu_s items"
        for ($m = 0; $m -le $Minutes; $m++) {
            if ($m % 2 -eq 1) { Add "$Server/file/kd-small-$m.bin?size=5000000&seed=s$m" }
            if ($m -eq 2) { Dump "start" }
            $proc.Refresh()
            # Windows PowerShell 5.1 hands a JSON array down the pipeline as one object: count it directly.
            $items = (Get-Content (Join-Path $run "downloads.json") -Raw | ConvertFrom-Json).Count
            "{0} {1:0.0} {2:0.0} {3:0.00} {4}" -f $m, ($proc.WorkingSet64 / 1MB), ($proc.PrivateMemorySize64 / 1MB), (Cpu $proc), $items
            if ($m -lt $Minutes) { Start-Sleep 60 }
        }
        Dump "end"
        "    files in download folder: $(@(Get-ChildItem $dl.FullName -Filter kd-*).Count)"
        if ($Gcdump) {
            foreach ($name in @("start", "end")) {
                "    heap $name (top 12 types by size):"
                $ErrorActionPreference = "Continue"
                & $Gcdump report (Join-Path $run "$name.gcdump") 2>&1 | Select-Object -First 16 | ForEach-Object { "      $_" }
            }
        }
        StopAll
        continue
    }
    "--- $count completed rows: bridge ready after {0:0} ms (includes ~1 s of scheduled-task start)" -f $ready
    "    idle 30 s:  " + (Sample $proc 30)
    $body = { param($i) @{ links = @(@{ url = "$Server/slow/kd-perf-$count-$i.bin?size=300000000&seed=p$i&rate=400000" }) } | ConvertTo-Json -Depth 4 }
    for ($i = 1; $i -le 10; $i++) {
        Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:47698/add" -Headers $origin -ContentType "application/json" -Body (& $body $i) | Out-Null
    }
    Start-Sleep 8
    "    10 downloads, 30 s:  " + (Sample $proc 30)
    if ($Counters) {
        if (-not $env:DOTNET_ROOT) { $env:DOTNET_ROOT = Split-Path (Get-Command dotnet).Source }
        & $Counters collect -p $proc.Id --duration 00:00:20 --refresh-interval 1 --format csv -o (Join-Path $run "counters.csv") | Out-Null
        $csv = if (Test-Path (Join-Path $run "counters.csv")) { Import-Csv (Join-Path $run "counters.csv") } else { @() }
        foreach ($name in @("dotnet.process.cpu.time (s / 1 sec)[cpu.mode=user]", "dotnet.gc.heap.total_allocated (By / 1 sec)",
                "dotnet.gc.last_collection.heap.size (By)[gc.heap.generation=gen2]", "dotnet.gc.last_collection.heap.size (By)[gc.heap.generation=loh]",
                "dotnet.gc.collections ({collection} / 1 sec)[gc.heap.generation=gen0]", "dotnet.gc.collections ({collection} / 1 sec)[gc.heap.generation=gen2]",
                "dotnet.gc.pause.time (s / 1 sec)", "dotnet.timer.count ({timer})", "dotnet.thread_pool.thread.count ({thread} / 1 sec)")) {
            $values = @($csv | Where-Object { $_.'Counter Name' -eq $name } | ForEach-Object { [double]$_.'Mean/Increment' })
            if ($values.Count) { "    counters {0}: avg {1:0.##} max {2:0.##}" -f $name, ($values | Measure-Object -Average).Average, ($values | Measure-Object -Maximum).Maximum }
        }
    }
    $perf = Join-Path $run "support\perf.log"
    if (Test-Path $perf) {
        $lines = @(Get-Content $perf)
        "    list refreshes: $($lines.Count); slowest:"
        $lines | Sort-Object { [double](($_ -split " ")[2] -replace "ms", "") } -Descending | Select-Object -First 4 | ForEach-Object { "      $_" }
    }
    StopAll
}

Launch $installed "--background"
Start-Sleep 5
"--- installed app running again: $((Get-Process KDDownloadManager -ErrorAction SilentlyContinue | ForEach-Object Id) -join ', ')"
$runAfter = (Get-ItemProperty $runKey -ErrorAction SilentlyContinue)."KD Download Manager"
"--- sign-in start entry unchanged: $($runAfter -eq $runBefore); Start menu shortcut unchanged: $((ShortcutTarget) -eq $shortcutBefore)"
