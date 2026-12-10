using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace LianCursorPanel
{
    internal sealed class ThemeState
    {
        internal readonly bool Enabled;
        internal readonly int Size;
        internal readonly int EffectiveSize;
        internal ThemeState(bool enabled, int size, int effectiveSize) { Enabled = enabled; Size = size; EffectiveSize = effectiveSize; }
    }

    internal sealed class Backend
    {
        internal static readonly int[] Sizes = { 32, 40, 48, 56, 64, 72, 80, 88, 96, 104, 112, 120, 128 };
        private readonly string directory = AppDomain.CurrentDomain.BaseDirectory;

        internal ThemeState Read() { return ParseState(Run("GetState", null)); }

        private static ThemeState ParseState(string stdout)
        {
            var map = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(stdout);
            if (map == null || !map.ContainsKey("Enabled") || !(map["Enabled"] is bool) ||
                !map.ContainsKey("Size") || !map.ContainsKey("AvailableSizes"))
                throw new InvalidDataException("管理脚本返回的状态信息不完整。");
            int size = Convert.ToInt32(map["Size"], CultureInfo.InvariantCulture);
            var available = map["AvailableSizes"] as System.Collections.IEnumerable;
            if (available == null || !Sizes.SequenceEqual(available.Cast<object>().Select(Convert.ToInt32).OrderBy(n => n)) ||
                size <= 0)
                throw new InvalidDataException("管理脚本返回的尺寸与面板不匹配。");
            int effective = map.ContainsKey("EffectiveSize") ? Convert.ToInt32(map["EffectiveSize"], CultureInfo.InvariantCulture) : size;
            return new ThemeState((bool)map["Enabled"], size, effective > 0 ? effective : size);
        }

        internal ThemeState Apply(string action, int size)
        {
            return ParseState(Run(action, action == "Restore" ? (int?)null : size));
        }

        private static string Decode(MemoryStream stream)
        {
            byte[] bytes = stream.ToArray();
            string value;
            try { value = new UTF8Encoding(false, true).GetString(bytes); }
            catch (DecoderFallbackException) { value = Encoding.Default.GetString(bytes); }
            return value.Trim().TrimStart('\uFEFF');
        }

        private static string ErrorMessage(string stdout, string stderr, int exitCode)
        {
            try
            {
                var result = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(stdout);
                object reason;
                if (result != null && (result.TryGetValue("Error", out reason) || result.TryGetValue("Message", out reason)))
                    return Convert.ToString(reason, CultureInfo.CurrentCulture);
            }
            catch (ArgumentException) { }
            catch (InvalidOperationException) { }
            string raw = String.IsNullOrWhiteSpace(stderr) ? stdout : stderr;
            string line = raw.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
            return String.IsNullOrWhiteSpace(line) ? "管理脚本退出，代码 " + exitCode + "。" : line.Trim();
        }

        private string Run(string action, int? size)
        {
            string script = Path.Combine(directory, "CursorTheme.ps1");
            if (!File.Exists(script)) throw new FileNotFoundException("找不到同目录的 CursorTheme.ps1。");
            string shell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            string args = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File \"" + script +
                          "\" -Action " + action + " -Json";
            if (size.HasValue) args += " -Size " + size.Value.ToString(CultureInfo.InvariantCulture);
            var info = new ProcessStartInfo(shell, args) {
                WorkingDirectory = directory, UseShellExecute = false, CreateNoWindow = true,
                RedirectStandardOutput = true, RedirectStandardError = true
            };
            using (var process = Process.Start(info))
            using (var output = new MemoryStream())
            using (var error = new MemoryStream())
            {
                Task captureOutput = process.StandardOutput.BaseStream.CopyToAsync(output);
                Task captureError = process.StandardError.BaseStream.CopyToAsync(error);
                process.WaitForExit();
                Task.WaitAll(captureOutput, captureError);
                string stdout = Decode(output);
                if (process.ExitCode != 0)
                    throw new InvalidOperationException(ErrorMessage(stdout, Decode(error), process.ExitCode));
                return stdout;
            }
        }
    }
}
