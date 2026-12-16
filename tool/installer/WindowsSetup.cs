using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("LittleLaw Setup")]
[assembly: AssemblyProduct("LittleLaw")]
[assembly: AssemblyCompany("oulanxian")]
[assembly: AssemblyVersion("2.6.13.24")]
[assembly: AssemblyFileVersion("2.6.13.24")]

internal static class LittleLawInstaller
{
    private const string ProductName = "LittleLaw";
    private const string Version = "2.6.13";
    private const string Publisher = "oulanxian";
    private const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\LittleLaw";

    private static string InstallDirectory
    {
        get
        {
            return Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Programs", ProductName);
        }
    }

    private static string ExecutablePath
    {
        get { return Path.Combine(InstallDirectory, "littlelaw.exe"); }
    }

    private static string UninstallerPath
    {
        get { return Path.Combine(InstallDirectory, "LittleLaw.Uninstall.exe"); }
    }

    private static string LogPath
    {
        get { return Path.Combine(Path.GetDirectoryName(InstallDirectory), "LittleLaw-setup.log"); }
    }

    private static bool IsSilent(string[] args)
    {
        foreach (string arg in args)
        {
            string value = arg.ToLowerInvariant();
            if (value == "/s" || value == "/silent" || value == "/quiet" || value == "/q")
                return true;
        }
        return false;
    }

    private static bool IsUninstall(string[] args)
    {
        string name = Path.GetFileNameWithoutExtension(Application.ExecutablePath);
        if (name.IndexOf("uninstall", StringComparison.OrdinalIgnoreCase) >= 0)
            return true;
        foreach (string arg in args)
        {
            if (string.Equals(arg, "/uninstall", StringComparison.OrdinalIgnoreCase))
                return true;
        }
        return false;
    }

    [STAThread]
    private static int Main(string[] args)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        bool silent = IsSilent(args);
        try
        {
            if (IsUninstall(args))
            {
                if (silent)
                {
                    Uninstall(null);
                    return 0;
                }
                using (var form = new UninstallForm())
                {
                    Application.Run(form);
                    return form.ExitCode;
                }
            }

            if (silent)
            {
                Install(null);
                return 0;
            }
            using (var form = new SetupForm())
            {
                Application.Run(form);
                return form.ExitCode;
            }
        }
        catch (Exception error)
        {
            Log("FAILED: " + error);
            if (!silent)
                MessageBox.Show(error.Message, ProductName, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static void InvokeProgress(Action<int, int, string> progress,
        int value, int maximum, string text)
    {
        if (progress != null)
            progress(value, maximum, text);
    }

    private static void Log(string message)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(LogPath));
            File.AppendAllText(LogPath, DateTime.Now.ToString("s") + " " + message + Environment.NewLine);
        }
        catch { }
    }

    private static void CloseApplication()
    {
        foreach (Process process in Process.GetProcessesByName("littlelaw"))
        {
            try
            {
                string path = process.MainModule.FileName;
                if (!path.StartsWith(InstallDirectory + Path.DirectorySeparatorChar,
                    StringComparison.OrdinalIgnoreCase))
                    continue;
                process.CloseMainWindow();
                if (!process.WaitForExit(1500))
                    process.Kill();
                process.WaitForExit(5000);
            }
            catch { }
            finally { process.Dispose(); }
        }
    }

    private static void Install(Action<int, int, string> progress)
    {
        Log("Installing " + ProductName + " " + Version + " to " + InstallDirectory);
        CloseApplication();
        Directory.CreateDirectory(InstallDirectory);
        InvokeProgress(progress, 0, 100, "Extracting application files");
        ExtractPayload(progress);
        WriteResource("LittleLawUninstallPayload", UninstallerPath);
        if (!File.Exists(ExecutablePath))
            throw new FileNotFoundException("littlelaw.exe was not installed correctly");
        CreateShortcuts();
        RegisterUninstall();
        Log("Installation completed");
        InvokeProgress(progress, 100, 100, "Installation completed");
    }

    private static void ExtractPayload(Action<int, int, string> progress)
    {
        using (Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("LittleLawSetupPayload"))
        {
            if (stream == null)
                throw new InvalidOperationException("Embedded application payload is missing");
            using (var archive = new ZipArchive(stream, ZipArchiveMode.Read, false))
            {
                int total = archive.Entries.Count;
                int current = 0;
                string root = Path.GetFullPath(InstallDirectory);
                foreach (ZipArchiveEntry entry in archive.Entries)
                {
                    current++;
                    string relative = entry.FullName.Replace('/', Path.DirectorySeparatorChar);
                    string destination = Path.GetFullPath(Path.Combine(root, relative));
                    if (!destination.StartsWith(root + Path.DirectorySeparatorChar,
                        StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("Unsafe path in application payload");
                    if (string.IsNullOrEmpty(entry.Name))
                    {
                        Directory.CreateDirectory(destination);
                        continue;
                    }
                    Directory.CreateDirectory(Path.GetDirectoryName(destination));
                    if (File.Exists(destination))
                        File.SetAttributes(destination, FileAttributes.Normal);
                    entry.ExtractToFile(destination, true);
                    int percent = total == 0 ? 90 : 5 + current * 85 / total;
                    InvokeProgress(progress, percent, 100, "Extracting " + entry.Name);
                }
            }
        }
    }

    private static void WriteResource(string resourceName, string destination)
    {
        using (Stream input = Assembly.GetExecutingAssembly().GetManifestResourceStream(resourceName))
        {
            if (input == null)
                throw new InvalidOperationException("Embedded resource is missing: " + resourceName);
            using (FileStream output = File.Create(destination))
                input.CopyTo(output);
        }
    }

    private static void CreateShortcuts()
    {
        string startDirectory = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.Programs), ProductName);
        Directory.CreateDirectory(startDirectory);
        CreateShortcut(Path.Combine(startDirectory, ProductName + ".lnk"),
            ExecutablePath, "LittleLaw encrypted messaging");
        CreateShortcut(Path.Combine(startDirectory, "Uninstall LittleLaw.lnk"),
            UninstallerPath, "Uninstall LittleLaw");
        CreateShortcut(Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.Desktop), ProductName + ".lnk"),
            ExecutablePath, "LittleLaw encrypted messaging");
    }

    private static void CreateShortcut(string path, string target, string description)
    {
        object shell = null;
        object shortcut = null;
        try
        {
            Type type = Type.GetTypeFromProgID("WScript.Shell");
            shell = Activator.CreateInstance(type);
            shortcut = shell.GetType().InvokeMember("CreateShortcut",
                BindingFlags.InvokeMethod, null, shell, new object[] { path });
            shortcut.GetType().InvokeMember("TargetPath", BindingFlags.SetProperty,
                null, shortcut, new object[] { target });
            shortcut.GetType().InvokeMember("WorkingDirectory", BindingFlags.SetProperty,
                null, shortcut, new object[] { InstallDirectory });
            shortcut.GetType().InvokeMember("IconLocation", BindingFlags.SetProperty,
                null, shortcut, new object[] { target + ",0" });
            shortcut.GetType().InvokeMember("Description", BindingFlags.SetProperty,
                null, shortcut, new object[] { description });
            shortcut.GetType().InvokeMember("Save", BindingFlags.InvokeMethod,
                null, shortcut, null);
        }
        finally
        {
            if (shortcut != null) Marshal.FinalReleaseComObject(shortcut);
            if (shell != null) Marshal.FinalReleaseComObject(shell);
        }
    }

    private static void RegisterUninstall()
    {
        using (RegistryKey key = Registry.CurrentUser.CreateSubKey(UninstallKey))
        {
            key.SetValue("DisplayName", ProductName);
            key.SetValue("DisplayVersion", Version);
            key.SetValue("Publisher", Publisher);
            key.SetValue("InstallLocation", InstallDirectory);
            key.SetValue("DisplayIcon", ExecutablePath);
            key.SetValue("UninstallString", "\"" + UninstallerPath + "\"");
            key.SetValue("QuietUninstallString", "\"" + UninstallerPath + "\" /S");
            key.SetValue("NoModify", 1, RegistryValueKind.DWord);
            key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
            key.SetValue("EstimatedSize",
                DirectorySize(InstallDirectory) / 1024, RegistryValueKind.DWord);
        }
    }

    private static long DirectorySize(string path)
    {
        long size = 0;
        foreach (string file in Directory.GetFiles(path, "*", SearchOption.AllDirectories))
        {
            try { size += new FileInfo(file).Length; } catch { }
        }
        return size;
    }

    private static void Uninstall(Action<int, int, string> progress)
    {
        Log("Uninstalling " + ProductName);
        CloseApplication();
        InvokeProgress(progress, 20, 100, "Removing shortcuts and registration");
        Registry.CurrentUser.DeleteSubKeyTree(UninstallKey, false);
        string startDirectory = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.Programs), ProductName);
        if (Directory.Exists(startDirectory))
            Directory.Delete(startDirectory, true);
        string desktopShortcut = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.Desktop), ProductName + ".lnk");
        if (File.Exists(desktopShortcut))
            File.Delete(desktopShortcut);
        InvokeProgress(progress, 55, 100, "Removing application files");
        foreach (string file in Directory.GetFiles(InstallDirectory, "*", SearchOption.AllDirectories))
        {
            if (string.Equals(file, UninstallerPath, StringComparison.OrdinalIgnoreCase))
                continue;
            try
            {
                File.SetAttributes(file, FileAttributes.Normal);
                File.Delete(file);
            }
            catch { }
        }
        InvokeProgress(progress, 100, 100, "Uninstallation completed");
        Log("Uninstallation completed; scheduling application directory cleanup");
        string command = "/c ping 127.0.0.1 -n 2 >nul & rmdir /s /q \"" + InstallDirectory + "\"";
        Process.Start(new ProcessStartInfo("cmd.exe", command)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            WindowStyle = ProcessWindowStyle.Hidden
        });
    }

    private sealed class SetupForm : Form
    {
        private readonly Label status = new Label();
        private readonly ProgressBar progress = new ProgressBar();
        private readonly Button installButton = new Button();
        private readonly Button closeButton = new Button();
        private readonly CheckBox launch = new CheckBox();
        private bool installing;
        public int ExitCode { get; private set; }

        public SetupForm()
        {
            ExitCode = 1;
            Text = "LittleLaw " + Version + " Setup";
            ClientSize = new Size(520, 230);
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            Font = new Font("Segoe UI", 9F);
            var title = new Label
            {
                Text = "Install LittleLaw " + Version,
                Font = new Font("Segoe UI", 16F, FontStyle.Bold),
                AutoSize = true,
                Location = new Point(24, 20)
            };
            var description = new Label
            {
                Text = "Encrypted peer-to-peer messaging\nInstalls for the current user only.",
                AutoSize = true,
                Location = new Point(27, 62)
            };
            status.Text = "Ready to install";
            status.AutoSize = true;
            status.Location = new Point(27, 111);
            progress.Location = new Point(28, 137);
            progress.Size = new Size(464, 20);
            launch.Text = "Launch LittleLaw when setup finishes";
            launch.AutoSize = true;
            launch.Checked = true;
            launch.Location = new Point(27, 168);
            installButton.Text = "Install";
            installButton.Size = new Size(100, 32);
            installButton.Location = new Point(282, 188);
            installButton.Click += async (s, e) => await RunInstall();
            closeButton.Text = "Cancel";
            closeButton.Size = new Size(100, 32);
            closeButton.Location = new Point(392, 188);
            closeButton.Click += (s, e) => Close();
            Controls.AddRange(new Control[] { title, description, status, progress, launch, installButton, closeButton });
            AcceptButton = installButton;
            CancelButton = closeButton;
        }

        private async Task RunInstall()
        {
            if (installing) return;
            installing = true;
            installButton.Enabled = false;
            closeButton.Enabled = false;
            try
            {
                await Task.Run(() => Install((value, maximum, text) =>
                {
                    BeginInvoke(new Action(() =>
                    {
                        progress.Maximum = maximum;
                        progress.Value = Math.Min(value, maximum);
                        status.Text = text;
                    }));
                }));
                ExitCode = 0;
                if (launch.Checked)
                    Process.Start(new ProcessStartInfo(ExecutablePath) { WorkingDirectory = InstallDirectory });
                Close();
            }
            catch (Exception error)
            {
                Log("FAILED: " + error);
                status.Text = error.Message;
                installButton.Enabled = true;
                closeButton.Enabled = true;
                installing = false;
                MessageBox.Show(error.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (installing) e.Cancel = true;
            base.OnFormClosing(e);
        }
    }

    private sealed class UninstallForm : Form
    {
        private readonly Label status = new Label();
        private readonly ProgressBar progress = new ProgressBar();
        private readonly Button uninstallButton = new Button();
        private bool working;
        public int ExitCode { get; private set; }

        public UninstallForm()
        {
            ExitCode = 1;
            Text = "Uninstall LittleLaw";
            ClientSize = new Size(470, 170);
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            Font = new Font("Segoe UI", 9F);
            var title = new Label
            {
                Text = "Remove LittleLaw from this computer?",
                Font = new Font("Segoe UI", 13F, FontStyle.Bold),
                AutoSize = true,
                Location = new Point(24, 20)
            };
            status.Text = "Chat data outside the installation directory is preserved.";
            status.AutoSize = true;
            status.Location = new Point(27, 64);
            progress.Location = new Point(28, 95);
            progress.Size = new Size(414, 20);
            progress.Value = 0;
            uninstallButton.Text = "Uninstall";
            uninstallButton.Size = new Size(105, 32);
            uninstallButton.Location = new Point(337, 125);
            uninstallButton.Click += async (s, e) => await RunUninstall();
            Controls.AddRange(new Control[] { title, status, progress, uninstallButton });
        }

        private async Task RunUninstall()
        {
            if (working) return;
            working = true;
            uninstallButton.Enabled = false;
            try
            {
                await Task.Run(() => Uninstall((value, maximum, text) =>
                {
                    BeginInvoke(new Action(() =>
                    {
                        progress.Maximum = maximum;
                        progress.Value = Math.Min(value, maximum);
                        status.Text = text;
                    }));
                }));
                ExitCode = 0;
                Close();
            }
            catch (Exception error)
            {
                Log("UNINSTALL FAILED: " + error);
                MessageBox.Show(error.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
                uninstallButton.Enabled = true;
                working = false;
            }
        }
    }
}
