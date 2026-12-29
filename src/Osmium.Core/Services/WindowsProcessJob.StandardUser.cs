using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace Osmium.Core.Services;

internal static partial class WindowsProcessJob
{
    [StructLayout(LayoutKind.Sequential)]
    private struct SidAndAttributes
    {
        internal nint Sid;
        internal uint Attributes;
    }

    private static SafeAccessTokenHandle? StandardUserToken()
    {
        using var current = WindowsIdentity.GetCurrent(TokenAccessLevels.Query | TokenAccessLevels.Duplicate);
        if (current.IsSystem || current.IsAnonymous || current.User == null) throw new UnauthorizedAccessException();
        if (!new WindowsPrincipal(current).IsInRole(WindowsBuiltInRole.Administrator)) return null;
        using var own = WindowsIdentity.GetCurrent(TokenAccessLevels.Query | TokenAccessLevels.Duplicate |
            TokenAccessLevels.AdjustDefault | TokenAccessLevels.AssignPrimary);
        var admins = new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null);
        var medium = new SecurityIdentifier("S-1-16-8192");
        var sid = Marshal.AllocHGlobal(Math.Max(admins.BinaryLength, medium.BinaryLength));
        try
        {
            SidAndAttributes Value(SecurityIdentifier value, uint attributes)
            {
                var bytes = new byte[value.BinaryLength];
                value.GetBinaryForm(bytes, 0);
                Marshal.Copy(bytes, 0, sid, bytes.Length);
                return new SidAndAttributes { Sid = sid, Attributes = attributes };
            }
            var deny = Value(admins, 0);
            if (!CreateRestrictedToken(own.AccessToken, 1, 1, ref deny, 0, 0, 0, 0, out var reduced))
                throw new Win32Exception();
            try
            {
                var label = Value(medium, 0x20);
                if (!SetTokenInformation(reduced, 25, ref label, Marshal.SizeOf<SidAndAttributes>() + medium.BinaryLength))
                    throw new Win32Exception();
                using var check = new WindowsIdentity(reduced.DangerousGetHandle());
                if (check.User != current.User || new WindowsPrincipal(check).IsInRole(WindowsBuiltInRole.Administrator))
                    throw new UnauthorizedAccessException();
                return reduced;
            }
            catch
            {
                reduced.Dispose();
                throw;
            }
        }
        finally { Marshal.FreeHGlobal(sid); }
    }

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool CreateRestrictedToken(SafeAccessTokenHandle token, int flags, int denied,
        ref SidAndAttributes disabled, int deleted, nint privileges, int restricted, nint groups, out SafeAccessTokenHandle result);
    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool SetTokenInformation(SafeAccessTokenHandle token, int type, ref SidAndAttributes value, int length);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
    private static extern bool CreateProcessAsUserW(SafeAccessTokenHandle token, string executable, StringBuilder arguments,
        nint processAttributes, nint threadAttributes, bool inherit, uint flags, nint environment, string? directory,
        ref StartupInfoEx startup, out ProcessInfo process);
}
