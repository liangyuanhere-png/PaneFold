using System;
using System.Collections.Generic;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Screen = System.Windows.Forms.Screen;
using Cursor = System.Windows.Forms.Cursor;
using PixelPoint = System.Drawing.Point;
using PixelRect = System.Drawing.Rectangle;

namespace PaneFold;

// A single drag is measured in virtual-desktop pixels. Each monitor draws its
// own overlay so the selection stays aligned across different DPI scales.
internal sealed class RegionCapture : IDisposable
{
    private readonly TaskCompletionSource<PixelRect?> result = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly List<Overlay> overlays = [];
    private PixelPoint? start;
    private PixelRect selection;
    private bool disposed;

    [DllImport("dwmapi.dll")]
    private static extern int DwmFlush();

    public async Task<byte[]?> RunAsync()
    {
        await Task.Delay(120); // The tray panel has just been dismissed.
        if (disposed) return null;
        foreach (var screen in Screen.AllScreens)
        {
            var overlay = new Overlay(this, screen.Bounds);
            overlays.Add(overlay);
            CardDesktop.Place(overlay, screen.Bounds);
            overlay.Show();
            if (CardDesktop.Bounds(overlay) != screen.Bounds) CardDesktop.Place(overlay, screen.Bounds);
        }
        var active = overlays.FirstOrDefault(o => o.ScreenRect.Contains(Cursor.Position)) ?? overlays.First();
        if (!active.IsActive && !active.Activate()) throw new InvalidOperationException("无法开始框选，请重试。");
        var region = await result.Task;
        CloseOverlays();
        if (region == null || disposed) return null;
        DwmFlush();
        return CopyRegion(region.Value);
    }

    private static byte[] CopyRegion(PixelRect region)
    {
        // Capture only the selected pixels. Gaps between staggered monitors
        // remain black instead of being read from an invalid source DC.
        using var image = new System.Drawing.Bitmap(region.Width, region.Height, System.Drawing.Imaging.PixelFormat.Format24bppRgb);
        using (var graphics = System.Drawing.Graphics.FromImage(image))
        {
            foreach (var display in Screen.AllScreens)
            {
                var part = PixelRect.Intersect(display.Bounds, region);
                if (part.Width > 0 && part.Height > 0)
                    graphics.CopyFromScreen(part.X, part.Y, part.X - region.X, part.Y - region.Y, part.Size);
            }
        }
        using var stream = new MemoryStream();
        image.Save(stream, ImageFormat.Png);
        return stream.ToArray();
    }

    private void Update()
    {
        if (start is not { } a) return;
        var b = Cursor.Position;
        selection = PixelRect.FromLTRB(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Max(a.X, b.X), Math.Max(a.Y, b.Y));
        foreach (var overlay in overlays) overlay.InvalidateVisual();
    }

    private void CloseOverlays()
    {
        foreach (var overlay in overlays)
        {
            if (overlay.IsMouseCaptured) overlay.ReleaseMouseCapture();
            overlay.Close();
        }
        overlays.Clear();
    }

    public void Dispose()
    {
        disposed = true;
        result.TrySetResult(null);
        CloseOverlays();
    }

    private sealed class Overlay : Window
    {
        private readonly RegionCapture session;
        public PixelRect ScreenRect { get; }
        private static readonly SolidColorBrush Shade = new(Color.FromArgb(92, 5, 13, 34));
        private static readonly Pen Outline = new(new SolidColorBrush(Color.FromRgb(92, 164, 255)), 2);

        public Overlay(RegionCapture session, PixelRect bounds)
        {
            this.session = session;
            ScreenRect = bounds;
            WindowStyle = WindowStyle.None;
            ResizeMode = ResizeMode.NoResize;
            WindowStartupLocation = WindowStartupLocation.Manual;
            AllowsTransparency = true;
            Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0));
            ShowInTaskbar = false;
            ShowActivated = false;
            Topmost = true;
            Cursor = Cursors.Cross;
            Title = "框选区域 · Esc 取消";
            PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) session.result.TrySetResult(null); };
            MouseRightButtonDown += (_, _) => session.result.TrySetResult(null);
            MouseLeftButtonDown += (_, _) =>
            {
                if (!CaptureMouse()) { session.result.TrySetResult(null); return; }
                session.start = System.Windows.Forms.Cursor.Position;
                session.Update();
            };
            MouseMove += (_, _) => { if (IsMouseCaptured) session.Update(); };
            MouseLeftButtonUp += (_, _) =>
            {
                if (!IsMouseCaptured) return;
                session.Update();
                var r = session.selection;
                session.result.TrySetResult(r.Width > 1 && r.Height > 1 ? r : null);
            };
            LostMouseCapture += (_, _) => session.result.TrySetResult(null);
            Closing += (_, e) => { if (session.result.TrySetResult(null)) e.Cancel = true; };
            Deactivated += (_, _) => Dispatcher.InvokeAsync(() =>
            {
                if (!session.overlays.Any(o => o.IsActive)) session.result.TrySetResult(null);
            }, DispatcherPriority.Background);
        }

        protected override void OnRender(DrawingContext dc)
        {
            base.OnRender(dc);
            var r = session.selection;
            var surface = new Rect(RenderSize);
            if (r.Width == 0 || r.Height == 0 || !ScreenRect.IntersectsWith(r))
            {
                dc.DrawRectangle(Shade, null, surface);
                return;
            }
            var sx = ActualWidth / ScreenRect.Width;
            var sy = ActualHeight / ScreenRect.Height;
            var cutout = new Rect((r.X - ScreenRect.X) * sx, (r.Y - ScreenRect.Y) * sy, r.Width * sx, r.Height * sy);
            dc.DrawGeometry(Shade, null, new CombinedGeometry(GeometryCombineMode.Exclude,
                new RectangleGeometry(surface), new RectangleGeometry(cutout)));
            dc.DrawRectangle(null, Outline, cutout);
        }
    }
}
