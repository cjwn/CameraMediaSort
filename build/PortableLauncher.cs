using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("CameraMediaSort")]
[assembly: AssemblyProduct("CameraMediaSort")]
[assembly: AssemblyVersion("0.2.0.0")]
[assembly: AssemblyFileVersion("0.2.0.0")]
[assembly: AssemblyInformationalVersion("0.2.0")]

internal static class PortableLauncher
{
    private static readonly string[] Scripts = {
        "CameraMediaSort.ps1", "CameraMediaSort.Worker.ps1", "Sort-MediaByDate.ps1", "MediaDate.ps1"
    };

    [STAThread]
    private static int Main(string[] args)
    {
        bool checkUi = args.Length == 1 && args[0] == "--check-ui";
        string runtime = Path.Combine(Path.GetTempPath(), "CameraMediaSort-runtime-" + Guid.NewGuid().ToString("N"));
        try
        {
            Directory.CreateDirectory(runtime);
            foreach (string script in Scripts)
            {
                using (Stream source = Assembly.GetExecutingAssembly().GetManifestResourceStream(script))
                using (FileStream target = new FileStream(Path.Combine(runtime, script), FileMode.CreateNew))
                    source.CopyTo(target);
            }

            string powershell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            var start = new ProcessStartInfo(powershell,
                "-NoProfile -STA -ExecutionPolicy Bypass -File \"" + Path.Combine(runtime, Scripts[0]) + "\"" +
                (checkUi ? " -CheckUI" : ""));
            start.UseShellExecute = false;
            start.CreateNoWindow = true;
            using (var process = Process.Start(start))
            {
                process.WaitForExit();
                if (process.ExitCode != 0 && !checkUi)
                    MessageBox.Show("PowerShell exited with code " + process.ExitCode + ".", "CameraMediaSort");
                return process.ExitCode;
            }
        }
        catch (Exception error)
        {
            if (!checkUi) MessageBox.Show(error.Message, "CameraMediaSort");
            return 1;
        }
        finally
        {
            foreach (string script in Scripts)
            {
                try { File.Delete(Path.Combine(runtime, script)); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
            try { Directory.Delete(runtime); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }
}
