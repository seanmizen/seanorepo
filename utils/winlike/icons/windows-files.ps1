# windows-files.ps1: makes a folder with the Windows files that the set "windows" needs.
#
# Where: on a Windows 10 computer, in PowerShell, as your normal user. It opens no
#        window and changes nothing in Windows. It only writes into the folder OUT.
# When:  if your Linux cannot read the Windows disk, or if you want the pictures of
#        file types and programs that only Windows can give (Word, Photos, Settings).
# Then:  copy OUT to Linux, and run: windows-pictures.py OUT
#
# The files belong to Microsoft. They are for you only. Never publish them, and never
# put them in a git repository.
#
# Usage: powershell -ExecutionPolicy Bypass -File windows-files.ps1 -Out FOLDER
param([Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
$Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
for ($d = $Out; $d; $d = Split-Path $d) {
    if (Test-Path (Join-Path $d '.git')) { throw "OUT is in a git repository. Choose a different folder." }
}

# 1. The files with the icons, from the names in the list of the set.
$list = Get-Content (Join-Path $PSScriptRoot 'sets\windows\list.toml') -Encoding UTF8
$sources = $list | Where-Object { $_ -notmatch '^\s*#' } | ForEach-Object { [regex]::Matches($_, '"([^"]+)"') } |
    ForEach-Object { $_.Groups[1].Value -split ' or ' } | Where-Object { $_ -match '^[\w.]+,' } | Sort-Object -Unique
$files = $sources | Where-Object { $_ -notmatch '^(ext|item),' } | ForEach-Object { $_.Split(',')[0] } | Sort-Object -Unique
foreach ($f in $files) {
    $places = "SystemResources\$f.mun", "System32\$f", "Fonts\$f", "Resources\Themes\aero\$f", $f
    # Both the .mun file and the file itself: the icons are in one of them.
    foreach ($p in $places | Where-Object { Test-Path (Join-Path $env:WINDIR $_) }) {
        $to = Join-Path $Out $p
        New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
        Copy-Item (Join-Path $env:WINDIR $p) $to -Force
    }
}

# 2. What Windows shows for a file type or a program, at each size.
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.Drawing; using System.Drawing.Imaging; using System.Runtime.InteropServices;
public static class ShellPicture {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Info { public IntPtr icon; public int index; public uint attributes;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string name; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string type; }
  [StructLayout(LayoutKind.Sequential)] struct Section { public int type, width, height, stride; public short planes, bits; public IntPtr data;
    public int size, w, h; public short p, b; public int compression, image, x, y, used, important, m1, m2, m3; public IntPtr section; public int offset; }
  [StructLayout(LayoutKind.Sequential)] struct Extent { public int w, h; }
  [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IFactory { [PreserveSig] int GetImage(Extent size, int flags, out IntPtr bitmap); }
  [ComImport, Guid("46EB5926-582E-4017-9FDF-E8998DAA0950"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  interface IImageList { [PreserveSig] int Add(IntPtr a, IntPtr b, ref int i); [PreserveSig] int ReplaceIcon(int i, IntPtr h, ref int o);
    [PreserveSig] int SetOverlayImage(int a, int b); [PreserveSig] int Replace(int i, IntPtr a, IntPtr b); [PreserveSig] int AddMasked(IntPtr a, int c, ref int i);
    [PreserveSig] int Draw(IntPtr p); [PreserveSig] int Remove(int i); [PreserveSig] int GetIcon(int i, int flags, out IntPtr icon); }
  [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SHGetFileInfoW(string path, uint attributes, ref Info info, uint size, uint flags);
  [DllImport("shell32.dll")] static extern int SHGetImageList(int list, ref Guid id, out IImageList images);
  [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
  static extern void SHCreateItemFromParsingName(string path, IntPtr context, ref Guid id, [MarshalAs(UnmanagedType.Interface)] out IFactory item);
  [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr icon);
  [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
  [DllImport("gdi32.dll")] static extern int GetObject(IntPtr o, int size, ref Section s);

  // list: 1 is 16 px, 0 is 32 px, 2 is 48 px, 4 is 256 px. The file does not have to exist.
  public static void OfType(string extension, int list, string to) {
    var info = new Info(); Guid id = typeof(IImageList).GUID; IImageList images; IntPtr icon;
    if (SHGetFileInfoW("sample." + extension, 0x80, ref info, (uint)Marshal.SizeOf(info), 0x4010) == IntPtr.Zero) return;
    if (SHGetImageList(list, ref id, out images) != 0 || images.GetIcon(info.index, 1, out icon) != 0) return;
    using (Icon i = Icon.FromHandle(icon)) using (Bitmap b = i.ToBitmap()) b.Save(to, ImageFormat.Png);
    DestroyIcon(icon);
  }
  public static void OfProgram(string path, int size, string to) {
    Guid id = typeof(IFactory).GUID; IFactory item; IntPtr h; SHCreateItemFromParsingName(path, IntPtr.Zero, ref id, out item);
    if (item.GetImage(new Extent { w = size, h = size }, 4, out h) != 0) return; // 4: the icon, never a thumbnail
    var s = new Section(); GetObject(h, Marshal.SizeOf(s), ref s);
    using (var b = new Bitmap(s.width, s.height, PixelFormat.Format32bppPArgb)) {
      var to_ = b.LockBits(new Rectangle(0, 0, s.width, s.height), ImageLockMode.WriteOnly, b.PixelFormat); var row = new byte[s.width * 4];
      for (int y = 0; y < s.height; y++) { int from = s.h > 0 ? s.height - 1 - y : y;
        Marshal.Copy(IntPtr.Add(s.data, from * s.stride), row, 0, row.Length); Marshal.Copy(row, 0, IntPtr.Add(to_.Scan0, y * to_.Stride), row.Length); }
      b.UnlockBits(to_); b.Save(to, ImageFormat.Png);
    }
    DeleteObject(h);
  }
}
'@
$programs = @{ # the name in the list, and a part of the name that Windows gives the program
    calc = 'Microsoft.WindowsCalculator_*'; calendar = 'microsoft.windowscommunicationsapps_*calendar'; edge = 'MSEdge'
    feedback = 'Microsoft.WindowsFeedbackHub_*'; mail = 'microsoft.windowscommunicationsapps_*mail'
    settings = 'windows.immersivecontrolpanel_*'; snip = 'Microsoft.ScreenSketch_*'; store = 'Microsoft.WindowsStore_*'
    terminal = 'Microsoft.WindowsTerminal_*'
}
New-Item -ItemType Directory -Force "$Out\ext", "$Out\item" | Out-Null
$lists = @{ 16 = 1; 32 = 0; 48 = 2; 256 = 4 }
$apps = (New-Object -ComObject Shell.Application).NameSpace('shell:AppsFolder').Items()
foreach ($s in $sources | Where-Object { $_ -match '^(ext|item),' }) {
    $kind, $name = $s.Split(',')
    if ($kind -eq 'ext') {
        foreach ($size in $lists.Keys) { [ShellPicture]::OfType($name, $lists[$size], "$Out\ext\$name-$size.png") }
        continue
    }
    $app = $apps | Where-Object { $_.Path -like $programs[$name] } | Select-Object -First 1
    if (-not $app) { "This Windows does not have the program: $name"; continue }
    foreach ($size in $lists.Keys) { [ShellPicture]::OfProgram("shell:AppsFolder\$($app.Path)", $size, "$Out\item\$name-$size.png") }
}
"Done: $Out. Copy it to Linux, and run: windows-pictures.py FOLDER"
