using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace Osmium.Core.Services;

internal static partial class WindowsProcessJob
{
    private const uint ExtendedStartupInfo = 0x00080000;
    private const uint CreateSuspended = 0x00000004;
    private const uint KillOnJobClose = 0x00002000;
    private const int BasicProcessIdList = 3;
    private const int ExtendedLimitInformation = 9;

    internal static unsafe SafeFileHandle Start(string executable, StringBuilder command, string? directory,
        nint attributes = 0, bool standardUser = false, string? environment = null)
    {
        var childJob = CreateJobObjectW(0, null);
        try
        {
            if (childJob.IsInvalid) throw new Win32Exception();
            var limit = new JobLimits { Basic = new JobBasicLimits { Flags = KillOnJobClose } };
            if (!SetInformationJobObject(childJob, ExtendedLimitInformation, ref limit, (uint)Marshal.SizeOf<JobLimits>()))
                throw new Win32Exception();
            uint flags = CreateSuspended;
            var startup = new StartupInfoEx { Attributes = attributes };
            if (attributes == 0)
            {
                startup.Size = (uint)Marshal.OffsetOf<StartupInfoEx>(nameof(StartupInfoEx.Attributes));
            }
            else
            {
                startup.Size = (uint)Marshal.SizeOf<StartupInfoEx>();
                flags |= ExtendedStartupInfo;
            }
            using var restricted = standardUser ? StandardUserToken() : null;
            ProcessInfo child;
            if (environment != null) flags |= 0x00000400;
            bool created;
            fixed (char* block = environment)
            {
                created = restricted == null
                    ? CreateProcessW(executable, command, 0, 0, false, flags, (nint)block, directory, ref startup, out child)
                    : CreateProcessAsUserW(restricted, executable, command, 0, 0, false, flags, (nint)block, directory, ref startup, out child);
            }
            if (!created) throw new Win32Exception();
            using var process = new SafeFileHandle(child.Process, ownsHandle: true);
            using var thread = new SafeFileHandle(child.Thread, ownsHandle: true);
            if (!AssignProcessToJobObject(childJob, process) || ResumeThread(thread) == uint.MaxValue)
            {
                int error = Marshal.GetLastWin32Error();
                TerminateProcess(process, 1);
                throw new Win32Exception(error);
            }
            return childJob;
        }
        catch
        {
            childJob.Dispose();
            throw;
        }
    }

    internal static HashSet<int> ProcessIds(SafeFileHandle job)
    {
        const int moreData = 234;
        for (int capacity = 32; capacity <= 65536; capacity *= 2)
        {
            var buffer = new byte[8 + capacity * IntPtr.Size];
            if (!QueryInformationJobObject(job, BasicProcessIdList, buffer, (uint)buffer.Length, out _))
            {
                int error = Marshal.GetLastWin32Error();
                if (error == moreData) continue;
                throw new Win32Exception(error);
            }

            int count = BitConverter.ToInt32(buffer, 4);
            if (count < BitConverter.ToInt32(buffer)) continue;
            var pids = new HashSet<int>();
            var ids = MemoryMarshal.Cast<byte, nint>(buffer.AsSpan(8));
            for (int i = 0; i < count; i++) pids.Add(checked((int)ids[i]));
            return pids;
        }
        throw new Win32Exception(moreData);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct StartupInfoEx
    {
        internal uint Size;
        internal nint Reserved, Desktop, Title;
        internal uint X, Y, Width, Height, CharactersX, CharactersY, Fill, Flags;
        internal ushort Show, ReservedLength;
        internal nint Reserved2, Input, Output, Error, Attributes;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProcessInfo
    {
        internal nint Process, Thread;
        internal uint ProcessId, ThreadId;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct JobBasicLimits
    {
        internal long ProcessTime, JobTime;
        internal uint Flags;
        internal nuint MinimumWorkingSet, MaximumWorkingSet;
        internal uint ActiveProcessLimit;
        internal nuint Affinity;
        internal uint Priority, SchedulingClass;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct JobLimits
    {
        internal JobBasicLimits Basic;
        internal ulong ReadOperations, WriteOperations, OtherOperations, ReadBytes, WriteBytes, OtherBytes;
        internal nuint ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool QueryInformationJobObject(SafeFileHandle job, int informationClass,
        [Out] byte[] buffer, uint size, out uint length);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
    private static extern bool CreateProcessW(string executable, StringBuilder arguments, nint processAttributes,
        nint threadAttributes, bool inherit, uint flags, nint environment, string? directory,
        ref StartupInfoEx startup, out ProcessInfo process);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true, ExactSpelling = true)]
    private static extern SafeFileHandle CreateJobObjectW(nint security, string? name);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetInformationJobObject(SafeFileHandle job, int informationClass, ref JobLimits limits, uint size);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool AssignProcessToJobObject(SafeFileHandle job, SafeFileHandle process);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint ResumeThread(SafeFileHandle thread);
    [DllImport("kernel32.dll")]
    private static extern bool TerminateProcess(SafeFileHandle process, uint code);
}
