using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;

namespace PaneFold;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        if (args.Contains("--self-test")) return SelfTest.Run();
        using var launch = new EventWaitHandle(false, EventResetMode.AutoReset,
            @"Local\PaneFold.Show.{6F1E0746-F668-41C1-805E-04673E022B36}", out var first);
        if (!first)
        {
            launch.Set();
            return 0;
        }
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        using var model = new PanelModel(app.Shutdown);
        var panel = new TrayPanel(model);
        app.SessionEnding += (_, _) => model.Dispose();
        panel.IsVisibleChanged += (_, _) => model.PanelVisible(panel.IsVisible);

        using var hotkeys = new Hotkeys(panel, model);
        using var icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!)
                         ?? System.Drawing.SystemIcons.Application;
        using var tray = new Forms.NotifyIcon { Icon = icon, Text = "PaneFold", Visible = true };
        void Show()
        {
            if (model.Capturing) return;
            var area = Forms.Screen.FromPoint(Forms.Cursor.Position).WorkingArea;
            panel.OpenAt(area.Right - 12, area.Bottom - 12);
        }
        tray.MouseClick += (_, e) =>
        {
            if (model.Capturing) return;
            if (panel.IsVisible) panel.Hide();
            else
            {
                var location = Forms.Cursor.Position;
                panel.OpenAt(location.X, location.Y);
            }
        };
        model.PropertyChanged += (_, _) =>
        {
            string text = "PaneFold · " + model.Status;
            if (tray.Text != text) tray.Text = text;
        };
        void DisplaysChanged(object? sender, EventArgs e) =>
            app.Dispatcher.BeginInvoke(model.DisplaysChanged, DispatcherPriority.Background);
        SystemEvents.DisplaySettingsChanged += DisplaysChanged;
        var listener = ThreadPool.RegisterWaitForSingleObject(launch, (_, _) =>
            app.Dispatcher.BeginInvoke(Show), null, Timeout.Infinite, false);
        try
        {
            app.Startup += (_, _) =>
            {
                model.Start();
                if (!args.Contains("--login")) Show();
            };
            return app.Run();
        }
        finally
        {
            listener.Unregister(null);
            SystemEvents.DisplaySettingsChanged -= DisplaysChanged;
        }
    }
}

internal sealed class Hotkeys : IDisposable
{
    private readonly HwndSource source;
    private readonly List<int> registered = [];
    private readonly TrayPanel panel;
    private readonly PanelModel model;

    public Hotkeys(TrayPanel panel, PanelModel model)
    {
        this.panel = panel;
        this.model = model;
        source = HwndSource.FromHwnd(new WindowInteropHelper(panel).EnsureHandle());
        source.AddHook(Handle);
        int[] keys = ['1', '2', '3', '4', '5', 'P', 'S', 'O', 'N', 'H', 37, 38, 39, 40];
        var blocked = new List<string>();
        for (int i = 0; i < keys.Length; i++)
        {
            const uint ctrlAltShiftNoRepeat = 2 | 1 | 4 | 0x4000;
            if (RegisterHotKey(source.Handle, i + 1, ctrlAltShiftNoRepeat, (uint)keys[i])) registered.Add(i + 1);
            else blocked.Add(i < 10 ? ((char)keys[i]).ToString() : "←↑→↓"[i - 10].ToString());
        }
        if (blocked.Count > 0) model.ShortcutWarning = "快捷键已被占用 · Ctrl+Alt+Shift + " + string.Join("、", blocked);
    }

    private nint Handle(nint hwnd, int message, nint wParam, nint lParam, ref bool handled)
    {
        if (message == 0x312 && registered.Contains((int)wParam))
        {
            handled = true;
            int index = (int)wParam - 1;
            if (index is 6 or 7 or 8) panel.Hide();
            model.Shortcut(index);
        }
        return 0;
    }

    public void Dispose()
    {
        if (source.IsDisposed) return;
        source.RemoveHook(Handle);
        foreach (int id in registered) UnregisterHotKey(source.Handle, id);
    }

    [DllImport("user32.dll")] private static extern bool RegisterHotKey(nint hwnd, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] private static extern bool UnregisterHotKey(nint hwnd, int id);
}
