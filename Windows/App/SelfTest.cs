using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Windows;

namespace PaneFold;

// Run from the published folder on Windows. No tray, hotkeys, real captures,
// window moves or writes to the user's settings and cards.
internal static class SelfTest
{
    public static int Run()
    {
        int stage = 1;
        try
        {
            _ = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            using var model = new PanelModel(() => { });
            var panel = new TrayPanel(model);
            ((FrameworkElement)panel.Content).Measure(new System.Windows.Size(424, 780));
            using var shelf = new CardShelf(_ => { }, () => { });
            var card = new CardWindow(shelf, new CardStore(Path.GetTempPath()), new CardRecord(), null, null, false);
            ((FrameworkElement)card.Content).Measure(new System.Windows.Size(365, 320));
            card.Shutdown();

            stage = 2;
            if (DesktopApi.ReadDisplays().Length == 0) return stage;

            stage = 3;
            using var png = new MemoryStream();
            using var sample = new Bitmap(600, 110);
            using (var canvas = Graphics.FromImage(sample))
            using (var font = new Font("Arial", 52, System.Drawing.FontStyle.Regular, GraphicsUnit.Pixel))
            {
                canvas.Clear(Color.White);
                canvas.DrawString("PaneFold 12345", font, Brushes.Black, 20, 20);
            }
            sample.Save(png, ImageFormat.Png);
            string result = LocalOcr.RecognizeAsync(png.ToArray()).GetAwaiter().GetResult();
            return result.Replace(" ", "").Contains("12345", StringComparison.Ordinal) ? 0 : 4;
        }
        catch (Exception) { return stage; }
    }
}
