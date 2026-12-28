using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

// Scan only IDs at idle. No elevation or WMI trace subscription is needed.
public sealed class GameProcessSnapshot
{
    [DllImport("psapi.dll", SetLastError = true)]
    private static extern bool EnumProcesses([Out] int[] ids, int bytes, out int used);

    private int[] buffer = new int[1024];
    private HashSet<int> previous = new HashSet<int>();
    private HashSet<int> current = new HashSet<int>();

    public List<int> Poll()
    {
        int used;
        while (true)
        {
            int capacity = buffer.Length * sizeof(int);
            if (!EnumProcesses(buffer, capacity, out used)) throw new Win32Exception();
            if (used < capacity) break;
            buffer = new int[buffer.Length * 2];
        }

        var started = new List<int>();
        current.Clear();
        for (int i = 0; i < used / sizeof(int); ++i)
        {
            int id = buffer[i];
            current.Add(id);
            if (!previous.Contains(id)) started.Add(id);
        }
        // Forget exited processes so a later game can reuse the PID.
        var temp = previous;
        previous = current;
        current = temp;
        return started;
    }

    // Only needed if a matching game may have inherited a temporary pin.
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Entry
    {
        public uint Size, Usage;
        public int Id;
        public IntPtr Heap;
        public uint Module, Threads;
        public int Parent, Priority;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        public string Image;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern SafeFileHandle CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool Process32First(SafeFileHandle handle, ref Entry entry);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool Process32Next(SafeFileHandle handle, ref Entry entry);

    public static int ParentOf(int id)
    {
        using (var snapshot = CreateToolhelp32Snapshot(2 /* TH32CS_SNAPPROCESS */, 0))
        {
            if (snapshot.IsInvalid) throw new Win32Exception();
            var entry = new Entry { Size = (uint)Marshal.SizeOf(typeof(Entry)) };
            if (!Process32First(snapshot, ref entry)) throw new Win32Exception();
            do
            {
                if (entry.Id == id) return entry.Parent;
            }
            while (Process32Next(snapshot, ref entry));
            return -1;
        }
    }
}
