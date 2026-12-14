using System;
using System.ComponentModel;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using System.Windows.Interop;
using Window = System.Windows.Window;

namespace PaneFold;

internal static class CardDesktop
{
    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromPoint(Point point, uint flags);

    [DllImport("shcore.dll")]
    private static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint x, out uint y);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool GetWindowRect(IntPtr hwnd, out WinRect rect);

    [StructLayout(LayoutKind.Sequential)]
    private struct WinRect { public int Left, Top, Right, Bottom; }

    public static int Dpi(Screen screen)
    {
        var monitor = MonitorFromPoint(screen.Bounds.Location, 2);
        return GetDpiForMonitor(monitor, 0, out var dpi, out _) == 0 && dpi > 0 ? (int)dpi : 96;
    }

    public static Rectangle Bounds(Window window)
    {
        if (!GetWindowRect(new WindowInteropHelper(window).Handle, out var r)) throw new Win32Exception();
        return Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom);
    }

    public static void Place(Window window, Rectangle bounds)
    {
        // WPF Left/Top are DIPs of the current HWND. Set the HWND with physical
        // bounds instead, including when moving to a monitor with another DPI.
        var hwnd = new WindowInteropHelper(window).EnsureHandle();
        const uint flags = 0x0004 | 0x0010; // SWP_NOZORDER | SWP_NOACTIVATE
        for (int attempt = 0; attempt < 2; attempt++)
        {
            if (!SetWindowPos(hwnd, IntPtr.Zero, bounds.X, bounds.Y, bounds.Width, bounds.Height, flags))
                throw new Win32Exception();
            if (Bounds(window) == bounds) break; // A synchronous DPI change can adjust the first size.
        }
    }
}
