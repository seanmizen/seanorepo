# capture-explorer.ps1: takes reference captures of Windows 10 Explorer.
#
# Where: Windows 10, at 100% scaling, on the primary monitor.
# What:  it opens Explorer on an empty test tree, and saves captures and the UI
#        Automation tree (names and rectangles) in -Out. It changes the light
#        or dark app theme while it runs, then puts the first value back.
#
# The captures contain Microsoft artwork and the names of your folders. Do not
# commit them. Commit only the numbers that you measure.
#
# -Part menus captures the ribbon buttons and the context menus instead. It only
# points at the menu items. It never clicks one.
#
# -Part search captures a search in the test tree, the preview pane, the details
# pane, and the pointer on their dividers. It adds test files to the tree. It
# turns each pane on and off again, also when it stops early. If a pane was on
# before, the captures of "pane on" and "pane off" are the other way round.
#
# Do not use the mouse or the keyboard while it runs. Before each key or click,
# the script checks that its own Explorer window has the focus, and that a click
# is on that window. If not, it stops.
param([string]$Out = 'D:\winlike-ref\out', [string]$Tree = 'D:\winlike-ref\tree',
      [ValidateSet('window', 'menus', 'search')][string]$Part = 'window')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class W {
  public struct R { public int L, T, Rt, B; }
  public struct P { public int X, Y; }
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int t, uint f);
  [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(P p);
  [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint f);
  public static IntPtr RootAt(int x, int y) { P p; p.X = x; p.Y = y; return GetAncestor(WindowFromPoint(p), 2); }
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern bool GetCursorPos(out P p);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, IntPtr e);
  [DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, IntPtr e);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, string l, uint f, uint t, out IntPtr r);
  public struct C { public int Size, Flags; public IntPtr Cursor; public P At; }
  [DllImport("user32.dll")] static extern bool GetCursorInfo(ref C c);
  [DllImport("user32.dll")] static extern IntPtr LoadCursor(IntPtr h, IntPtr id);
  // True when the pointer is the left and right arrow, thus on a divider.
  public static bool OnDivider() { C c = new C(); c.Size = Marshal.SizeOf(typeof(C)); GetCursorInfo(ref c); return c.Cursor == LoadCursor(IntPtr.Zero, (IntPtr)32644); }
  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out R r, int s);
}
'@
[void][W]::SetProcessDPIAware()
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
$firstTheme = (Get-ItemProperty $key).AppsUseLightTheme
$firstPos = New-Object W+P; [void][W]::GetCursorPos([ref]$firstPos)
$script:h = [IntPtr]::Zero
$notes = New-Object System.Collections.ArrayList
function Note($t) { [void]$notes.Add($t); Write-Output $t }

New-Item -ItemType Directory -Force $Out, "$Tree\Alpha\Beta", "$Tree\Alpha\Gamma", "$Tree\Alpha\Delta", "$Tree\Echo" | Out-Null
foreach ($f in 'notes.txt', 'data.csv') { if (-not (Test-Path "$Tree\Alpha\$f")) { Set-Content "$Tree\Alpha\$f" 'winlike' } }

function SetTheme([int]$light) {
  Set-ItemProperty $key AppsUseLightTheme $light
  $r = [IntPtr]::Zero
  [void][W]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [IntPtr]::Zero, 'ImmersiveColorSet', 2, 1000, [ref]$r)
  Start-Sleep -Milliseconds 1500
}
function Focus {
  [W]::keybd_event(0x87, 0, 0, [IntPtr]::Zero); [W]::keybd_event(0x87, 0, 2, [IntPtr]::Zero)
  [void][W]::SetForegroundWindow($script:h); Start-Sleep -Milliseconds 300
}
function Guard { if ([W]::GetForegroundWindow() -ne $script:h) { throw 'The test window does not have the focus. Stopped.' } }
function Keys($k) { Guard; [System.Windows.Forms.SendKeys]::SendWait($k); Start-Sleep -Milliseconds 500 }
function Point($x, $y) { [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 450 }
# A click must be on the test window. The focus alone is not sufficient.
function Click($x, $y) { Guard; Point $x $y; if ([W]::RootAt($x, $y) -ne $script:h) { throw "The point $x,$y is not on the test window. Stopped." } [W]::mouse_event(2,0,0,0,[IntPtr]::Zero); [W]::mouse_event(4,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 700 }
function Bounds { $r = New-Object W+R; [void][W]::DwmGetWindowAttribute($script:h, 9, [ref]$r, 16); $r }
function Shot($name) {
  $r = Bounds; $w = $r.Rt - $r.L; $t = $r.B - $r.T
  $b = New-Object System.Drawing.Bitmap $w, $t
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen($r.L, $r.T, 0, 0, $b.Size); $g.Dispose()
  $b.Save("$Out\$name.png"); $b.Dispose()
}
function Root { [System.Windows.Automation.AutomationElement]::FromHandle($script:h) }
function Dump($name) {
  $o = Bounds
  $all = (Root).FindAll('Descendants', [System.Windows.Automation.Condition]::TrueCondition)
  $lines = foreach ($e in $all) {
    $c = $e.Current; $q = $c.BoundingRectangle
    if ($q.IsEmpty) { $box = '-' } else { $box = '{0},{1} {2}x{3}' -f ($q.X - $o.L), ($q.Y - $o.T), $q.Width, $q.Height }
    '{0}|{1}|{2}|{3}|{4}' -f $c.ControlType.ProgrammaticName.Replace('ControlType.', ''), $c.Name, $box, $c.ClassName, $c.AccessKey
  }
  $lines | Set-Content -Encoding UTF8 "$Out\$name.txt"
}
function Focused { $e = [System.Windows.Automation.AutomationElement]::FocusedElement; $v = ''
  try { $v = $e.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value } catch {}
  $s = ''; try { $s = ($e.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern).GetSelection() | ForEach-Object { $_.GetText(300) }) -join '' } catch {}
  '{0} name="{1}" value="{2}" selected="{3}"' -f $e.Current.ControlType.ProgrammaticName, $e.Current.Name, $v, $s }

# A right click, with the same check as Click.
function RightClick($x, $y) { Guard; Point $x $y; if ([W]::RootAt($x, $y) -ne $script:h) { throw "The point $x,$y is not on the test window. Stopped." } [W]::mouse_event(8,0,0,0,[IntPtr]::Zero); [W]::mouse_event(16,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 1200 }
function Esc { [W]::keybd_event(0x1B, 0, 0, [IntPtr]::Zero); [W]::keybd_event(0x1B, 0, 2, [IntPtr]::Zero); Start-Sleep -Milliseconds 350 }
function Menus { $c = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ClassNameProperty), '#32768'
  @([System.Windows.Automation.AutomationElement]::RootElement.FindAll('Children', $c)) + @((Root).FindAll('Children', $c)) }
function ShotBox($name, $x, $y, $w, $t) {
  $b = New-Object System.Drawing.Bitmap ([int]$w), ([int]$t); $g = [System.Drawing.Graphics]::FromImage($b)
  $g.CopyFromScreen([int]$x, [int]$y, 0, 0, $b.Size); $g.Dispose(); $b.Save("$Out\$name.png"); $b.Dispose() }
# Saves the open menu: its picture with 8 px around it, and a hover.
function SaveMenu($name) {
  $m = Menus | Select-Object -First 1
  if (-not $m) { Note "$name`: no menu"; return }
  $q = $m.Current.BoundingRectangle; $o = Bounds
  Note ("{0}: menu at {1},{2} size {3}x{4}" -f $name, ($q.X - $o.L), ($q.Y - $o.T), $q.Width, $q.Height)
  ShotBox $name ($q.X - 8) ($q.Y - 8) ($q.Width + 16) ($q.Height + 16)
  # Explorer gives no item list. The last item is 14 px above the lower edge.
  Point ($q.X + 60) ($q.Y + $q.Height - 14); ShotBox "$name-hover" ($q.X - 8) ($q.Y - 8) ($q.Width + 16) ($q.Height + 16)
}
function Rows { $c = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ControlTypeProperty), ([System.Windows.Automation.ControlType]::ListItem)
  ((Root).FindAll('Descendants', $c) | ForEach-Object { $_.Current } | Where-Object { $_.Name -match '^(Beta|Gamma|Delta|notes|data)' } | Sort-Object { $_.BoundingRectangle.Y } | ForEach-Object Name) -join ', ' }
function RibbonPart {
  foreach ($t in @(@('dark', 0), @('light', 1))) {
    $n = $t[0]; SetTheme $t[1]; Focus; Guard; $o = Bounds; $quietX = $o.L + 950; $quietY = $o.B - 60
    Click ($o.L + 86) ($o.T + 43); Click ($o.L + 400) ($o.T + 287)   # Home, and one file, so that the buttons are on
    Point $quietX $quietY; Shot "$n-home-on"; if ($n -eq 'dark') { Dump 'uia-home-on' }
    foreach ($b in @(@('large', 94, 85), @('small', 186, 70), @('split-top', 380, 75), @('split-bottom', 380, 112), @('tab', 145, 43), @('file', 28, 43), @('collapse', 1052, 43))) {
      Point ($o.L + $b[1] + 1) ($o.T + $b[2]); Point ($o.L + $b[1]) ($o.T + $b[2]); Shot "$n-home-hover-$($b[0])" }
    Click ($o.L + 200) ($o.T + 43); Point $quietX $quietY; Shot "$n-view-on"; if ($n -eq 'dark') { Dump 'uia-view-on' }
    Click ($o.L + 609) ($o.T + 105); SaveMenu "$n-menu-sort"; Esc; Esc
    Focus; Click ($o.L + 86) ($o.T + 43)
    Click ($o.L + 950) ($o.T + 500); Point ($o.L + 401) ($o.T + 245); Point ($o.L + 400) ($o.T + 245); Shot "$n-row-hover2"
    foreach ($m in @(@('file', 285, 308), @('folder', 285, 224), @('background', 700, 480), @('header', 540, 195))) {
      Focus; RightClick ($o.L + $m[1]) ($o.T + $m[2]); SaveMenu "$n-menu-$($m[0])"; Esc; Esc }
  }
  Focus; $o = Bounds
  foreach ($c in @(@('Date', 560), @('Type', 700), @('Size', 800), @('Name', 300))) {
    foreach ($i in 1, 2) { Click ($o.L + $c[1]) ($o.T + 195); Note "$($c[0]) click $i`: $(Rows)" } }
  if ((Rows) -notmatch '^Beta') { Click ($o.L + 300) ($o.T + 195) }
}

# Finds the dividers: moves the pointer along a line in the file area.
function Dividers($name) {
  $o = Bounds; $y = $o.B - 120; $on = @()
  for ($x = $o.L + 150; $x -lt $o.Rt - 10; $x += 2) { [void][W]::SetCursorPos($x, $y); Start-Sleep -Milliseconds 12; if ([W]::OnDivider()) { $on += ($x - $o.L) } }
  Note "$name`: the divider pointer shows at x = $($on -join ' ')"
  if ($on.Count) { Point ($o.L + $on[-1]) $y; Shot "$name-divider-hover" }
}
# One pane: on, captures, off. The key is a switch, and Windows remembers it.
function PanePart($name, $keys) {
  Focus; Keys $keys
  try {
    $o = Bounds; Point ($o.L + 500) ($o.B - 60); Shot "$name-none"
    Focus; Click ($o.L + 400) ($o.T + 287); Point ($o.L + 500) ($o.B - 60); Start-Sleep -Milliseconds 800
    Shot "$name-file"; Dump "uia-$name"; Dividers $name
  } finally { Focus; Keys $keys }
  Shot "$name-off"
}
function SearchPart {
  foreach ($t in @(@('dark', 0), @('light', 1))) {
    $n = $t[0]; SetTheme $t[1]
    PanePart "$n-preview" '%p'
    PanePart "$n-details" '%+p'
    foreach ($s in @(@('name', 'needle'), @('text', 'winlike'), @('none', 'zzqqzz'))) {
      Focus; Keys '^e'; Keys $s[1]; Shot "$n-search-$($s[0])-first"
      Start-Sleep -Seconds 4; $o = Bounds; Point ($o.L + 900) ($o.B - 40); Shot "$n-search-$($s[0])"
      if ($n -eq 'dark') { Dump "uia-search-$($s[0])"; Note "search $($s[0]): $(Focused)" }
      if ($s[0] -eq 'name') { Point ($o.L + 400) ($o.T + 215); Shot "$n-search-row-hover"; Click ($o.L + 400) ($o.T + 215); Shot "$n-search-row-selected" }
      Focus; Keys '^e'; Keys '{ESC}'; Keys '{ESC}'; Shot "$n-search-$($s[0])-after-esc"
      Focus; Keys '%{LEFT}'; Shot "$n-search-$($s[0])-after-back"; Focus; Keys '%{RIGHT}'
      if ($n -eq 'dark') { Shot "dark-search-$($s[0])-after-forward" }
      Focus; Keys '^e'; Keys '^a'; Keys '{DEL}'; Start-Sleep -Milliseconds 800
    }
  }
}

try {
  if ($Part -eq 'search') {
    foreach ($f in 'needle one.txt', 'Beta\needle two.txt', 'Gamma\Needle three.csv') { if (-not (Test-Path "$Tree\Alpha\$f")) { Set-Content "$Tree\Alpha\$f" 'a line with the word winlike in it' } }
  }
  Start-Process explorer.exe "/n,`"$Tree\Alpha`""
  $shell = New-Object -ComObject Shell.Application
  $url = ([Uri]"$Tree\Alpha").AbsoluteUri
  for ($i = 0; $i -lt 40 -and $script:h -eq [IntPtr]::Zero; $i++) {
    Start-Sleep -Milliseconds 250
    foreach ($w in $shell.Windows()) { if ($w.LocationURL -eq $url) { $script:h = [IntPtr]$w.HWND } }
  }
  if ($script:h -eq [IntPtr]::Zero) { throw 'The test window did not open.' }
  [void][W]::SetWindowPos($script:h, [IntPtr](-1), 200, 120, 1100, 640, 0x40)
  Start-Sleep -Milliseconds 700

  if ($Part -eq 'menus') { RibbonPart } elseif ($Part -eq 'search') { SearchPart }
  else { foreach ($t in @(@('dark', 0), @('light', 1))) {
    $n = $t[0]; SetTheme $t[1]; Focus; Guard
    $o = Bounds
    Point ($o.L + 700) ($o.B - 60)
    Shot "$n-rest"
    if ($n -eq 'dark') { Dump 'uia-home' }
    # The address bar. Explorer gives no rectangles for the folders in it, so
    # these offsets are measured from dark-rest.png (tree D:\winlike-ref\tree).
    $cy = $o.T + 164
    Point ($o.L + 404) $cy; Shot "$n-hover-name"
    Point ($o.L + 424) $cy; Shot "$n-hover-chevron"
    Click ($o.L + 424) $cy; Shot "$n-menu"
    Point ($o.L + 500) ($o.T + 208); Shot "$n-menu-hover"
    [W]::keybd_event(0x1B, 0, 0, [IntPtr]::Zero); [W]::keybd_event(0x1B, 0, 2, [IntPtr]::Zero); Start-Sleep -Milliseconds 400
    Focus
    Click ($o.L + 700) $cy; Shot "$n-edit"; Note "$n click on empty space: $(Focused)"
    Keys '{ESC}'; Note "$n Esc one time: $(Focused)"; Keys '{ESC}'
    if ($n -eq 'dark') {
      foreach ($k in @(@('Ctrl+L', '^l'), @('Alt+D', '%d'), @('F4', '{F4}'), @('Ctrl+E', '^e'), @('Ctrl+F', '^f'), @('F3', '{F3}'))) {
        Focus; Keys $k[1]; Note "$($k[0]): $(Focused)"; Shot "dark-key-$($k[0])"
        Keys '{ESC}'; Keys '{ESC}'
      }
      foreach ($tab in @(@('Share', 145), @('View', 200))) {
        Focus; Click ($o.L + $tab[1]) ($o.T + 43); Point ($o.L + 700) ($o.B - 60); Shot "dark-ribbon-$($tab[0])"
      }
    } else {
      $o = Bounds; Point ($o.L + 700) ($o.B - 60); Shot 'light-ribbon-View'
    }
    # File rows: hover, selected, selected and hover.
    $o = Bounds; Point ($o.L + 400) ($o.T + 245); Shot "$n-row-hover"
    Focus; Click ($o.L + 400) ($o.T + 245); Shot "$n-row-selected-hover"
    Point ($o.L + 700) ($o.B - 60); Shot "$n-row-selected"
    # Caption buttons.
    $o = Bounds; if ($n -eq 'dark') { Focus; Click ($o.L + 86) ($o.T + 43) }
    Point ($o.Rt - 23) ($o.T + 15); Shot "$n-hover-close"
    Point ($o.Rt - 69) ($o.T + 15); Shot "$n-hover-max"
    Point ($o.L + 700) ($o.B - 60)
  } }
}
catch { Note "STOPPED: $_ (line $($_.InvocationInfo.ScriptLineNumber))" }
finally {
  if ($script:h -ne [IntPtr]::Zero) { [void][W]::PostMessage($script:h, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) }
  SetTheme $firstTheme
  [void][W]::SetCursorPos($firstPos.X, $firstPos.Y)
  $notes | Set-Content -Encoding UTF8 "$Out\notes-$Part.txt"
  Write-Output "theme now: $((Get-ItemProperty $key).AppsUseLightTheme) (was $firstTheme)"
}
