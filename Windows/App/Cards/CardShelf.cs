using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Windows.Media.Imaging;
using Cursor = System.Windows.Forms.Cursor;
using Screen = System.Windows.Forms.Screen;

namespace PaneFold;

internal sealed class CardShelf(Action<string> notice, Action changed) : IDisposable
{
    private readonly CardStore store = new(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PaneFold", "Cards"));
    private readonly List<CardWindow> cards = [];
    private RegionCapture? capture;
    private bool disposed;

    public int Count => cards.Count;
    public bool Hidden { get; private set; }
    public bool Capturing => capture != null;

    internal IEnumerable<Rectangle> OtherTabs(CardWindow window) =>
        cards.Where(c => c != window && c.TabBounds.HasValue).Select(c => c.TabBounds.GetValueOrDefault());

    public void Restore()
    {
        if (disposed || cards.Count > 0) return;
        Hidden = store.Hidden;
        try
        {
            bool invalid = false;
            foreach (var record in store.Load(() => invalid = true))
            {
                byte[]? png = null;
                BitmapSource? image = null;
                if (record.HasImage)
                {
                    try
                    {
                        var data = store.Image(record.Id);
                        image = Decode(data);
                        png = data;
                    }
                    catch (Exception) { invalid = true; } // Keep notes even if an attachment is corrupt.
                }
                var card = Add(record, png, image, false);
                if (record.HasImage && image == null) card.Feedback("原图无法读取，仍可编辑文字。", true);
            }
            if (invalid) notice("部分浮笺或图片无法读取，已保留原文件。");
        }
        catch (Exception) { notice("无法完整恢复本地浮笺，请检查文件权限。"); }
        changed();
    }

    public void NewNote()
    {
        if (!disposed) Create(null, false);
    }

    public void ToggleVisibility()
    {
        if (disposed || (Count == 0 && !Hidden)) return;
        Hidden = !Hidden;
        try { store.Hidden = Hidden; }
        catch (Exception) { notice("未能保存浮笺显示状态。"); }
        foreach (var card in cards)
        {
            if (Hidden) card.Hide();
            else card.Present(false);
        }
        changed();
    }

    public async void Capture(bool recognize)
    {
        if (disposed) return;
        if (Capturing) { notice("正在截图，请完成框选或按 Esc 取消。"); return; }
        capture = new RegionCapture();
        changed();
        try
        {
            var png = await capture.RunAsync();
            if (!disposed && png != null) Create(png, recognize);
        }
        catch (Exception)
        {
            if (!disposed) notice("无法完成截图，请重新框选后再试。");
        }
        finally
        {
            capture?.Dispose();
            capture = null;
            if (!disposed) changed();
        }
    }

    private static BitmapSource Decode(byte[] png)
    {
        using var stream = new MemoryStream(png, writable: false);
        var image = new PngBitmapDecoder(stream, BitmapCreateOptions.IgnoreImageCache, BitmapCacheOption.OnLoad).Frames[0];
        image.Freeze();
        return image;
    }

    private void Create(byte[]? png, bool recognize)
    {
        if (Hidden) ToggleVisibility();
        var image = png == null ? null : Decode(png);
        var screen = Screen.FromPoint(Cursor.Position);
        var area = screen.WorkingArea;
        int dpi = CardDesktop.Dpi(screen);
        int width = CardGeometry.Scale(365, dpi), height = CardGeometry.Scale(320, dpi);
        if (image != null)
        {
            width = Math.Min((int)(area.Width * 0.55), Math.Clamp(image.PixelWidth, width, CardGeometry.Scale(620, dpi)));
            height = Math.Min((int)(area.Height * 0.72), Math.Max(CardGeometry.Scale(305, dpi),
                CardGeometry.Scale(138, dpi) + (int)((double)width * image.PixelHeight / image.PixelWidth)));
        }
        int offset = CardGeometry.Scale(22 * (Count % 8), dpi);
        var bounds = new Rectangle(area.Left + (area.Width - width) / 2 + offset,
                                   area.Top + (area.Height - height) / 2 + offset, width, height);
        var record = new CardRecord { Bounds = CardGeometry.Fit(bounds, area, dpi), Dpi = dpi, HasImage = png != null };
        var card = Add(record, png, image, true);
        card.Flush();
        changed();
        if (recognize) card.Recognize();
    }

    private CardWindow Add(CardRecord record, byte[]? png, BitmapSource? image, bool creating)
    {
        var card = new CardWindow(this, store, record, png, image, creating);
        cards.Add(card);
        if (!Hidden) card.Present(creating);
        return card;
    }

    internal void Remove(CardWindow card)
    {
        cards.Remove(card);
        card.Shutdown();
        changed();
    }

    public void DisplaysChanged()
    {
        capture?.Dispose();
        if (!Hidden) foreach (var card in cards) card.Fit();
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        capture?.Dispose();
        capture = null;
        foreach (var card in cards)
        {
            card.Flush();
            card.Shutdown();
        }
        cards.Clear();
    }
}
