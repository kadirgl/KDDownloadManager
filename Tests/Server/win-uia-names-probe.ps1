# QA phase 7 (KDDM-W-012): every control a screen reader can reach must have a name.
# The bottom tabs ("Devam Eden 2", "Tamamlanan 3") and the speed button had none: Narrator read only "button".
#
# Starts a debug build with a seeded, isolated list (KD_SUPPORT_DIR / KD_ARCHIVE; the real list is not touched),
# walks the UI Automation tree on the list, completed, settings and add-link screens, and fails when a button,
# check box, edit box, list item or radio button has an empty name. Run in an SSH session on the VM: the app and the
# walker are started in the signed-in user's session through short-lived scheduled tasks.
#
#   powershell -ExecutionPolicy Bypass -File win-uia-names-probe.ps1 -Exe C:\kd\uiapp\KDDownloadManager.exe
param([Parameter(Mandatory)][string]$Exe, [string]$Root = "C:\kd\uia-probe")
$ErrorActionPreference = "Stop"
$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive
function Run($exe, $arg) {
  Register-ScheduledTask -TaskName KDQA-UIA -Action (New-ScheduledTaskAction -Execute $exe -Argument $arg) -Principal $principal -Force | Out-Null
  Start-ScheduledTask -TaskName KDQA-UIA; Start-Sleep 1; Unregister-ScheduledTask -TaskName KDQA-UIA -Confirm:$false
}
function StopCopy { Get-Process KDDownloadManager -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Exe } | Stop-Process -Force; Start-Sleep 2 }

if (Test-Path $Root) { Remove-Item -Recurse -Force $Root }
New-Item -ItemType Directory "$Root\support", "$Root\dl" | Out-Null
'{"onboardingSkipped":true,"firstRunDefaultsApplied":true,"language":"tr"}' | Set-Content "$Root\support\settings.json"
$dl = "$Root\dl"
$recs = @(
  [ordered]@{ id = [guid]::NewGuid().ToString(); url = "http://127.0.0.1:9/a"; fileName = "rapor.pdf"; folder = $dl; totalBytes = 48000000; downloadedBytes = 21000000; state = "paused" },
  [ordered]@{ id = [guid]::NewGuid().ToString(); url = "http://127.0.0.1:9/b"; fileName = "disk.iso"; folder = $dl; totalBytes = 3100000000; downloadedBytes = 900000000; state = "failed"; error = "Sunucu bulunamadi" },
  [ordered]@{ id = [guid]::NewGuid().ToString(); url = "http://127.0.0.1:9/c"; fileName = "muzik.mp3"; folder = $dl; totalBytes = 5200000; downloadedBytes = 5200000; state = "completed"; destination = "$dl\x1"; completedAt = (Get-Date).ToString("o") }
)
[IO.File]::WriteAllBytes("$dl\x1", (New-Object byte[] 10))
[IO.File]::WriteAllText("$Root\downloads.json", (ConvertTo-Json -InputObject $recs -Depth 4), (New-Object Text.UTF8Encoding $false))
@("set KD_SUPPORT_DIR=$Root\support", "set KD_ARCHIVE=$Root\downloads.json", "set KD_DOWNLOAD_FOLDER=$dl", "set KD_BRIDGE_PORT=47698",
  "start `"`" `"$Exe`" --background") | Set-Content "$Root\launch.cmd" -Encoding ASCII

# The walker runs in the user's session (UI Automation and SendKeys need the desktop).
@'
param([string]$Exe, [string]$Out)
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms
$p = Get-Process KDDownloadManager | Where-Object { $_.Path -eq $Exe } | Select-Object -First 1
Start-Process $Exe; Start-Sleep 3   # a second start opens the panel of the running copy
function Dump($screen) {
  $cond = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ProcessIdProperty), $p.Id
  foreach ($w in [System.Windows.Automation.AutomationElement]::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)) {
    foreach ($e in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
      $c = $e.Current
      if ($c.ControlType.ProgrammaticName -notmatch "\.(Button|CheckBox|Edit|ListItem|RadioButton|ComboBox|Hyperlink|Slider)$") { continue }
      [IO.File]::AppendAllText($Out, "$screen`t$($c.ControlType.ProgrammaticName)`t$($c.Name)`r`n", [Text.Encoding]::UTF8)
    }
  }
}
Dump "list"
[System.Windows.Forms.SendKeys]::SendWait("^2"); Start-Sleep 1; Dump "completed"
[System.Windows.Forms.SendKeys]::SendWait("^,"); Start-Sleep 1; Dump "settings"
[System.Windows.Forms.SendKeys]::SendWait("{ESC}"); Start-Sleep 1; [System.Windows.Forms.SendKeys]::SendWait("^n"); Start-Sleep 1; Dump "addlink"
[IO.File]::AppendAllText($Out, "done`r`n")
'@ | Set-Content "$Root\walk.ps1" -Encoding UTF8

$out = "$Root\uia.txt"
StopCopy
try {
  Run "cmd.exe" "/c `"$Root\launch.cmd`""; Start-Sleep 7
  Run "powershell.exe" "-ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Root\walk.ps1`" -Exe `"$Exe`" -Out `"$out`""
  $t0 = Get-Date
  while (-not ((Test-Path $out) -and (Select-String -Path $out -Pattern "^done" -Quiet)) -and ((Get-Date) - $t0).TotalSeconds -lt 120) { Start-Sleep 1 }
} finally { StopCopy }

if (-not (Select-String -Path $out -Pattern "^done" -Quiet)) { "FAIL: the walker did not finish"; exit 1 }
$rows = Get-Content $out -Encoding UTF8 | Where-Object { $_ -ne "done" } | ForEach-Object { $s, $t, $n = $_ -split "`t", 3; [pscustomobject]@{ Screen = $s; Type = $t; Name = $n } }
$rows | Group-Object Screen | ForEach-Object { "{0}: {1} controls" -f $_.Name, $_.Count }
$unnamed = @($rows | Where-Object { [string]::IsNullOrWhiteSpace($_.Name) })
if ($rows.Count -lt 20) { "FAIL: only $($rows.Count) controls found; the screens did not open"; exit 1 }
if ($unnamed.Count -gt 0) { $unnamed | ForEach-Object { "UNNAMED $($_.Screen) $($_.Type)" }; "FAIL: $($unnamed.Count) controls without a name"; exit 1 }
"PASS: every control has a name"
