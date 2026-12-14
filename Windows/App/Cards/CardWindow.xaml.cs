using System;
using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;
using PixelPoint = System.Drawing.Point;
using PixelRect = System.Drawing.Rectangle;
using Screen = System.Windows.Forms.Screen;

namespace PaneFold;

internal partial class CardWindow : Window
{
    private readonly CardShelf shelf;
    private readonly CardStore store;
    private readonly CardRecord record;
    private readonly byte[]? png;
    private readonly DispatcherTimer saving = new() { Interval = TimeSpan.FromMilliseconds(300) };
    private readonly DispatcherTimer feedback = new();
    private readonly DispatcherTimer hover = new() { Interval = TimeSpan.FromMilliseconds(250) };
    private bool dirty;
    private bool pendingImage;
    private bool closed;
    private PixelPoint gripStart;
    private PixelRect initialBounds;

    public PixelRect? TabBounds { get; private set; }

    public CardWindow(CardShelf shelf, CardStore store, CardRecord record, byte[]? png, BitmapSource? image, bool creating)
    {
        this.shelf = shelf;
        this.store = store;
        this.record = record;
        this.png = png;
        dirty = creating;
        pendingImage = creating && png != null;
        InitializeComponent();
        ApplyTheme();
        SourceInitialized += (_, _) => HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)?.AddHook(ObserveTheme);
        bool screenshot = image != null;
        Label.Text = screenshot ? "截图" : "浮笺";
        CardIcon.Text = TabIcon.Text = screenshot ? "\uE722" : "\uE70F";
        CardIcon.SetResourceReference(ForegroundProperty, screenshot ? "Accent" : "Violet");
        Preview.Source = image;
        if (!screenshot)
        {
            ImageHost.Visibility = Splitter.Visibility = RecognizeButton.Visibility = Visibility.Collapsed;
            ImageRow.MinHeight = 0;
            ImageRow.Height = new GridLength(0);
        }
        else
        {
            ImageHost.ContextMenu = new ContextMenu();
            Item(ImageHost.ContextMenu, "复制图片", () => Copy(true));
            Item(ImageHost.ContextMenu, "导出图片…", () => Export(true));
            Item(ImageHost.ContextMenu, "识别文字", Recognize);
        }
        CopyButton.ToolTip = screenshot ? "复制图片" : "复制文字";
        ExportButton.ToolTip = screenshot ? "导出图片…" : "导出文字…";
        AutomationProperties.SetName(CopyButton, (string)CopyButton.ToolTip);
        AutomationProperties.SetName(ExportButton, (string)ExportButton.ToolTip);
        Placeholder.Text = screenshot ? "添加批注…" : "随手记…";
        Editor.Text = record.Text;
        AutomationProperties.SetName(Editor, screenshot ? "批注与识别文字" : "浮笺内容");
        UpdateEditor();
        Editor.TextChanged += (_, _) => { UpdateEditor(); ScheduleSave(); };
        saving.Tick += (_, _) => Flush();
        feedback.Tick += (_, _) => { feedback.Stop(); Toast.Visibility = Visibility.Collapsed; };
        hover.Tick += (_, _) =>
        {
            hover.Stop();
            if (Tab.IsMouseOver && IsVisible && record.DockEdge != null) SetDock(null);
        };
        Tab.MouseEnter += (_, _) => hover.Start();
        Tab.MouseLeave += (_, _) => hover.Stop();
        Grip.DragStarted += (_, _) => { gripStart = Pointer; initialBounds = record.Bounds; };
        Grip.DragDelta += (_, _) => ResizeFromGrip();
        Closing += (_, e) =>
        {
            if (closed) return;
            e.Cancel = true;
            if (record.DockEdge == null) ToggleDock(this, e);
        };
    }

    private IntPtr ObserveTheme(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (message is 0x001A or 0x031A) ApplyTheme(); // WM_SETTINGCHANGE / WM_THEMECHANGED
        return IntPtr.Zero;
    }

    private void ApplyTheme()
    {
        bool dark = Theme.IsDark;
        Color ColorFor(string light, string night) => (Color)ColorConverter.ConvertFromString(dark ? night : light);
        SolidColorBrush Brush(string light, string night) => new(ColorFor(light, night));
        Resources["Surface"] = Brush("#FFFFFF", "#202430");
        Resources["Panel"] = Brush("#F4F6FB", "#141720");
        Resources["Ink"] = Brush("#151925", "#F2F4FA");
        Resources["Line"] = Brush("#D5DCED", "#414859");
        Resources["Accent"] = Brush("#245BDF", "#8AB0FF");
        Resources["Violet"] = Brush("#6545DB", "#AA98FF");
        Resources["Tint"] = Brush("#E4ECFF", "#2B3C63");
        Resources["Hover"] = Brush("#D6E3FF", "#354A78");
        Resources["Header"] = new LinearGradientBrush(ColorFor("#EEF3FF", "#263554"), ColorFor("#FFFFFF", "#202430"), 0);
    }

    private void UpdateEditor()
    {
        bool empty = Editor.Text.Length == 0;
        Placeholder.Visibility = empty ? Visibility.Visible : Visibility.Collapsed;
        CopyButton.IsEnabled = ExportButton.IsEnabled = png != null || !empty;
    }

    public void Present(bool focus)
    {
        ApplyTheme();
        Fit();
        Show();
        if (CardDesktop.Bounds(this) != (TabBounds ?? record.Bounds))
            CardDesktop.Place(this, TabBounds ?? record.Bounds);
        if (focus) { Activate(); Editor.Focus(); }
    }

    public void Fit()
    {
        if (closed) return;
        var screen = Screen.FromRectangle(record.Bounds);
        var area = screen.WorkingArea;
        int dpi = CardDesktop.Dpi(screen);
        var frame = record.Bounds;
        if (dpi != record.Dpi)
        {
            frame.Width = (int)Math.Round((double)frame.Width * dpi / record.Dpi);
            frame.Height = (int)Math.Round((double)frame.Height * dpi / record.Dpi);
        }
        frame = CardGeometry.Fit(frame, area, dpi);
        if (record.Bounds != frame || record.Dpi != dpi) ScheduleSave();
        record.Bounds = frame;
        record.Dpi = dpi;
        bool docked = record.DockEdge != null;
        Full.Visibility = docked ? Visibility.Collapsed : Visibility.Visible;
        Tab.Visibility = docked ? Visibility.Visible : Visibility.Collapsed;
        Shell.CornerRadius = new CornerRadius(docked ? 8 : 12);
        Shell.SetResourceReference(Border.BorderBrushProperty, docked ? "Accent" : "Line");
        Chevron.Text = record.DockEdge == "left" ? "\uE76C" : "\uE76B";
        TabBounds = record.DockEdge is string edge
            ? CardGeometry.Tab(frame, area, dpi, edge, shelf.OtherTabs(this)) : null;
        CardDesktop.Place(this, TabBounds ?? frame);
    }

    private static PixelPoint Pointer => System.Windows.Forms.Cursor.Position;

    private void DragCard(object sender, MouseButtonEventArgs e)
    {
        if (e.LeftButton != MouseButtonState.Pressed || closed) return;
        var original = CardDesktop.Bounds(this);
        DragMove();
        if (closed) return;
        var final = CardDesktop.Bounds(this);
        if (original == final) return;
        var screen = Screen.FromRectangle(final);
        record.Dpi = CardDesktop.Dpi(screen);
        record.Bounds = CardGeometry.Fit(final, screen.WorkingArea, record.Dpi);
        SetDock(CardGeometry.Edge(record.Bounds, screen.WorkingArea, record.Dpi));
    }

    private void ResizeFromGrip()
    {
        var area = Screen.FromRectangle(initialBounds).WorkingArea;
        var p = Pointer;
        var frame = initialBounds;
        frame.Width = Math.Min(area.Right - frame.X, frame.Width + p.X - gripStart.X);
        frame.Height = Math.Min(area.Bottom - frame.Y, frame.Height + p.Y - gripStart.Y);
        record.Bounds = CardGeometry.Fit(frame, area, record.Dpi);
        CardDesktop.Place(this, record.Bounds);
        ScheduleSave();
    }

    private void Zoom(double factor)
    {
        int w = (int)Math.Round(record.Width * factor), h = (int)Math.Round(record.Height * factor);
        var area = Screen.FromRectangle(record.Bounds).WorkingArea;
        var frame = new PixelRect(record.X + (record.Width - w) / 2, record.Y + (record.Height - h) / 2, w, h);
        record.Bounds = CardGeometry.Fit(frame, area, record.Dpi);
        Fit();
        ScheduleSave();
    }

    private void ToggleDock(object sender, EventArgs e)
    {
        var area = Screen.FromRectangle(record.Bounds).WorkingArea;
        bool left = record.X + record.Width / 2 < area.X + area.Width / 2;
        SetDock(record.DockEdge != null ? null : left ? "left" : "right");
    }

    private void SetDock(string? edge)
    {
        hover.Stop();
        record.DockEdge = edge;
        Fit();
        ScheduleSave();
    }

    public void Feedback(string message, bool error = false)
    {
        if (closed) return;
        Message.Text = message;
        Message.Foreground = error ? (Theme.IsDark ? Brushes.LightSalmon : Brushes.Firebrick) : (Brush)Resources["Accent"];
        Toast.Visibility = Visibility.Visible;
        feedback.Stop();
        feedback.Interval = TimeSpan.FromSeconds(error ? 6 : 1.8);
        feedback.Start();
    }

    private void RecognizeClick(object sender, RoutedEventArgs e) => Recognize();

    public async void Recognize()
    {
        if (closed || png == null || !RecognizeButton.IsEnabled) return;
        RecognizeButton.IsEnabled = false;
        RecognizeButton.Content = "识别中";
        try
        {
            var result = (await LocalOcr.RecognizeAsync(png)).ReplaceLineEndings();
            if (closed) return;
            if (string.IsNullOrWhiteSpace(result)) { Feedback("没有识别到文字，请选择更清晰的区域。", true); return; }
            if (!Editor.Text.EndsWith(result, StringComparison.Ordinal))
                Editor.AppendText((Editor.Text.Length == 0 ? "" : Environment.NewLine) + result);
            Feedback("已识别文字");
        }
        catch (Exception error) { Feedback(error.Message, true); }
        finally
        {
            RecognizeButton.Content = "识别";
            RecognizeButton.IsEnabled = true;
        }
    }

    private void CopyClick(object sender, RoutedEventArgs e) => Copy(png != null);
    private void ExportClick(object sender, RoutedEventArgs e) => Export(png != null);

    private void Copy(bool image)
    {
        try
        {
            if (image) Clipboard.SetImage((BitmapSource)Preview.Source);
            else Clipboard.SetText(Editor.Text);
            Feedback(image ? "已复制图片" : "已复制文字");
        }
        catch (Exception) { Feedback("复制失败，请稍后重试。", true); }
    }

    private void Export(bool image)
    {
        try
        {
            var dialog = new SaveFileDialog
            {
                FileName = image ? "PaneFold 截图.png" : "PaneFold 浮笺.txt",
                Filter = image ? "PNG 图片|*.png" : "文本文件|*.txt",
                DefaultExt = image ? ".png" : ".txt"
            };
            if (dialog.ShowDialog(this) != true) return;
            if (image) File.WriteAllBytes(dialog.FileName, png!);
            else File.WriteAllText(dialog.FileName, Editor.Text);
            Feedback("导出成功");
        }
        catch (Exception) { Feedback("无法导出，请检查保存位置。", true); }
    }

    private static void Item(ContextMenu menu, string label, Action action, bool enabled = true)
    {
        var item = new MenuItem { Header = label, IsEnabled = enabled };
        item.Click += (_, _) => action();
        menu.Items.Add(item);
    }

    private void MoreClick(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu { PlacementTarget = (Button)sender };
        if (png != null)
        {
            Item(menu, "复制文字", () => Copy(false), Editor.Text.Length > 0);
            Item(menu, "导出文字…", () => Export(false), Editor.Text.Length > 0);
            menu.Items.Add(new Separator());
        }
        Item(menu, "放大卡片", () => Zoom(1.2));
        Item(menu, "缩小卡片", () => Zoom(1 / 1.2));
        menu.Items.Add(new Separator());
        Item(menu, "删除卡片…", Delete);
        menu.IsOpen = true;
    }

    private void Delete()
    {
        if (MessageBox.Show(this, "本机保存的内容将一并删除，无法撤销。", "删除这张浮笺？",
            MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes) return;
        try { store.Delete(record.Id); shelf.Remove(this); }
        catch (Exception) { Feedback("未能完整删除，请重试。", true); }
    }

    private void ScheduleSave()
    {
        if (closed) return;
        dirty = true;
        saving.Stop();
        saving.Start();
    }

    public void Flush()
    {
        saving.Stop();
        if (closed || !dirty) return;
        record.Text = Editor.Text;
        try
        {
            store.Save(record, pendingImage ? png : null);
            dirty = pendingImage = false;
        }
        catch (Exception) { Feedback("本次修改未保存，请检查本机存储空间。", true); }
    }

    public void Shutdown()
    {
        closed = true;
        saving.Stop();
        feedback.Stop();
        hover.Stop();
        Close();
    }
}
