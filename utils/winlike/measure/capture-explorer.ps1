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
# Do not use the mouse or the keyboard while it runs. Before each key or click,
# the script checks that its own Explorer window has the focus, and that a click
# is on that window. If not, it stops.
param([string]$Out = 'D:\winlike-ref\out', [string]$Tree = 'D:\winlike-ref\tree')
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

try {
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

  foreach ($t in @(@('dark', 0), @('light', 1))) {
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
  }
}
catch { Note "STOPPED: $_ (line $($_.InvocationInfo.ScriptLineNumber))" }
finally {
  if ($script:h -ne [IntPtr]::Zero) { [void][W]::PostMessage($script:h, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) }
  SetTheme $firstTheme
  [void][W]::SetCursorPos($firstPos.X, $firstPos.Y)
  $notes | Set-Content -Encoding UTF8 "$Out\notes.txt"
  Write-Output "theme now: $((Get-ItemProperty $key).AppsUseLightTheme) (was $firstTheme)"
}
