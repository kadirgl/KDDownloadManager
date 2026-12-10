using System.Runtime.InteropServices;
using System.Text;

namespace KDDownloadManager;

/// <summary>
/// The program on the other end of a bridge connection (macOS: PeerApp). The brand the extension reports
/// (navigator.userAgentData) doesn't tell every browser apart: Vivaldi presents itself as Chrome by default and Chrome
/// Beta reports the same name as Chrome. The request comes from the browser's own process (its network service runs as
/// the browser's exe), found from Windows' TCP table.
/// </summary>
public static class PeerProcess
{
    const int AF_INET = 2;
    const int TCP_TABLE_OWNER_PID_CONNECTIONS = 4;
    const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;

    [DllImport("iphlpapi.dll")]
    static extern uint GetExtendedTcpTable(IntPtr table, ref int size, bool sort, int family, int tableClass, uint reserved);

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(uint access, bool inherit, int processId);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool QueryFullProcessImageName(IntPtr process, int flags, StringBuilder name, ref int size);

    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);

    /// <summary>The process whose IPv4 TCP connection has local port <paramref name="clientPort"/> and remote port
    /// <paramref name="serverPort"/> (the bridge listens on 127.0.0.1 only).</summary>
    public static int? Pid(int clientPort, int serverPort)
    {
        if (!OperatingSystem.IsWindows()) return null;
        var size = 0;
        GetExtendedTcpTable(IntPtr.Zero, ref size, false, AF_INET, TCP_TABLE_OWNER_PID_CONNECTIONS, 0);
        for (var attempt = 0; attempt < 3 && size > 0; attempt++)
        {
            size += 4096; // connections may open between the two calls
            var table = Marshal.AllocHGlobal(size);
            try
            {
                if (GetExtendedTcpTable(table, ref size, false, AF_INET, TCP_TABLE_OWNER_PID_CONNECTIONS, 0) != 0) continue;
                var count = Marshal.ReadInt32(table);
                var me = Environment.ProcessId;
                // MIB_TCPROW_OWNER_PID: state, local address, local port, remote address, remote port, owning pid.
                const int RowSize = 24;
                for (var i = 0; i < count; i++)
                {
                    var row = table + 4 + i * RowSize;
                    var pid = Marshal.ReadInt32(row, 20);
                    if (pid != me && Port(Marshal.ReadInt32(row, 8)) == clientPort && Port(Marshal.ReadInt32(row, 16)) == serverPort) return pid;
                }
                return null;
            }
            finally { Marshal.FreeHGlobal(table); }
        }
        return null;
    }

    /// <summary>Ports are kept in network byte order in the low 16 bits.</summary>
    internal static int Port(int value) => ((value & 0xFF) << 8) | ((value >> 8) & 0xFF);

    /// <summary>The process's executable; works for other architectures too (x64 Chrome on Windows on Arm).</summary>
    public static string? ExePath(int pid)
    {
        if (!OperatingSystem.IsWindows()) return null;
        var handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
        if (handle == IntPtr.Zero) return null;
        try
        {
            var size = 1024;
            var name = new StringBuilder(size);
            return QueryFullProcessImageName(handle, 0, name, ref size) ? name.ToString() : null;
        }
        finally { CloseHandle(handle); }
    }
}
