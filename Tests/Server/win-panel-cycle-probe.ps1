# QA phase 6, KDDM-W-008: opening and closing the panel must not leave screens behind. A test copy with 490 finished
# downloads opens its panel (a second start hands over to the running copy) and closes it with Esc, N times; live
# ListPage / RowView objects are counted in a heap snapshot before and after. With the bug every opening left its list
# page and rows alive: 10 openings -> 11 ListPages, 132 RowViews, private memory 47 -> 94 MB (before the list was
# virtualized: 5,390 RowViews and 1.17 GB).
# Build first (Debug: the KD_* hooks), as for win-perf-probe.ps1:
#   dotnet publish Windows\KDDownloadManager\KDDownloadManager.csproj -c Debug -r win-arm64 -p:Platform=ARM64 `
#       --self-contained true -o C:\kd\perfapp
#   powershell -ExecutionPolicy Bypass -File Tests\Server\win-panel-cycle-probe.ps1
# Needs dotnet-gcdump and a signed-in desktop (the panel is driven by a task in the user's session). Exit code 1 when
# more than 2 ListPages are alive after the openings. The installed app is stopped meanwhile (one copy per user) and
# started again at the end.
param([string]$Exe = "C:\kd\perfapp\KDDownloadManager.exe", [int]$Times = 10, [int]$Rows = 490,
      [string]$Root = "C:\kd\perf\panel-cycle", [string]$Gcdump = "$env:USERPROFILE\.dotnet\tools\dotnet-gcdump.exe")
$ErrorActionPreference = "Stop"
$installed = Join-Path $env:LOCALAPPDATA "Programs\KD Download Manager\KDDownloadManager.exe"
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive
$settings = New-ScheduledTaskSettingsSet -MultipleInstances Parallel
function Launch([string]$exe, [string]$argument) {
    Register-ScheduledTask -TaskName KDQA-Cycle -Action (New-ScheduledTaskAction -Execute $exe -Argument $argument) -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName KDQA-Cycle; Start-Sleep 1; Unregister-ScheduledTask -TaskName KDQA-Cycle -Confirm:$false
}
function StopAll { Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Stop-Process; Start-Sleep 3
    Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep 1 }
# Live ListPage / RowView counts (dotnet-gcdump; it warns on stderr on .NET 10, not an error).
function Count([string]$name) {
    $ErrorActionPreference = "Continue"
    if (-not $env:DOTNET_ROOT) { $env:DOTNET_ROOT = Split-Path (Get-Command dotnet).Source }
    $proc.Refresh()
    & $Gcdump collect -p $proc.Id -o "$Root\$name.gcdump" 2>&1 | Out-Null
    $report = & $Gcdump report "$Root\$name.gcdump" 2>&1
    Remove-Item "$Root\$name.gcdump" -ErrorAction SilentlyContinue
    $counts = @{ ListPage = 0; RowView = 0 }
    foreach ($type in @("ListPage", "RowView")) {
        $line = $report | Select-String "KDDownloadManager\.Views\.$type(\s|$)" | Select-Object -First 1
        if ($line) { $counts[$type] = [int](($line.Line.Trim() -split "\s+")[1]) }
    }
    "{0,-7} ListPage {1}, RowView {2}, private {3:0} MB" -f $name, $counts.ListPage, $counts.RowView, ($proc.PrivateMemorySize64 / 1MB) | Write-Host
    $counts
}

if (-not (Test-Path $Gcdump)) { throw "dotnet-gcdump not found: $Gcdump" }
StopAll
if (Test-Path $Root) { Remove-Item -Recurse -Force $Root }
$dl = New-Item -ItemType Directory "$Root\dl"
New-Item -ItemType Directory "$Root\support" | Out-Null
'{"maxConcurrent":10,"onboardingSkipped":true,"firstRunDefaultsApplied":true}' | Set-Content "$Root\support\settings.json"
$records = for ($i = 0; $i -lt $Rows; $i++) {
    $name = "cycle-dosya-{0:0000}.{1}" -f $i, @("zip", "pdf", "mp4", "msi", "mp3", "png", "iso", "txt")[$i % 8]
    $path = Join-Path $dl.FullName $name
    [IO.File]::WriteAllBytes($path, (New-Object byte[] 1024))
    [ordered]@{ id = [guid]::NewGuid().ToString(); url = "http://127.0.0.1:9/file/$name"; fileName = $name; folder = $dl.FullName
        totalBytes = 1000000 + $i * 7919; downloadedBytes = 1000000 + $i * 7919; state = "completed"; destination = $path
        completedAt = (Get-Date).AddHours(-$i).ToString("o") }
}
[IO.File]::WriteAllText("$Root\downloads.json", (ConvertTo-Json -InputObject @($records) -Depth 4), (New-Object Text.UTF8Encoding $false))
@("set KD_SUPPORT_DIR=$Root\support", "set KD_ARCHIVE=$Root\downloads.json", "set KD_DOWNLOAD_FOLDER=$($dl.FullName)",
  "set KD_BRIDGE_PORT=47698", "set KD_OPEN_PANEL=completed", "start `"`" `"$Exe`"") | Set-Content "$Root\launch.cmd" -Encoding ASCII

# Runs in the user's session: each round starts the exe again (the running copy opens its panel), brings the panel
# to the front and presses Esc.
@'
param([string]$Exe, [int]$Times, [string]$Log)
Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class W {
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
  public static IntPtr Largest(uint pid) {
    IntPtr best = IntPtr.Zero; long area = 0;
    EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); RECT r;
      if (p == pid && IsWindowVisible(h) && GetWindowRect(h, out r)) { long a = (long)(r.Right - r.Left) * (r.Bottom - r.Top); if (a > area) { area = a; best = h; } }
      return true; }, IntPtr.Zero);
    return best;
  }
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
# The probe reads the log meanwhile: retry a write that finds the file in use.
function Note([string]$text) { for ($n = 0; $n -lt 20; $n++) { try { [IO.File]::AppendAllText($Log, "$text`r`n"); return } catch { Start-Sleep -Milliseconds 100 } } }
$p = Get-Process KDDownloadManager | Where-Object { $_.Path -eq $Exe } | Select-Object -First 1
for ($i = 1; $i -le $Times; $i++) {
    Start-Process $Exe; Start-Sleep 3
    $h = [W]::Largest([uint32]$p.Id)
    [W]::SetForegroundWindow($h) | Out-Null; Start-Sleep -Milliseconds 500
    $open = [W]::IsWindowVisible($h)
    [System.Windows.Forms.SendKeys]::SendWait("{ESC}"); Start-Sleep 1
    Note "round $i window $h open $open closed $(-not [W]::IsWindowVisible($h))"
}
Note "done"
'@ | Set-Content "$Root\drive.ps1" -Encoding UTF8

$failed = $false
try {
    Launch "cmd.exe" "/c `"$Root\launch.cmd`""
    $t0 = Get-Date
    while (-not ($proc = Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe } | Select-Object -First 1) -and ((Get-Date) - $t0).TotalSeconds -lt 60) { Start-Sleep -Milliseconds 200 }
    if (-not $proc) { throw "test copy did not start" }
    Start-Sleep 8
    $before = Count "before"
    "" | Set-Content "$Root\drive.log"
    Launch "powershell.exe" "-ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Root\drive.ps1`" -Exe `"$Exe`" -Times $Times -Log `"$Root\drive.log`""
    $t0 = Get-Date
    while (-not (Select-String -Path "$Root\drive.log" -Pattern "^done" -Quiet) -and ((Get-Date) - $t0).TotalSeconds -lt (10 * $Times + 60)) { Start-Sleep 1 }
    $rounds = @(Select-String -Path "$Root\drive.log" -Pattern "open True closed True").Count
    Start-Sleep 5
    $after = Count "after"
    "rounds opened and closed by Esc: $rounds / $Times"
    if ($rounds -lt $Times) { "FAIL: the panel did not open and close $Times times"; $failed = $true }
    elseif ($after.ListPage -gt 2) { "FAIL: $($after.ListPage) list pages alive after $Times openings (KDDM-W-008)"; $failed = $true }
    else { "PASS: ListPage $($before.ListPage) -> $($after.ListPage), RowView $($before.RowView) -> $($after.RowView)" }
}
finally {
    StopAll
    if (Test-Path $installed) { Launch $installed "--background" }
}
if ($failed) { exit 1 }
