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
# -Part keys follows the focus with Tab, F6 and the keys of the two boxes.
# -Part feel captures drags, the navigation pane and the column chooser. It
# needs a hidden ribbon. It cancels each drag with Esc.
#
# -Part parity puts a white and a black picture behind the window, for its
# shadow. -Part views tries the views of the search results.
# -Part fade times the highlight of a match. -Part large times a folder with
# 40,000 files. -Part quick captures the menu of the quick access toolbar, and the
# current row of the navigation pane. -Part thispc captures This PC.
# -Part layouts captures a folder in each view. -Part history follows the history
# list of the address bar. -Part drag captures the drags of files.
#
# Do not use the mouse or the keyboard while it runs. Before each key or click,
# the script checks that its own Explorer window has the focus, and that a click
# is on that window. If not, it stops.
param([string]$Out = 'D:\winlike-ref\out', [string]$Tree = 'D:\winlike-ref\tree',
      [ValidateSet('window', 'menus', 'search', 'keys', 'feel', 'parity', 'views', 'fade', 'large', 'quick', 'thispc', 'layouts', 'history', 'drag')][string]$Part = 'window')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes, WindowsBase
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
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, System.Text.StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out R r);
  public static string NameAt(int x, int y) { IntPtr h = RootAt(x, y); var s = new System.Text.StringBuilder(200); GetClassName(h, s, 200); R r; GetWindowRect(h, out r); return s + " " + r.L + "," + r.T + " " + (r.Rt - r.L) + "x" + (r.B - r.T); }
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
function Other($x, $y) { $q = (Get-Process -Id ([System.Windows.Automation.AutomationElement]::FromPoint((New-Object System.Windows.Point $x, $y)).Current.ProcessId)).ProcessName
  "The point $x,$y is not on the test window, but on one of $q [$([W]::NameAt($x, $y))]. Stopped." }
function Click($x, $y) { Guard; Point $x $y; if ([W]::RootAt($x, $y) -ne $script:h) { throw (Other $x $y) } [W]::mouse_event(2,0,0,0,[IntPtr]::Zero); [W]::mouse_event(4,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 700 }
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

# The keyboard: where the focus goes. It presses only keys that move the focus,
# open and close a list, or edit the text of the two boxes.
function Who {
  $e = [System.Windows.Automation.AutomationElement]::FocusedElement
  if (-not $e) { return 'nothing' }
  $c = $e.Current; $v = $null; $t = ''
  if ($e.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$v)) { $t = " value='$($v.Current.Value)'" }
  "$($c.LocalizedControlType) '$($c.Name)' [$($c.ClassName)/$($c.AutomationId)] key='$($c.AccessKey)$($c.AcceleratorKey)' help='$($c.HelpText)'$t"
}
function Walk($name, $key, $count) { Focus; for ($i = 1; $i -le $count; $i++) { Keys $key; Note "$name $i`: $(Who)" } }
function KeysPart {
  Focus; Note "after opening: $(Who)"
  Walk 'Tab' '{TAB}' 14
  Walk 'Shift+Tab' '+{TAB}' 14
  Walk 'F6' '{F6}' 8
  Walk 'Shift+F6' '+{F6}' 8
  foreach ($b in @(@('search', '^e'), @('address', '%d'))) {
    $n = $b[0]
    Focus; Keys $b[1]; Note "$n opened: $(Who)"
    if ($n -eq 'address') { Keys '^a'; Keys '{DEL}'; Note "$n Ctrl+A Delete: $(Who)" }
    foreach ($c in 'a', 'l') { Keys $c }; Start-Sleep -Milliseconds 1200; Note "$n typed al: $(Who)"
    Keys '{BACKSPACE}'; Note "$n Backspace 1: $(Who)"
    Keys '{BACKSPACE}'; Note "$n Backspace 2, empty: $(Who)"
    Start-Sleep -Milliseconds 1500; Note "$n empty, later: $(Who)"; Shot "keys-$n-empty"
    Keys '{BACKSPACE}'; Note "$n Backspace when empty: $(Who)"
    Keys 'b'; Note "$n typed again: $(Who)"
    Keys '^a'; Keys '{DEL}'; Note "$n Ctrl+A Delete again: $(Who)"
    Keys 'b'; Start-Sleep -Milliseconds 1200; Keys '{TAB}'; Note "$n Tab with text: $(Who)"
    Focus; Keys $b[1]; Keys '{ESC}'; Note "$n Esc 1: $(Who)"; Keys '{ESC}'; Note "$n Esc 2: $(Who)"; Keys '{ESC}'; Note "$n Esc 3: $(Who)"
  }
  Focus; Keys '^e'; Keys 'needle'; Keys '{ENTER}'; Start-Sleep -Seconds 3; Note "search Enter: $(Who)"
  Keys '{F6}'; Note "search Enter, F6: $(Who)"
  Focus; Keys '^e'; Keys '{ESC}'; Keys '{ESC}'; Note "search closed: $(Who)"
}

# The navigation pane, the drags and the column chooser. Every drag ends with
# Esc before the button goes up, so nothing is dropped.
function TreeRow($name, $nth) {
  $c = New-Object System.Windows.Automation.AndCondition (New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ControlTypeProperty), ([System.Windows.Automation.ControlType]::TreeItem)), (New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::NameProperty), $name)
  $f = @((Root).FindAll('Descendants', $c)); $on = @($f | Where-Object { -not $_.Current.IsOffscreen })
  if ($on.Count -le $nth) { [void]$notes.Add("no row '$name' number $nth ($($f.Count) in all)"); return $null }
  $q = $on[$nth].Current.BoundingRectangle; $o = Bounds
  [void]$notes.Add(("row '{0}' {1}: {2},{3} size {4}x{5}" -f $name, $nth, ($q.X - $o.L), ($q.Y - $o.T), $q.Width, $q.Height)); $q }
function DragShots($name, $x1, $y1, $points) {
  Guard; Point $x1 $y1; if ([W]::RootAt($x1, $y1) -ne $script:h) { throw 'The drag does not start on the test window.' }
  [W]::mouse_event(2,0,0,0,[IntPtr]::Zero)
  try { for ($i = 1; $i -le 6; $i++) { [void][W]::SetCursorPos($x1 + 3 * $i, $y1 + 2 * $i); Start-Sleep -Milliseconds 60 }
    $i = 0; foreach ($q in $points) { $i++; [void][W]::SetCursorPos($q[0] - 2, $q[1]); Start-Sleep -Milliseconds 100; Point $q[0] $q[1]; Shot "$name-$i" }
  } finally { Esc; [W]::mouse_event(4,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 500 } }
function FeelPart {
  # Places with the ribbon hidden, from dark-nav-top.png.
  $min = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Ribbon' -EA 0).MinimizedStateTabletModeOff
  Note "ribbon hidden: $min"; if ($min -ne 1) { throw 'The ribbon is open. These places are for a hidden ribbon.' }
  foreach ($t in @(@('dark', 0), @('light', 1))) {
    $n = $t[0]; SetTheme $t[1]; Focus; $o = Bounds; $qx = $o.L + 950; $qy = $o.B - 60; $L = $o.L; $T0 = $o.T
    Point ($L + 110) ($T0 + 400); Guard; [W]::mouse_event(0x800,0,0,6000,[IntPtr]::Zero); Start-Sleep -Milliseconds 600
    DragShots "$n-drag-address" ($L + 118) ($T0 + 72) @(@(($L + 90), ($T0 + 118)), @(($L + 90), ($T0 + 154)), @(($L + 90), ($T0 + 166)), @(($L + 800), ($T0 + 450)))
    Focus; DragShots "$n-drag-quick" ($L + 80) ($T0 + 118) @(@(($L + 800), ($T0 + 450)), @(($L + 300), ($T0 + 132)))
    Focus; DragShots "$n-drag-pinned" ($L + 80) ($T0 + 166) @(@(($L + 90), ($T0 + 130)), @(($L + 800), ($T0 + 450)))
    Focus; RightClick ($L + 80) ($T0 + 118); SaveMenu "$n-menu-nav-quick"; Esc; Esc
    Focus; RightClick ($L + 75) ($T0 + 142); SaveMenu "$n-menu-nav-pinned"; Esc; Esc
    Focus; Click ($L + 75) ($T0 + 142); Start-Sleep -Milliseconds 700; Shot "$n-nav-current-hover"; Note "$n click on Desktop: $(Who)"
    Point $qx $qy; Shot "$n-nav-current-focus"
    Keys '{TAB}'; Shot "$n-nav-current-tab"; Note "$n Tab: $(Who)"
    Click $qx $qy; Shot "$n-nav-current-files-focus"; Note "$n click in the files: $(Who)"
    Click ($L + 80) ($T0 + 118); Start-Sleep -Milliseconds 700; Point $qx $qy; Shot "$n-nav-quick-current"; Note "$n click on Quick access: $(Who)"
    Focus; Keys '%{LEFT}'; Keys '%{LEFT}'; Start-Sleep -Milliseconds 700
    foreach ($k in @(@('preview', '%p'), @('details', '%+p'))) { Focus; Keys $k[1]
      try { Click ($L + 300) ($T0 + 237); Point $qx $qy; Start-Sleep -Milliseconds 900; Shot "$n-$($k[0])-file" } finally { Focus; Keys $k[1] } }
  }
  Focus; $o = Bounds; RightClick ($o.L + 540) ($o.T + 103); $m = Menus | Select-Object -First 1
  if ($m) { $q = $m.Current.BoundingRectangle; Point ($q.X + 60) ($q.Y + $q.Height - 14)
    [W]::mouse_event(2,0,0,0,[IntPtr]::Zero); [W]::mouse_event(4,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 1200
    $r = New-Object W+R; [void][W]::DwmGetWindowAttribute([W]::GetForegroundWindow(), 9, [ref]$r, 16)
    ShotBox 'columns-dialog' $r.L $r.T ($r.Rt - $r.L) ($r.B - $r.T); Note "columns dialog $($r.Rt - $r.L)x$($r.B - $r.T): $(Who)"; Esc }
}

# The window on a full screen white picture, then on a black one. Two known
# backgrounds give the exact colour and alpha of each pixel outside the window.
function Backdrop($color) {
  $file = "$Out\backdrop-$($color.Name).png"; $b = New-Object System.Drawing.Bitmap 1920, 1080
  $g = [System.Drawing.Graphics]::FromImage($b); $g.Clear($color); $g.Dispose(); $b.Save($file); $b.Dispose()
  $f = New-Object System.Windows.Forms.Form; $f.FormBorderStyle = 'None'; $f.StartPosition = 'Manual'; $f.ShowInTaskbar = $false
  $f.Bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $f.BackgroundImage = [System.Drawing.Image]::FromFile($file); $f.BackgroundImageLayout = 'None'
  $f.Show(); # not TopMost: it must stay behind the test window when it has the focus
  [System.Windows.Forms.Application]::DoEvents(); $f }
function ParityPart {
  foreach ($c in [System.Drawing.Color]::White, [System.Drawing.Color]::Black) {
    $f = Backdrop $c
    try { foreach ($t in @(@('dark', 0), @('light', 1))) {
      SetTheme $t[1]; Start-Sleep -Milliseconds 1200; $f.Activate(); [System.Windows.Forms.Application]::DoEvents()
      [void][W]::SetWindowPos($script:h, [IntPtr](-1), 200, 120, 1100, 640, 0x40); [void][W]::SetCursorPos(1900, 1000); Focus; Start-Sleep -Milliseconds 500
      $o = Bounds; $n = "parity-$($t[0])-$($c.Name.ToLower())"
      ShotBox "$n-active" ($o.L - 64) ($o.T - 64) ($o.Rt - $o.L + 128) ($o.B - $o.T + 128)
      $f.Activate(); [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 600
      Note "$n inactive: explorer in front $([W]::GetForegroundWindow() -eq $script:h)"
      ShotBox "$n-inactive" ($o.L - 64) ($o.T - 64) ($o.Rt - $o.L + 128) ($o.B - $o.T + 128)
      Note "$n window $($o.Rt - $o.L)x$($o.B - $o.T), 64 px around it"
    } } finally { $f.Close(); $f.Dispose() }
  }
}
# The highlight of a match, in time from the last key. One pixel beside the
# text gives the fill, and one on the edge gives the edge.
function FadePart {
  foreach ($t in @(@('dark', 0), @('light', 1))) {
    SetTheme $t[1]; Start-Sleep -Milliseconds 900; Focus; $o = Bounds; Keys '^e'; Guard
    [System.Windows.Forms.SendKeys]::SendWait('needle'); $w = [Diagnostics.Stopwatch]::StartNew(); $last = ''
    $b = New-Object System.Drawing.Bitmap 1, 24; $g = [System.Drawing.Graphics]::FromImage($b)
    while ($w.ElapsedMilliseconds -lt 7000) {
      $g.CopyFromScreen($o.L + 336, $o.T + 99, 0, 0, $b.Size); $c = (0..23 | ForEach-Object { $b.GetPixel(0, $_).Name.Substring(2) } | Select-Object -Unique) -join ' '
      if ($c -ne $last) { Note "$($t[0]) $($w.ElapsedMilliseconds) ms: $c"; $last = $c }
      Start-Sleep -Milliseconds 15 }
    $g.Dispose(); $b.Dispose(); Shot "fade-$($t[0])-end"; Focus; Keys '^e'; Keys '^a'; Keys '{DEL}'; Keys '{ESC}'
  }
}

# A folder with 40,000 files: when the window changes, and for how long. Make
# the folder first. Then the menu of the quick access toolbar, and the row of
# the navigation pane that is current after each way to open one folder.
function Changes($name, $act, $rest = 3500) {
  $o = Bounds; $b = New-Object System.Drawing.Bitmap 780, 445; $g = [System.Drawing.Graphics]::FromImage($b); $md = [Security.Cryptography.MD5]::Create()
  $box = New-Object System.Drawing.Rectangle 0, 0, 780, 445
  function Sum { $g.CopyFromScreen($o.L + 225, $o.T + 184, 0, 0, $b.Size); $d = $b.LockBits($box, 'ReadOnly', 'Format32bppRgb'); $a = New-Object byte[] ($d.Stride * 445)
    [Runtime.InteropServices.Marshal]::Copy($d.Scan0, $a, 0, $a.Length); $b.UnlockBits($d); [BitConverter]::ToString($md.ComputeHash($a)) }
  $last = Sum; Guard; $w = [Diagnostics.Stopwatch]::StartNew(); & $act; $all = @(); $quiet = 0
  while ($w.ElapsedMilliseconds -lt 20000 -and ($quiet -eq 0 -or $w.ElapsedMilliseconds - $quiet -lt $rest)) { $n = Sum; $t = $w.ElapsedMilliseconds; if ($n -ne $last) { $last = $n; $quiet = $t; $all += $t } }
  $g.Dispose(); $b.Dispose(); Note "$name`: changes at $(if ($all.Count -gt 12) { "$($all[0..5] -join ', ') ... $($all[-3..-1] -join ', ')" } else { $all -join ', ' }) ms" }
function Press($x, $y) { [void][W]::SetCursorPos($x, $y); if ([W]::RootAt($x, $y) -ne $script:h) { throw 'Not on the test window.' } [W]::mouse_event(2,0,0,0,[IntPtr]::Zero); [W]::mouse_event(4,0,0,0,[IntPtr]::Zero) }
function GoTo($path) { Focus; Keys '%d'; [System.Windows.Forms.SendKeys]::SendWait($path) ; Start-Sleep -Milliseconds 700; Keys '{ENTER}'; Start-Sleep -Milliseconds 1500 }
function LargePart {
  Focus; $o = Bounds
  foreach ($i in 1, 2) {
    Focus; Keys '%d'; [System.Windows.Forms.SendKeys]::SendWait('D:\winlike-ref\big'); Start-Sleep -Milliseconds 900
    Changes "open $i" { [System.Windows.Forms.SendKeys]::SendWait('{ENTER}') }; Shot "large-open-$i"
    if ($i -eq 1) { GoTo "$Tree\Alpha" } }
  $c = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ControlTypeProperty), ([System.Windows.Automation.ControlType]::SplitButton)
  # Copies, because Explorer does not answer while it sorts.
  $heads = @{}; (Root).FindAll('Descendants', $c) | ForEach-Object { $heads[$_.Current.Name] = $_.Current.BoundingRectangle }
  foreach ($n in 'Type', 'Date modified', 'Name') { $q = $heads[$n]; if ($q) { Focus; Changes "sort by $n" { Press ($q.X + 20) ($q.Y + $q.Height / 2) } 8000; Shot "large-sort-$n" } }
  Focus; Press ($o.L + 500) ($o.T + 300); Start-Sleep -Milliseconds 400; Changes 'End key' { [System.Windows.Forms.SendKeys]::SendWait('{END}') }; Shot 'large-end'
}
function CurrentRow {
  $c = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ControlTypeProperty), ([System.Windows.Automation.ControlType]::TreeItem)
  $w = [System.Windows.Automation.TreeWalker]::ControlViewWalker
  (@((Root).FindAll('Descendants', $c)) | Where-Object { $p = $null; $_.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern, [ref]$p) -and $p.Current.IsSelected } |
    ForEach-Object { "$($_.Current.Name) in $($w.GetParent($_).Current.Name)" }) -join ' + ' }
function QuickPart {
  Focus; $o = Bounds; $c = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::NameProperty), 'Customise Quick Access Toolbar'
  $e = (Root).FindFirst('Descendants', $c); if ($e) { $q = $e.Current.BoundingRectangle; $x = $q.X + $q.Width / 2; $y = $q.Y + $q.Height / 2 } else { Note 'the arrow has no name, so this uses its place with four buttons'; $x = $o.L + 112; $y = $o.T + 16 }
  Click $x $y; Start-Sleep -Milliseconds 500; ShotBox 'quick-menu' ($o.L - 8) ($o.T - 8) 420 420
  $m = Menus | Select-Object -First 1
  $c = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ControlTypeProperty), ([System.Windows.Automation.ControlType]::MenuItem)
  foreach ($root in @((Root), [System.Windows.Automation.AutomationElement]::FocusedElement)) { if ($root) { Note "menu items: $((@($root.FindAll('Subtree', $c)) | ForEach-Object { $_.Current.Name }) -join ' | ')" } }
  Esc; Esc
  $down = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path; $lnk = "$Tree\Alpha\aa link.lnk"
  $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk); $s.TargetPath = $down; $s.Save()
  try {
    Note "start: $(CurrentRow)"
    $q = TreeRow 'Downloads' 0; Click ($q.X + 60) ($q.Y + 11); Start-Sleep 1; Note "click in Quick access: $(CurrentRow)"
    GoTo "$Tree\Alpha"; Note "address of a test folder: $(CurrentRow)"
    Focus; Keys '%{LEFT}'; Start-Sleep 1; Note "Back: $(CurrentRow)"
    Keys '%{RIGHT}'; Start-Sleep 1; Note "Forward: $(CurrentRow)"
    GoTo $down; Start-Sleep 3; Note "address of Downloads: $(CurrentRow)"
    GoTo "$Tree\Alpha"; Focus; Keys '{F5}'; $i = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::NameProperty), 'aa link'
    $r = (Root).FindFirst('Descendants', $i); if ($r) { $q = $r.Current.BoundingRectangle; Press ($q.X + 40) ($q.Y + 10); Start-Sleep -Milliseconds 60; Press ($q.X + 40) ($q.Y + 10); Start-Sleep 2; Note "link in a folder: $(CurrentRow)" } else { Note 'link not found' }
    # A link on the desktop opens a new window.
    $old = @($shell.Windows() | ForEach-Object { $_.HWND }); $main = $script:h; Start-Process explorer.exe "`"$lnk`""; for ($i = 0; $i -lt 24 -and @($shell.Windows() | Where-Object { $_.HWND -notin $old }).Count -eq 0; $i++) { Start-Sleep -Milliseconds 250 }; Start-Sleep 2
    $new = @($shell.Windows() | Where-Object { $_.HWND -notin $old })
    if ($new.Count -eq 1) { $script:h = [IntPtr]$new[0].HWND; Note "link in a new window: $(CurrentRow)"; [void][W]::PostMessage($script:h, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) } else { Note "new windows: $($new.Count)" }
    $script:h = $main
  } finally { Remove-Item -LiteralPath $lnk }
}

# The views of the search results.
# This PC in each view, with its groups. The view and the icon size of the user
# come back at the end.
function ThisPcPart {
  $win = $shell.Windows() | Where-Object { [IntPtr]$_.HWND -eq $script:h } | Select-Object -First 1
  $win.Navigate2('shell:MyComputerFolder'); Start-Sleep -Seconds 2
  $v = $win.Document; $was = @($v.CurrentViewMode, $v.IconSize, $v.SortColumns, $v.GroupBy); Note "first: view $($was[0]) icon $($was[1]) sort $($was[2]) group $($was[3])"
  $views = @(@('tiles', 6, 48), @('details', 4, 16), @('large', 1, 96), @('medium', 1, 48), @('content', 8, 32), @('list', 3, 16), @('small', 1, 16))
  function Headers { $c = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ControlTypeProperty), ([System.Windows.Automation.ControlType]::Group)
    @((Root).FindAll('Descendants', $c) | Where-Object { $_.Current.ClassName -eq 'UIGroupItem' }) }
  try {
    foreach ($t in @(@('dark', 0), @('light', 1))) {
      SetTheme $t[1]; Focus; $o = Bounds
      foreach ($w in $views) {
        if ($t[0] -eq 'light' -and $w[0] -notin 'tiles', 'details') { continue }
        $v.CurrentViewMode = $w[1]; $v.IconSize = $w[2]; Start-Sleep -Milliseconds 700; $n = "pc-$($t[0])-$($w[0])"
        Point ($o.Rt - 60) ($o.B - 45); Shot "$n-rest"; if ($t[0] -eq 'dark') { Dump "uia-$n" }
        $g = Headers; if ($g.Count) { $q = $g[-1].Current.BoundingRectangle; Note "$n groups: $($g.Count)"; Point ($q.X + 60) ($q.Y + 10); Shot "$n-group-hover" }
        if ($w[0] -in 'tiles', 'details') {
          $c = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ClassNameProperty), 'UIItem'
          $items = @((Root).FindAll('Descendants', $c)); if ($items.Count -gt 8) { $q = $items[8].Current.BoundingRectangle; Point ($q.X + 40) ($q.Y + 10); Shot "$n-drive-hover"; Click ($q.X + 40) ($q.Y + 10); Point ($o.Rt - 60) ($o.B - 45); Shot "$n-drive-selected"
            if ($t[0] -eq 'dark' -and $w[0] -eq 'tiles') { RightClick ($q.X + 40) ($q.Y + 10); SaveMenu 'pc-menu-drive'; Esc; Esc; Focus } }
          if ($g.Count) { $q = $g[0].Current.BoundingRectangle; Click ($q.X + 60) ($q.Y + 10); Point ($o.Rt - 60) ($o.B - 45); Shot "$n-group-selected"
            Focus; Keys '{LEFT}'; Shot "$n-group-left-key"; Note "$n after Left: $(Who)"; Keys '{RIGHT}'; Shot "$n-group-right-key"; Note "$n after Right: $(Who)" }
        } } }
    SetTheme 0; Focus; $v.CurrentViewMode = 6; Start-Sleep -Milliseconds 600; $o = Bounds; RightClick ($o.Rt - 60) ($o.B - 45); SaveMenu 'pc-menu-empty'; Esc; Esc
    Focus; Click ($o.L + 90) ($o.T + 43); Shot 'pc-tab-computer'; Dump 'uia-pc-computer'; Esc; Esc
  } finally { $v.CurrentViewMode = [int]$was[0]; $v.IconSize = [int]$was[1]; Start-Sleep -Milliseconds 500; Note "last: view $($v.CurrentViewMode) icon $($v.IconSize) sort $($v.SortColumns) group $($v.GroupBy)" }
}

# The test folder in each view, the View menu, and the steps of Ctrl and the
# wheel. This folder is only for tests, but its view comes back too.
function LayoutsPart {
  $win = $shell.Windows() | Where-Object { [IntPtr]$_.HWND -eq $script:h } | Select-Object -First 1
  $v = $win.Document; $view = [int]$v.CurrentViewMode; $icon = [int]$v.IconSize; Note "first: view $view icon $icon"
  $views = @(@('extra', 1, 256), @('large', 1, 96), @('medium', 1, 48), @('small', 2, 16), @('list', 3, 16), @('details', 4, 16), @('tiles', 6, 48), @('content', 8, 32))
  try {
    foreach ($t in @(@('dark', 0), @('light', 1))) {
      SetTheme $t[1]; Focus; $o = Bounds
      foreach ($w in $views) {
        $v.CurrentViewMode = $w[1]; $v.IconSize = $w[2]; Start-Sleep -Milliseconds 600; $n = "layout-$($t[0])-$($w[0])"
        Point ($o.Rt - 40) ($o.B - 45); Shot "$n-rest"; if ($t[0] -eq 'light') { continue }
        Dump "uia-$n"; $c = New-Object System.Windows.Automation.PropertyCondition ([System.Windows.Automation.AutomationElement]::ClassNameProperty), 'UIItem'
        $items = @((Root).FindAll('Descendants', $c)); if ($items.Count -gt 1) { $q = $items[1].Current.BoundingRectangle; Point ($q.X + 25) ($q.Y + 10); Shot "$n-hover"; Click ($q.X + 25) ($q.Y + 10); Point ($o.Rt - 40) ($o.B - 45); Shot "$n-selected" }
      } }
    SetTheme 0; Focus; $v.CurrentViewMode = 4; Start-Sleep -Milliseconds 500; $o = Bounds; $x = $o.Rt - 300; $y = $o.B - 200
    RightClick $x $y; $m = Menus | Select-Object -First 1
    if ($m) { $q = $m.Current.BoundingRectangle; Point ($q.X + 60) ($q.Y + 15); Start-Sleep -Milliseconds 900; ShotBox 'layout-menu-view' ($q.X - 260) ($q.Y - 10) 760 420 }; Esc; Esc; Esc
    foreach ($d in 120, -120) {
      Focus; Point $x $y; Guard; $all = @(); [W]::keybd_event(0x11, 0, 0, [IntPtr]::Zero)
      try { for ($i = 0; $i -lt 26; $i++) { [W]::mouse_event(0x800, 0, 0, [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$d), 0), [IntPtr]::Zero); Start-Sleep -Milliseconds 220; $all += "$($v.CurrentViewMode)/$($v.IconSize)" } }
      finally { [W]::keybd_event(0x11, 0, 2, [IntPtr]::Zero) }
      Note "wheel $d`: $($all -join ' ')" }
  } finally { $v.CurrentViewMode = $view; $v.IconSize = $icon; Start-Sleep -Milliseconds 500; Note "last: view $($v.CurrentViewMode) icon $($v.IconSize)" }
}

# The history list of the address bar: the pointer, the keys and the focus. It
# never chooses an entry, because that would change the history of the user. The
# notes have the length of a text and not the text.
function HistoryPart {
  $E = [System.Windows.Automation.AutomationElement]
  function State($t) {
    $f = $E::FocusedElement; $v = $null; $n = '-'; $sel = '-'
    if ($f.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$v)) { $n = $v.Current.Value.Length }
    try { $sel = (($f.GetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern).GetSelection() | ForEach-Object { $_.GetText(400) }) -join '').Length } catch {}
    $c = New-Object System.Windows.Automation.PropertyCondition ($E::ClassNameProperty), 'ComboLBox'
    $l = @($E::RootElement.FindAll('Children', $c)) + @((Root).FindAll('Descendants', $c)) | Where-Object { -not $_.Current.IsOffscreen } | Select-Object -First 1
    $box = 'closed'; if ($l) { $q = $l.Current.BoundingRectangle; $box = "open $($q.X - $o.L),$($q.Y - $o.T) $($q.Width)x$($q.Height)"
      $sp = $null; if ($l.TryGetCurrentPattern([System.Windows.Automation.SelectionPattern]::Pattern, [ref]$sp)) { $all = $l.FindAll('Children', [System.Windows.Automation.Condition]::TrueCondition); $k = @($sp.Current.GetSelection()); $i = -1; for ($j = 0; $j -lt $all.Count; $j++) { if ($k.Count -and $all[$j].Equals($k[0])) { $i = $j } }; $box += " rows $($all.Count) current $i" } }
    Note "$t`: $($f.Current.LocalizedControlType) [$($f.Current.ClassName)] text $n selected $sel, list $box" }
  function Snap($n) { ShotBox "history-$n" ($o.L + 60) ($cy - 20) 760 300 }
  function Down { [W]::mouse_event(2,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 350 }
  function Up { [W]::mouse_event(4,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 350 }
  function Open { Focus; Esc; Esc; Focus; Click $ax $cy; Point $ax $cy }
  $o = Bounds; Focus; Keys '{F4}'; $q = $E::FocusedElement.Current.BoundingRectangle; $cy = [int]($q.Y + $q.Height / 2); $ax = $o.L + 766; State 'F4'; Snap 'f4'
  Keys '{F4}'; State 'F4 again'; Esc; State 'then Esc'; Esc; State 'then Esc 2'
  Focus; Point ($o.L + 600) ($o.B - 60); Snap 'rest'; Point $ax $cy; Snap 'hover'
  if ([W]::RootAt($ax, $cy) -ne $script:h) { throw 'Not on the test window.' }
  Guard; Down; State 'button down'; Snap 'down'; Up; State 'button up'; Snap 'open'
  Point ($o.L + 300) ($cy + 60); Snap 'item-hover'; State 'pointer on row 3'
  Point ($o.L + 300) ($cy + 92); State 'pointer on row 5'; Point ($o.L + 300) ($o.B - 60); State 'pointer outside'; Snap 'pointer-outside'
  [void][W]::SetCursorPos(($o.L + 300), ($cy + 60)); Start-Sleep -Milliseconds 300; [W]::mouse_event(0x800,0,0,[BitConverter]::ToUInt32([BitConverter]::GetBytes([int]-120),0),[IntPtr]::Zero); Start-Sleep -Milliseconds 400; State 'one notch down'; Snap 'wheel'
  Point $ax $cy; Down; Up; State 'click on the arrow again'; Snap 'closed-by-arrow'
  Open; State 'opened again'; foreach ($k in 'DOWN', 'DOWN', 'UP', 'UP', 'UP', 'PGDN', 'END', 'HOME') { Keys "{$k}"; State $k; if ($k -in 'DOWN', 'END') { Snap "key-$k" } }
  Keys '{ESC}'; State 'Esc after keys'; Snap 'esc'; Keys '{ESC}'; State 'Esc 2'
  Open; Keys '{TAB}'; State 'Tab when open'; Snap 'tab'
  Open; Keys '%{UP}'; State 'Alt+Up when open'
  Focus; Esc; Esc; Focus; Keys '%d'; State 'Alt+D'; Keys '%{DOWN}'; State 'Alt+D, Alt+Down'; Esc; Keys '{DOWN}'; State 'Alt+D, Down'; Esc; Esc
  Open; Keys 'a'; State 'a letter when open'; Snap 'letter'; Esc; Esc
  Open; Click ($o.L + 800) ($o.B - 60); State 'click in the files'; Snap 'click-outside'
}

function ViewsPart {
  # Does Windows remember the view of the search results? Content is put back.
  SetTheme 0; Focus; $o = Bounds
  function Find($name) { Focus; Keys '^e'; Keys 'needle'; Start-Sleep -Milliseconds 2500; Shot $name }
  function EndFind { Focus; Keys '^e'; Keys '^a'; Keys '{DEL}'; Keys '{ESC}'; Start-Sleep -Milliseconds 600 }
  # The buttons in the status bar give Details and Large icons. The View tab
  # gives the others. With a hidden ribbon, the tab opens above the files.
  function Press($x, $y, $name) { Focus; Point ($o.L + $x) ($o.T + $y); Guard; [W]::mouse_event(2,0,0,0,[IntPtr]::Zero); [W]::mouse_event(4,0,0,0,[IntPtr]::Zero); Start-Sleep -Milliseconds 900; if ($name) { Shot $name } }
  Find 'results-1-first'; Press 1047 620 'results-2-details'; EndFind
  Find 'results-3-again'; Press 1070 620 'results-4-large-icons'
  Press 200 43 'results-5-view-tab'; Press 366 112 'results-6-content'; EndFind
  Find 'results-7-again'; EndFind; Shot 'results-8-folder'
}

# Drags of files. Most end with Esc. The few real drops stay in the test tree,
# and Ctrl+Z puts each one back. Run it with an own tree: -Tree D:\winlike-ref\dragtree
function DragPart {
  if ($Tree -notmatch 'dragtree$') { throw 'Use an own tree for this part: -Tree D:\winlike-ref\dragtree' }
  Add-Type @'
using System; using System.Runtime.InteropServices;
public static class D {
  public struct C { public int Size, Flags; public IntPtr Cursor; public int X, Y; }
  [DllImport("user32.dll")] static extern bool GetCursorInfo(ref C c);
  [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
  public static C Now() { C c = new C(); c.Size = Marshal.SizeOf(typeof(C)); GetCursorInfo(ref c); return c; }
}
'@
  Note "drag starts after $([D]::GetSystemMetrics(68)) x $([D]::GetSystemMetrics(69)) px"
  SetTheme 0; Focus; $o = Bounds
  $E = [System.Windows.Automation.AutomationElement]; $down = @{}; $script:up = 0
  function Key($k, [bool]$on) { if ($on) { [W]::keybd_event($k, 0, 0, [IntPtr]::Zero); $down[$k] = 1 } else { [W]::keybd_event($k, 0, 2, [IntPtr]::Zero); $down.Remove($k) }; Start-Sleep -Milliseconds 120 }
  function Middle($name, $type) {
    $c = New-Object System.Windows.Automation.AndCondition (New-Object System.Windows.Automation.PropertyCondition ($E::NameProperty), $name), (New-Object System.Windows.Automation.PropertyCondition ($E::ControlTypeProperty), ([System.Windows.Automation.ControlType]::$type))
    $f = @((Root).FindAll('Descendants', $c)) | Where-Object { -not $_.Current.IsOffscreen } | Select-Object -First 1
    if (-not $f) { throw "There is no $type '$name'." }
    $q = $f.Current.BoundingRectangle
    # The icon and the name start a drag. The empty part of a row starts a box.
    @([int]($q.X + $(if ($type -eq 'ListItem') { 30 } else { 60 })), [int]($q.Y + $q.Height / 2)) }
  function Row($name) { Middle $name 'ListItem' }
  # The pointer is not a part of a screen copy, so draw it.
  function Snap($name, $w = 420, $t = 200) {
    $c = [D]::Now(); $x = $c.X - 160; $y = $c.Y - 110
    $b = New-Object System.Drawing.Bitmap $w, $t; $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($x, $y, 0, 0, $b.Size)
    if ($c.Cursor -ne [IntPtr]::Zero) { $k = New-Object System.Windows.Forms.Cursor $c.Cursor; $k.Draw($g, (New-Object System.Drawing.Rectangle (160 - $k.HotSpot.X), (110 - $k.HotSpot.Y), $k.Size.Width, $k.Size.Height)) }
    $g.Dispose(); $b.Save("$Out\drag-$name.png"); $b.Dispose(); Note "$name`: pointer $($c.Cursor)" }
  function Take($at, [bool]$right) { Guard; Point $at[0] $at[1]; if ([W]::RootAt($at[0], $at[1]) -ne $script:h) { throw 'Not on the test window.' }
    $script:up = $(if ($right) { 16 } else { 4 }); [W]::mouse_event($script:up / 2, 0, 0, 0, [IntPtr]::Zero); Start-Sleep -Milliseconds 150
    foreach ($i in 1..6) { [void][W]::SetCursorPos($at[0] + 3 * $i, $at[1] + 2 * $i); Start-Sleep -Milliseconds 30 } }
  function To($at) { if ([W]::RootAt($at[0], $at[1]) -ne $script:h) { throw 'Not on the test window.' }
    [void][W]::SetCursorPos($at[0] - 3, $at[1]); Start-Sleep -Milliseconds 60; [void][W]::SetCursorPos($at[0], $at[1]); Start-Sleep -Milliseconds 450 }
  # Release only the button that is down: a release of the right one opens a menu.
  function Release { if ($script:up) { [W]::mouse_event($script:up, 0, 0, 0, [IntPtr]::Zero); $script:up = 0 }; Start-Sleep -Milliseconds 900 }
  function Cancel { Esc; Release; Start-Sleep -Milliseconds 300
    # The picture of a drag stays for a moment, and a row shows a tip that covers the next one.
    [void][W]::SetCursorPos($o.L + 800, $o.B - 90); Start-Sleep -Milliseconds 500
    for ($i = 0; $i -lt 15 -and [W]::RootAt([D]::Now().X, [D]::Now().Y) -ne $script:h; $i++) { Start-Sleep -Milliseconds 200 } }
  function Has($t) { Note "$t`: $((Get-ChildItem "$Tree\Alpha" -Recurse -File | ForEach-Object { $_.FullName.Substring("$Tree\Alpha\".Length) } | Sort-Object) -join ', ')" }
  try {
    Point ($o.L + 110) ($o.T + 400); Guard; [W]::mouse_event(0x800, 0, 0, 6000, [IntPtr]::Zero); Start-Sleep -Milliseconds 600
    $file = Row 'notes.txt'; $folder = Row 'Beta'; $empty = @(($o.L + 800), ($o.B - 90))
    Take $file; To $folder; Snap 'folder'
    foreach ($m in @(@('ctrl', 0x11), @('shift', 0x10), @('alt', 0x12))) { Key $m[1] $true; To $folder; Snap "folder-$($m[0])"; Key $m[1] $false }
    Key 0x11 $true; Key 0x10 $true; To $folder; Snap 'folder-ctrl-shift'; Key 0x10 $false; Key 0x11 $false
    To $empty; Snap 'empty'; Key 0x11 $true; To $empty; Snap 'empty-ctrl'; Key 0x11 $false
    To (Row 'data.csv'); Snap 'on-file'; To $file; Snap 'on-itself'
    # Explorer gives no names for the rows of the navigation pane. The first is 118 px down, and each has 24 px.
    foreach ($i in 0..15) { To @(($o.L + 80), ($o.T + 118 + 24 * $i)); Snap ('nav-{0:00}' -f $i) }
    To @(($o.L + 500), ($o.T + 72)); Snap 'address'; To @(($o.L + 900), ($o.T + 72)); Snap 'search-box'
    Cancel; Has 'after Esc'
    Focus; Take $folder; To (Row 'Gamma'); Snap 'a-folder'; To $folder; Snap 'folder-on-itself'; Cancel
    Focus; Click (Row 'Delta')[0] (Row 'Delta')[1]; Keys '^a'; Take $file; To $empty; Snap 'all'; Cancel
    Focus; Click $empty[0] $empty[1]; Take $file $true; To $folder; Snap 'right'; Release; SaveMenu 'drag-menu-folder'; Esc; Esc
    Focus; Take $file $true; To $empty; Release; SaveMenu 'drag-menu-same'; Esc; Esc; Has 'after the menus'
    Focus; Take $file; To $empty; Release; Has 'drop on the same folder'
    Focus; Take $file; To $folder; Release; Has 'drop on Beta'; Shot 'drag-after-move'; Focus; Keys '^z'; Start-Sleep -Milliseconds 700; Has 'after Ctrl+Z'
    Focus; $file = Row 'notes.txt'; Take $file; Key 0x11 $true; To $empty; Release; Key 0x11 $false; Has 'Ctrl drop on the same folder'; Shot 'drag-after-copy'
  } finally { foreach ($k in @($down.Keys)) { [W]::keybd_event($k, 0, 2, [IntPtr]::Zero) }; Cancel }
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

  if ($Part -eq 'menus') { RibbonPart } elseif ($Part -eq 'search') { SearchPart } elseif ($Part -eq 'keys') { KeysPart } elseif ($Part -eq 'feel') { FeelPart } elseif ($Part -eq 'parity') { ParityPart } elseif ($Part -eq 'views') { ViewsPart } elseif ($Part -eq 'fade') { FadePart } elseif ($Part -eq 'large') { LargePart } elseif ($Part -eq 'quick') { QuickPart } elseif ($Part -eq 'thispc') { ThisPcPart } elseif ($Part -eq 'layouts') { LayoutsPart } elseif ($Part -eq 'history') { HistoryPart } elseif ($Part -eq 'drag') { DragPart }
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
