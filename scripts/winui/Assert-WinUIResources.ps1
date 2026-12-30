[CmdletBinding()]
param([Parameter(Mandatory)][string]$Directory)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class WinUIResourceInfo
{
    [StructLayout(LayoutKind.Sequential, Size = 256)]
    private struct FileMuiInfo
    {
        public uint Size;
        public uint Version;
        public uint FileType;
        public Guid Checksum;
        public Guid ServiceChecksum;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern bool GetFileMUIInfo(uint flags, string file, ref FileMuiInfo info, ref uint size);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern IntPtr LoadLibraryExW(string file, IntPtr reserved, uint flags);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool FreeLibrary(IntPtr module);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern int LoadStringW(IntPtr module, uint id, out IntPtr value, int length);

    public static void VerifyStringTable(string file)
    {
        const uint AsImageResource = 0x20, AsDataFileExclusive = 0x40;
        const uint TextContextMenuCut = 5034;
        var module = LoadLibraryExW(file, IntPtr.Zero, AsImageResource | AsDataFileExclusive);
        if (module == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
        try
        {
            IntPtr value;
            if (LoadStringW(module, TextContextMenuCut, out value, 0) == 0)
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Could not resolve WinUI MUI strings for " + file);
        }
        finally
        {
            FreeLibrary(module);
        }
    }

    public static Guid ReadChecksum(string file, uint expectedType)
    {
        const uint QueryType = 1, QueryChecksum = 2;
        uint size = (uint)Marshal.SizeOf(typeof(FileMuiInfo));
        var info = new FileMuiInfo { Size = size, Version = 1 };
        if (!GetFileMUIInfo(QueryType | QueryChecksum, file, ref info, ref size))
            throw new Win32Exception(Marshal.GetLastWin32Error(), "Could not read MUI metadata from " + file);
        if (info.FileType != expectedType || info.Checksum == Guid.Empty)
            throw new InvalidOperationException("Invalid WinUI resource metadata in " + file);
        return info.Checksum;
    }
}
'@

$root = (Resolve-Path -LiteralPath $Directory).ProviderPath
$module = 'Microsoft.ui.xaml.dll'
$runtime = Join-Path $root $module
$main = [WinUIResourceInfo]::ReadChecksum($runtime, 2)
foreach ($language in 'en-US', 'zh-CN') {
    $path = Join-Path $root "$language\$module.mui"
    if ([WinUIResourceInfo]::ReadChecksum($path, 4) -ne $main) {
        throw "WinUI resource mismatch between $module and $path"
    }
}
[WinUIResourceInfo]::VerifyStringTable($runtime)
Write-Output "WinUI MUI identities and string lookup verified for $module (en-US, zh-CN)"
