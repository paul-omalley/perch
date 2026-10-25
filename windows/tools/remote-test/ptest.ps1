<#
 ptest: the command Claude runs over SSH. It hands one request to the Perch test helper (which runs in the signed-in desktop session) and prints the answer.

   ptest ping
   ptest shot [name]                          screenshot of all screens -> C:\PerchTest\shots\<name>.png
   ptest click X Y [left|right|middle] [count]
   ptest move X Y
   ptest drag X1 Y1 X2 Y2                     press, move and release (set the PTEST_SHOTS environment variable to save a picture per step)
   ptest movewin "Perch" X Y                 move a window in steps to the screen position X,Y (write m1500 for -1500, as a minus sign would read as a switch)
   ptest keys "^k"                            SendKeys syntax: ^ is Ctrl, % is Alt, + is Shift, {ENTER}, {ESC}, {LEFT} ...
   ptest type "some text"
   ptest windows                              the windows that have titles
   ptest focus "Perch"                        bring a window to the front
   ptest uia-list "Perch" [limit]             named controls in a window, with their screen boxes
   ptest uia-click "Perch" "Keep Awake" [type]   press a control by name
#>
param(
    [Parameter(Position = 0, Mandatory = $true)][string]$Cmd,
    [Parameter(Position = 1)][string]$A,
    [Parameter(Position = 2)][string]$B,
    [Parameter(Position = 3)][string]$C,
    [Parameter(Position = 4)][string]$D,
    [int]$TimeoutSeconds = 20
)
$ErrorActionPreference = "Stop"
$root = "C:\PerchTest"
$req = @{ cmd = $Cmd }
switch ($Cmd) {
    "shot"      { if ($A) { $req.name = $A } }
    "click"     { $req.x = [int]$A; $req.y = [int]$B; $req.button = $(if ($C) { $C } else { "left" }); $req.count = $(if ($D) { [int]$D } else { 1 }) }
    "move"      { $req.x = [int]$A; $req.y = [int]$B }
    "drag"      { $req.x1 = [int]$A; $req.y1 = [int]$B; $req.x2 = [int]$C; $req.y2 = [int]$D; $req.steps = 90; $req.delay = 12; if ($env:PTEST_SHOTS) { $req.steps = 20; $req.delay = 40; $req.shots = $env:PTEST_SHOTS } }
    "movewin"   { $req.title = $A; $req.dx = [int](($B -replace "^m", "-")); $req.dy = [int](($C -replace "^m", "-")); $req.steps = 120; $req.delay = 8; if ($env:PTEST_SHOTS) { $req.steps = 12; $req.delay = 30; $req.shots = $env:PTEST_SHOTS } }
    "keys"      { $req.keys = $A }
    "type"      { $req.text = $A }
    "focus"     { $req.title = $A }
    "uia-list"  { $req.window = $A; if ($B) { $req.limit = [int]$B } }
    "uia-click" { $req.window = $A; $req.name = $B; if ($C) { $req.type = $C } }
}
if (-not (Test-Path "$root\inbox")) { throw "The helper is not installed (no $root\inbox). Run PerchTestHelper.ps1 -Install while signed in." }
$id = [guid]::NewGuid().ToString("N")
$req | ConvertTo-Json -Compress | Set-Content "$root\inbox\$id.tmp" -Encoding utf8
Move-Item "$root\inbox\$id.tmp" "$root\inbox\$id.json"
$out = "$root\outbox\$id.json"
$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
while (-not (Test-Path $out)) {
    if ((Get-Date) -gt $deadline) { throw "No answer in $TimeoutSeconds s. Is the helper running in the signed-in session? (Task Scheduler: 'Perch test helper'.) Is the screen locked?" }
    Start-Sleep -Milliseconds 100
}
Start-Sleep -Milliseconds 50
Get-Content $out -Raw
Remove-Item $out -Force
