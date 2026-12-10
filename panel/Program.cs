using System;
using System.Diagnostics;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace LianCursorPanel
{
    internal static class Program
    {
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool ShowWindowAsync(IntPtr hwnd, int mode);
        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hwnd);

        [STAThread]
        private static void Main()
        {
            bool first;
            string executable = Path.GetFullPath(Application.ExecutablePath);
            string key;
            using (var hash = SHA256.Create())
                key = BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(executable.ToUpperInvariant()))).Replace("-", "");
            using (var instance = new Mutex(true, @"Local\LIAN-MOUSE." + key, out first))
            {
                if (!first)
                {
                    using (var current = Process.GetCurrentProcess())
                        foreach (var process in Process.GetProcessesByName(current.ProcessName))
                        using (process)
                        {
                            if (process.Id == current.Id || process.SessionId != current.SessionId) continue;
                            try
                            {
                                if (!String.Equals(process.MainModule.FileName, executable, StringComparison.OrdinalIgnoreCase)) continue;
                            }
                            catch (Win32Exception) { continue; }
                            catch (InvalidOperationException) { continue; }
                            IntPtr hwnd = process.MainWindowHandle;
                            if (hwnd == IntPtr.Zero) continue;
                            if (IsIconic(hwnd)) ShowWindowAsync(hwnd, 9);
                            SetForegroundWindow(hwnd);
                            break;
                        }
                    return;
                }
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new PanelWindow());
            }
        }
    }
}
