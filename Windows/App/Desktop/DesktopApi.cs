using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using static PaneFold.DesktopNative;

namespace PaneFold;

// Queried on the tiling worker. Coordinates, including the DWM frame, are
// physical pixels in the same PerMonitorV2 virtual desktop coordinate system.
internal static class DesktopApi
{
    [ThreadStatic] private static IVirtualDesktopManager? desktops;
    private sealed record SavedPlacement(Placement Value);
    private static readonly ConditionalWeakTable<DesktopWindow, SavedPlacement> Placements = new();

    public static Display[] ReadDisplays()
    {
        var displays = new List<Display>();
        bool success = EnumDisplayMonitors(0, 0, (monitor, _, _, _) =>
        {
            if (!Monitor(monitor, out var info)) return false;
            int dpi = GetDpiForMonitor(monitor, 0, out int x, out _) == 0 && x > 0 ? x : 96;
            displays.Add(new Display(info.Device, info.Bounds.Box, info.Work.Box, dpi, (info.Flags & 1) != 0));
            return true;
        }, 0);
        if (!success || displays.Count == 0)
            throw new InvalidOperationException("显示器正在切换，请稍后重新排列。");

        displays.Sort((a, b) => a.Primary == b.Primary
            ? StringComparer.OrdinalIgnoreCase.Compare(a.Id, b.Id) : b.Primary.CompareTo(a.Primary));
        return displays.ToArray();
    }

    private static bool Monitor(nint handle, out MonitorInfo info)
    {
        info = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
        return handle != 0 && GetMonitorInfo(handle, ref info) && info.Work.Box is { Width: > 0, Height: > 0 };
    }

    public static DesktopSnapshot Read(bool includeTitles)
    {
        var displays = ReadDisplays();
        var foreground = GetForegroundWindow();
        WindowId? active = null;
        var windows = new List<DesktopWindow>();
        var handles = new List<nint>();
        // Never invoke COM or throw through an unmanaged enumeration callback.
        if (!EnumWindows((handle, _) => { handles.Add(handle); return true; }, 0))
            throw new InvalidOperationException("暂时无法读取窗口，请稍后刷新。");

        var apps = new Dictionary<int, string>();
        foreach (var handle in handles)
        {
            if (!IsWindowVisible(handle) || GetWindowThreadProcessId(handle, out var pid) == 0 ||
                pid == Environment.ProcessId) continue;
            var id = new WindowId(handle, pid);
            if (!Ordinary(handle, out var style, out var className) || !OnDesktop(handle)) continue;
            bool minimized = IsIconic(handle), maximized = IsZoomed(handle);
            var placement = new Placement { Size = Marshal.SizeOf<Placement>() };
            if ((minimized || maximized) && !GetWindowPlacement(handle, ref placement)) continue;

            Box frame;
            if (minimized)
            {
                // Minimized HWNDs are parked at -32000. The normal placement
                // is relative to the work area, including top/left taskbars.
                if (!Monitor(MonitorFromWindow(handle, 2), out var monitor)) continue;
                var normal = placement.Normal.Box;
                frame = new Box(normal.X + monitor.Work.Left - monitor.Bounds.Left,
                                normal.Y + monitor.Work.Top - monitor.Bounds.Top, normal.Width, normal.Height);
            }
            else
            {
                if (!Frame(handle, out _, out frame) || (!maximized && Fullscreen(handle, style, frame))) continue;
            }
            if (frame.Width <= 0 || frame.Height <= 0) continue;

            int appPid = AppPid(id, className);
            if (!apps.TryGetValue(appPid, out string? app))
                apps[appPid] = app = Executable(appPid);
            if (app.Length == 0 || !IsAlive(id)) continue;
            var item = new DesktopWindow(id, app.ToUpperInvariant(), Path.GetFileNameWithoutExtension(app),
                includeTitles ? Caption(handle) : "", frame, minimized, maximized, Resizable(style));
            // Keep the exact native restore rectangle for rollback. In
            // particular, a maximized frame says nothing about this rectangle.
            if (minimized || maximized) Placements.Add(item, new SavedPlacement(placement));
            windows.Add(item);
            if (handle == foreground) active = id;
        }
        return new DesktopSnapshot(displays, windows.ToArray(), active, IsDragging());
    }

    private static bool Ordinary(nint handle, out int style, out string className)
    {
        const int child = 0x40000000, caption = 0x00C00000, thickFrame = 0x40000;
        const int toolWindow = 0x80, noActivate = 0x08000000, appWindow = 0x40000, modalFrame = 1;
        className = "";
        style = GetWindowLong(handle, -16);
        int extended = GetWindowLong(handle, -20);
        if ((style & child) != 0 || (extended & (toolWindow | noActivate | modalFrame)) != 0) return false;
        if ((extended & appWindow) == 0 &&
            (GetWindow(handle, 4) != 0 || ((style & caption) != caption && (style & thickFrame) == 0)))
            return false;
        className = ClassName(handle);
        return className is not ("" or "#32770" or "Progman" or "WorkerW" or "Shell_TrayWnd"
            or "Shell_SecondaryTrayWnd" or "Windows.UI.Core.CoreWindow" or "MultitaskingViewFrame"
            or "XamlExplorerHostIslandWindow" or "TaskListThumbnailWnd" or "OperationStatusWindow");
    }

    private static bool Resizable(int style) =>
        (style & 0x40000) != 0 && (style & 0x08000000) == 0; // WS_THICKFRAME, !WS_DISABLED

    private static string ClassName(nint handle)
    {
        var name = new StringBuilder(256);
        return GetClassName(handle, name, name.Capacity) > 0 ? name.ToString() : "";
    }

    private static int AppPid(WindowId id, string className)
    {
        // Several Store apps share ApplicationFrameHost. Resolve the hosted
        // process for exclusions, but always match and move the outer HWND.
        if (className != "ApplicationFrameWindow") return id.Pid;
        int pid = 0;
        EnumChildWindows(id.Handle, (child, _) =>
        {
            if (GetWindowThreadProcessId(child, out int childPid) == 0 || childPid == id.Pid ||
                ClassName(child) != "Windows.UI.Core.CoreWindow") return true;
            pid = childPid;
            return false;
        }, 0);
        return pid;
    }

    private static string Executable(int pid)
    {
        if (pid == 0) return "";
        const int queryLimitedInformation = 0x1000;
        using var process = OpenProcess(queryLimitedInformation, false, pid);
        if (process.IsInvalid) return "";
        var path = new StringBuilder(1024);
        int size = path.Capacity;
        return QueryFullProcessImageName(process, 0, path, ref size) ? Path.GetFileName(path.ToString()) : "";
    }

    private static string Caption(nint handle)
    {
        var text = new StringBuilder(513);
        return GetWindowText(handle, text, text.Capacity) > 0
            ? text.ToString().Replace('\r', ' ').Replace('\n', ' ').Trim() : "";
    }

    private static bool OnDesktop(nint handle)
    {
        const int cloaked = 14;
        if (DwmGetWindowAttribute(handle, cloaked, out int flags, sizeof(int)) == 0 && flags != 0) return false;
        try
        {
            desktops ??= (IVirtualDesktopManager)new VirtualDesktopManager();
            int result = desktops.IsWindowOnCurrentVirtualDesktop(handle, out var current);
            if (result < 0) desktops = null; // Reconnect after an Explorer restart.
            return result == 0 && current != 0;
        }
        catch (COMException)
        {
            desktops = null;
            throw new InvalidOperationException("暂时无法确认当前虚拟桌面，请稍后再试。");
        }
    }

    private static bool Fullscreen(nint handle, int style, Box frame)
    {
        // A zero-gap ordinary window on an auto-hidden taskbar can legitimately
        // fill the display. Preserve its captioned, resizable window semantics.
        const int caption = 0x00C00000;
        if (!Monitor(MonitorFromWindow(handle, 0), out var monitor)) return true;
        if ((style & caption) == caption)
            return monitor.Work.Box != monitor.Bounds.Box && frame == monitor.Bounds.Box;
        return frame.X <= monitor.Bounds.Left && frame.Y <= monitor.Bounds.Top &&
            frame.Right >= monitor.Bounds.Right && frame.Bottom >= monitor.Bounds.Bottom;
    }

    private static bool Frame(nint handle, out Box outer, out Box visible)
    {
        const int extendedFrameBounds = 9;
        outer = visible = default;
        if (!GetWindowRect(handle, out var rect)) return false;
        outer = visible = rect.Box;
        if (outer.Width <= 0 || outer.Height <= 0) return false;
        // Ignore stale compositor bounds during maximize, restore and DPI
        // transitions. Never convert a previous frame into giant resize borders.
        if (DwmGetWindowAttribute(handle, extendedFrameBounds, out Rect dwm, Marshal.SizeOf<Rect>()) == 0 &&
            dwm.Box is { Width: > 0, Height: > 0 } && dwm.Left >= rect.Left && dwm.Top >= rect.Top &&
            dwm.Right <= rect.Right && dwm.Bottom <= rect.Bottom && outer.Near(dwm.Box, 96))
            visible = dwm.Box;
        return true;
    }

    public static bool IsDragging()
    {
        var gui = new GuiThreadInfo { Size = Marshal.SizeOf<GuiThreadInfo>() };
        return GetAsyncKeyState(1) < 0 || GetAsyncKeyState(2) < 0 ||
            (GetGUIThreadInfo(0, ref gui) && (gui.Flags & 2) != 0); // GUI_INMOVESIZE
    }

    public static bool IsAlive(WindowId id) =>
        id.Pid > 0 && GetWindowThreadProcessId(id.Handle, out var pid) != 0 && pid == id.Pid;

    private static bool CanChange(DesktopWindow item, out int style)
    {
        style = 0;
        var handle = item.Id.Handle;
        return item.Resizable && IsAlive(item.Id) && IsWindowVisible(handle) &&
            Ordinary(handle, out style, out string className) && Resizable(style) &&
            StringComparer.OrdinalIgnoreCase.Equals(item.AppKey, Executable(AppPid(item.Id, className))) &&
            OnDesktop(handle) && !IsDragging() && IsAlive(item.Id);
    }

    // The caller only requests this for an explicitly selected minimized
    // window. A normal automatic pass must never unminimize a window.
    public static bool Restore(DesktopWindow window)
    {
        if (!CanChange(window, out _)) return false;
        return !IsIconic(window.Id.Handle) || Normalize(window.Id, allowMaximized: true);
    }

    private static bool Normalize(WindowId id, bool allowMaximized)
    {
        const int showNoActivate = 4;
        if (!ShowWindowAsync(id.Handle, showNoActivate)) return false;
        for (int i = 0; i < 14; i++)
        {
            Thread.Sleep(25);
            if (!IsAlive(id) || IsDragging()) return false;
            if (!IsIconic(id.Handle) && (allowMaximized || !IsZoomed(id.Handle))) return true;
        }
        return false;
    }

    // A successful return means that the other thread accepted the request.
    // Read the actual visible frame after settling to detect size restrictions.
    public static bool Move(DesktopWindow window, Box target)
    {
        var handle = window.Id.Handle;
        if (target.Width <= 0 || target.Height <= 0 || !CanChange(window, out var style) || IsIconic(handle))
            return false;
        // Refuse a stale target when its screen has been disconnected mid-pass.
        var rect = new Rect { Left = target.X, Top = target.Y, Right = target.Right, Bottom = target.Bottom };
        if (!Monitor(MonitorFromRect(in rect, 0), out _)) return false;
        if (IsZoomed(handle) && (!Normalize(window.Id, allowMaximized: false) || !CanChange(window, out style)))
            return false;
        if (!Frame(handle, out var outer, out var visible) || Fullscreen(handle, style, visible)) return false;
        if (visible == target) return true;
        if (IsDragging() || !IsAlive(window.Id) || IsIconic(handle)) return false;

        // SetWindowPos expects the outer rectangle, including invisible resize
        // borders. Measure these for each HWND, never assume a global DIP width.
        const uint noZOrder = 4, noActivate = 0x10, noOwnerZOrder = 0x200, asynchronous = 0x4000;
        return SetWindowPos(handle, 0, target.X + outer.X - visible.X, target.Y + outer.Y - visible.Y,
            target.Width + outer.Width - visible.Width, target.Height + outer.Height - visible.Height,
            noZOrder | noActivate | noOwnerZOrder | asynchronous);
    }

    public static bool Revert(DesktopWindow original)
    {
        if (!original.Minimized && !original.Maximized) return Move(original, original.Frame);
        if (!Placements.TryGetValue(original, out var saved) || !CanChange(original, out _)) return false;
        var placement = saved.Value;
        const int asynchronous = 4, showMinNoActive = 7;
        placement.Flags |= asynchronous;
        if (original.Minimized) placement.Show = showMinNoActive;
        return SetWindowPlacement(original.Id.Handle, in placement);
    }
}
