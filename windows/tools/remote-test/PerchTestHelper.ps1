<#
 Perch test helper: a small program that runs in YOUR logged-in desktop session (SSH sessions have no screen) and does a short, fixed list of
 things on request: take a screenshot, move the mouse and click, send keys, type text, list windows, and list or press named controls in a window.
 It cannot run programs or arbitrary commands. Requests arrive as small files in C:\PerchTest\inbox and answers are written to C:\PerchTest\outbox
 (screenshots go to C:\PerchTest\shots). Only you and Administrators can write to C:\PerchTest.

   .\PerchTestHelper.ps1 -Install      sets it up to start when you sign in (a scheduled task named "Perch test helper") and starts it now
   .\PerchTestHelper.ps1 -Uninstall    stops it and removes the task (the folder is left for you to delete)
   .\PerchTestHelper.ps1 -Run          runs it in this window (what the scheduled task does, hidden)
 Does not need administrator rights.
#>
[CmdletBinding()]
param([switch]$Install, [switch]$Uninstall, [switch]$Run)

$root = "C:\PerchTest"
$taskName = "Perch test helper"
$me = "$env:USERDOMAIN\$env:USERNAME"

function Initialize-Folders {
    foreach ($d in @($root, "$root\inbox", "$root\outbox", "$root\shots")) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null } }
    # Only this user and Administrators (and SYSTEM) may use the folder, so another account on the PC cannot send the helper requests.
    icacls $root /inheritance:r | Out-Null
    icacls $root /grant "${me}:(OI)(CI)F" | Out-Null
    icacls $root /grant "BUILTIN\Administrators:(OI)(CI)F" | Out-Null
    icacls $root /grant "SYSTEM:(OI)(CI)F" | Out-Null
}

if ($Uninstall) {
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match "PerchTestHelper.ps1" -and $_.CommandLine -match "-Run" } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Write-Host "Removed. Delete C:\PerchTest yourself if you want it gone."
    return
}

if ($Install) {
    Initialize-Folders
    $script = Join-Path $root "PerchTestHelper.ps1"
    Copy-Item $MyInvocation.MyCommand.Path $script -Force
    Copy-Item (Join-Path (Split-Path $MyInvocation.MyCommand.Path) "ptest.ps1") (Join-Path $root "ptest.ps1") -Force -ErrorAction SilentlyContinue
    $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$script`" -Run"
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $me
    $principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName $taskName
    Write-Host "Installed and started. Files are in $root (ptest.ps1 there is the command Claude runs over SSH)."
    return
}

if (-not $Run) { Write-Host "Use -Install, -Uninstall or -Run. See the top of this file."; return }

# ---------------------------------------------------------------- the helper itself

Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class Native {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, int data, UIntPtr extra);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hwnd, int cmd);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out RECT r);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);
  [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleDC(IntPtr dc);
  [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleBitmap(IntPtr dc, int w, int h);
  [DllImport("gdi32.dll")] public static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
  [DllImport("gdi32.dll")] public static extern bool BitBlt(IntPtr dst, int x, int y, int w, int h, IntPtr src, int sx, int sy, int rop);
  [DllImport("gdi32.dll")] public static extern bool DeleteDC(IntPtr dc);
  [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr obj);
}
"@
[Native]::SetProcessDPIAware() | Out-Null
$ErrorActionPreference = "Stop"

function Write-Result($id, $obj) {
    $path = "$root\outbox\$id.json"
    $obj | ConvertTo-Json -Depth 6 | Set-Content -Path "$path.tmp" -Encoding utf8
    Move-Item "$path.tmp" $path -Force
}

function Take-Shot($name) {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    # BitBlt with CAPTUREBLT (0x40000000) so layered, see-through windows (Focus Dim's dimming layer, for example) are in the picture.
    $screen = [Native]::GetDC([IntPtr]::Zero)
    $mem = [Native]::CreateCompatibleDC($screen)
    $hbmp = [Native]::CreateCompatibleBitmap($screen, $b.Width, $b.Height)
    $old = [Native]::SelectObject($mem, $hbmp)
    [Native]::BitBlt($mem, 0, 0, $b.Width, $b.Height, $screen, $b.X, $b.Y, 0x40CC0020) | Out-Null
    [Native]::SelectObject($mem, $old) | Out-Null
    $bmp = [System.Drawing.Image]::FromHbitmap($hbmp)
    [Native]::DeleteObject($hbmp) | Out-Null; [Native]::DeleteDC($mem) | Out-Null; [Native]::ReleaseDC([IntPtr]::Zero, $screen) | Out-Null
    if (-not $name) { $name = (Get-Date -Format "yyyyMMdd-HHmmss-fff") }
    $path = "$root\shots\$name.png"
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    return @{ path = $path; width = $b.Width; height = $b.Height; originX = $b.X; originY = $b.Y }
}

function Click-At($x, $y, $button, $count) {
    [Native]::SetCursorPos([int]$x, [int]$y) | Out-Null
    Start-Sleep -Milliseconds 60
    $down = 0x0002; $up = 0x0004
    if ($button -eq "right") { $down = 0x0008; $up = 0x0010 }
    if ($button -eq "middle") { $down = 0x0020; $up = 0x0040 }
    for ($i = 0; $i -lt $count; $i++) {
        [Native]::mouse_event($down, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 40
        [Native]::mouse_event($up, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 80
    }
}

function Get-Window($title) {
    $root = [System.Windows.Automation.AutomationElement]::RootElement
    $cond = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ControlTypeProperty), ([System.Windows.Automation.ControlType]::Window)
    foreach ($w in $root.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)) {
        if ($w.Current.Name -like "*$title*") { return $w }
    }
    return $null
}

function Describe-Element($e) {
    $r = $e.Current.BoundingRectangle
    $box = $null
    if (-not $r.IsEmpty) { $box = @{ x = [int]$r.X; y = [int]$r.Y; w = [int]$r.Width; h = [int]$r.Height } }
    return @{ name = $e.Current.Name; type = $e.Current.ControlType.ProgrammaticName -replace "ControlType\.", ""; id = $e.Current.AutomationId; box = $box; enabled = $e.Current.IsEnabled }
}

function Find-Control($window, $name, $type) {
    $all = $window.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
    foreach ($e in $all) {
        $nm = $e.Current.Name
        if ($nm -and ($nm -eq $name -or $nm -like "*$name*")) {
            if (-not $type -or $e.Current.ControlType.ProgrammaticName -match $type) { return $e }
        }
    }
    return $null
}

function Invoke-Request($req) {
    switch ($req.cmd) {
        "ping"    { return @{ ok = $true; user = $env:USERNAME; machine = $env:COMPUTERNAME; time = (Get-Date).ToString("o") } }
        "shot"    { $s = Take-Shot $req.name; $s.ok = $true; return $s }
        "click"   { Click-At $req.x $req.y $req.button ([Math]::Max(1, [int]$req.count)); return @{ ok = $true } }
        "move"    { [Native]::SetCursorPos([int]$req.x, [int]$req.y) | Out-Null; return @{ ok = $true } }
        "keys"    { [System.Windows.Forms.SendKeys]::SendWait([string]$req.keys); return @{ ok = $true } }
        "type"    {
            # SendKeys treats + ^ % ~ ( ) { } [ ] as special; wrap each in braces so the text is typed as written.
            $t = [regex]::Replace([string]$req.text, "[+^%~(){}\[\]]", { param($m) "{" + $m.Value + "}" })
            [System.Windows.Forms.SendKeys]::SendWait($t); return @{ ok = $true }
        }
        "drag" {
            # Press at (x1,y1), move to (x2,y2) in `steps` steps with `delay` ms between them, release. With `shots` set, a small picture of
            # every screen is saved after each step as <shots>-<n>.png so the movement can be looked at frame by frame.
            $steps = [Math]::Max(2, [int]$req.steps); $delay = [Math]::Max(5, [int]$req.delay)
            [Native]::SetCursorPos([int]$req.x1, [int]$req.y1) | Out-Null; Start-Sleep -Milliseconds 120
            [Native]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 150
            $files = @()
            for ($i = 1; $i -le $steps; $i++) {
                $x = [int]($req.x1 + ($req.x2 - $req.x1) * $i / $steps); $y = [int]($req.y1 + ($req.y2 - $req.y1) * $i / $steps)
                [Native]::SetCursorPos($x, $y) | Out-Null
                Start-Sleep -Milliseconds $delay
                if ($req.shots) { $files += (Take-Shot ("{0}-{1:00}" -f $req.shots, $i)).path }
            }
            [Native]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
            return @{ ok = $true; files = $files }
        }
        "movewin" {
            # Move a window of a non-elevated program in steps with SetWindowPos (the same location events as a drag, without needing the mouse):
            # title, destination x and y (absolute screen position of the window's top left), steps, delay (ms). With `shots`, a picture of every screen is saved after each step.
            $w = Get-Window $req.title
            if (-not $w) { return @{ ok = $false; error = "no window with that title" } }
            $h = [IntPtr]$w.Current.NativeWindowHandle; $r = New-Object Native+RECT; [Native]::GetWindowRect($h, [ref]$r) | Out-Null
            $steps = [Math]::Max(2, [int]$req.steps); $delay = [Math]::Max(1, [int]$req.delay)
            $w = $r.Right - $r.Left; $ht = $r.Bottom - $r.Top; $files = @()
            [Native]::SetForegroundWindow($h) | Out-Null; Start-Sleep -Milliseconds 300
            $sw = [Diagnostics.Stopwatch]::StartNew()
            for ($i = 1; $i -le $steps; $i++) {
                $x = [int]($r.Left + ($req.dx - $r.Left) * $i / $steps); $y = [int]($r.Top + ($req.dy - $r.Top) * $i / $steps)
                [Native]::SetWindowPos($h, [IntPtr]::Zero, $x, $y, $w, $ht, 0x0214) | Out-Null   # NOSIZE | NOZORDER | NOACTIVATE
                Start-Sleep -Milliseconds $delay
                if ($req.shots) { $files += (Take-Shot ("{0}-{1:00}" -f $req.shots, $i)).path }
            }
            return @{ ok = $true; seconds = [Math]::Round($sw.Elapsed.TotalSeconds, 2); from = @{ x = $r.Left; y = $r.Top }; files = $files }
        }
        "windows" {
            $list = @(Get-Process | Where-Object { $_.MainWindowTitle } | ForEach-Object { @{ pid = $_.Id; process = $_.ProcessName; title = $_.MainWindowTitle } })
            return @{ ok = $true; windows = $list }
        }
        "focus"   {
            $p = Get-Process | Where-Object { $_.MainWindowTitle -like "*$($req.title)*" } | Select-Object -First 1
            if (-not $p) { return @{ ok = $false; error = "no window with that title" } }
            [Native]::ShowWindow($p.MainWindowHandle, 9) | Out-Null
            [Native]::SetForegroundWindow($p.MainWindowHandle) | Out-Null
            return @{ ok = $true; title = $p.MainWindowTitle }
        }
        "uia-list" {
            $w = Get-Window $req.window
            if (-not $w) { return @{ ok = $false; error = "no window matching '$($req.window)'" } }
            $limit = 400; if ($req.limit) { $limit = [int]$req.limit }
            $items = @(); $n = 0
            foreach ($e in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
                if ($e.Current.Name -or $e.Current.AutomationId) { $items += (Describe-Element $e); $n++ }
                if ($n -ge $limit) { break }
            }
            return @{ ok = $true; window = (Describe-Element $w); controls = $items }
        }
        "uia-click" {
            $w = Get-Window $req.window
            if (-not $w) { return @{ ok = $false; error = "no window matching '$($req.window)'" } }
            $e = Find-Control $w $req.name $req.type
            if (-not $e) { return @{ ok = $false; error = "no control named '$($req.name)'" } }
            $pattern = $null
            if ($e.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) { $pattern.Invoke(); return @{ ok = $true; how = "invoke"; control = (Describe-Element $e) } }
            $r = $e.Current.BoundingRectangle
            if ($r.IsEmpty) { return @{ ok = $false; error = "control has no position" } }
            Click-At ($r.X + $r.Width / 2) ($r.Y + $r.Height / 2) "left" 1
            return @{ ok = $true; how = "click"; control = (Describe-Element $e) }
        }
        default   { return @{ ok = $false; error = "unknown command '$($req.cmd)'" } }
    }
}

Write-Host "Perch test helper running for $me. Watching $root\inbox"
while ($true) {
    foreach ($f in Get-ChildItem "$root\inbox" -Filter *.json -ErrorAction SilentlyContinue) {
        $id = [IO.Path]::GetFileNameWithoutExtension($f.Name)
        try {
            Start-Sleep -Milliseconds 30
            $req = Get-Content $f.FullName -Raw | ConvertFrom-Json
            Remove-Item $f.FullName -Force
            $res = Invoke-Request $req
        }
        catch {
            Remove-Item $f.FullName -Force -ErrorAction SilentlyContinue
            $res = @{ ok = $false; error = $_.Exception.Message }
        }
        Write-Result $id $res
    }
    # old answers and shots are cleaned after a day
    Get-ChildItem "$root\outbox", "$root\shots" -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-1) } | Remove-Item -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 250
}
