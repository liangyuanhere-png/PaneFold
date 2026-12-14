using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;
using Screen = System.Windows.Forms.Screen;
using PixelPoint = System.Drawing.Point;

namespace PaneFold;

internal sealed partial class TrayPanel : Window
{
    private readonly PanelModel model;
    private readonly RadioButton[] tiles = new RadioButton[5];
    private readonly Path[] previews = new Path[5];
    private nint handle;
    private PixelPoint anchor;
    private bool positioning;

    public TrayPanel(PanelModel model)
    {
        this.model = model;
        InitializeComponent();
        ApplyTheme();
        DataContext = model;
        string[] names = ["网格", "分列", "分行", "左主窗", "右主窗"];
        for (int i = 0; i < names.Length; i++)
        {
            var preview = previews[i] = new Path { Width = 48, Height = 32, StrokeThickness = 1.3 };
            var content = new StackPanel();
            content.Children.Add(preview);
            content.Children.Add(new TextBlock { Text = names[i], HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 4, 0, 0) });
            var button = tiles[i] = new RadioButton
            {
                Content = content, GroupName = "Layout", Style = (Style)Resources["LayoutChoice"],
                ToolTip = $"{names[i]}   Ctrl+Alt+Shift+{i + 1}"
            };
            preview.SetBinding(Path.StrokeProperty, new Binding(nameof(Foreground)) { Source = button });
            AutomationProperties.SetName(button, names[i]);
            int index = i;
            button.Click += (_, _) => model.Layout = index;
            Layouts.Children.Add(button);
        }
        foreach (var (name, key) in new[] {
            ("切换布局", "1–5"), ("同屏相邻窗口交换", "方向键"), ("暂停或恢复自动排列", "P"),
            ("区域截图", "S"), ("识别文字", "O"), ("新建浮笺", "N"), ("显示或隐藏全部浮笺", "H")
        })
        {
            var row = new DockPanel { Margin = new Thickness(0, 7, 0, 0) };
            row.Children.Add(new TextBlock { Text = name });
            var keys = new TextBlock { Text = "Ctrl + Alt + Shift + " + key, HorizontalAlignment = HorizontalAlignment.Right };
            keys.SetResourceReference(TextBlock.ForegroundProperty, "Muted");
            row.Children.Add(keys);
            ShortcutList.Children.Add(row);
        }

        model.PropertyChanged += ModelChanged;
        SizeChanged += (_, _) => AlignToTray();
        DpiChanged += (_, _) => Dispatcher.BeginInvoke(() =>
        {
            if (IsVisible) { LimitToScreen(); AlignToTray(); }
        });
        Deactivated += (_, _) => Hide();
        IsVisibleChanged += (_, _) =>
        {
            if (IsVisible)
            {
                SystemEvents.DisplaySettingsChanged += ScreenChanged;
                SystemEvents.UserPreferenceChanged += PreferencesChanged;
            }
            else
            {
                SystemEvents.DisplaySettingsChanged -= ScreenChanged;
                SystemEvents.UserPreferenceChanged -= PreferencesChanged;
            }
        };
        Closed += (_, _) => model.PropertyChanged -= ModelChanged;
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape) return;
            e.Handled = true;
            if (SettingsPage.IsVisible) ShowSettings(false);
            else Hide();
        };
    }

    private void ModelChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (IsVisible) UpdateControls(e.PropertyName);
    }

    private void UpdateControls(string? property = null)
    {
        All.IsChecked = !model.Specific;
        Specific.IsChecked = model.Specific;
        Scope.IsEnabled = !model.Busy;
        Empty.Text = model.Busy ? "正在读取窗口…" : "暂无可排列的窗口";
        Empty.Visibility = model.Choices.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        ExclusionLabel.Text = model.CanExclude && model.FrontApp.Length > 0 ? $"排除「{model.FrontApp}」" : "排除当前应用";
        NoExclusions.Visibility = model.Exclusions.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        CardCount.Visibility = CardToggle.Visibility = model.CardCount > 0 ? Visibility.Visible : Visibility.Collapsed;
        CardLabel.Text = model.CardsHidden ? "全部显示" : "全部隐藏";
        CardGlyph.Text = model.CardsHidden ? "\uE7B3" : "\uED1A";
        CaptureButton.IsEnabled = OcrButton.IsEnabled = !model.Capturing;

        if (property is not (null or "" or nameof(model.Layout) or nameof(model.Gap) or nameof(model.Ratio))) return;
        for (int i = 0; i < tiles.Length; i++)
        {
            tiles[i].IsChecked = model.Layout == i;
            previews[i].Opacity = model.Layout == i ? 1 : 0.72;
            // Use the real layout engine, at eight times the icon size for subpixel precision.
            var group = new GeometryGroup();
            foreach (var b in Tiling.Frames(new Box(0, 0, 384, 256), i == 0 ? 4 : 3, i, 19 + model.Gap / 2, model.Ratio))
                group.Children.Add(new RectangleGeometry(new Rect(b.X / 8d, b.Y / 8d, b.Width / 8d, b.Height / 8d), 2, 2));
            group.Freeze();
            previews[i].Data = group;
        }
    }

    private void ApplyTheme()
    {
        bool dark = Theme.IsDark;
        void Set(string name, string lightColor, string darkColor)
        {
            var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(dark ? darkColor : lightColor));
            brush.Freeze();
            Resources[name] = brush;
        }
        Set("Canvas", "#F3F6FC", "#141720");
        Set("Surface", "#FFFFFF", "#202531");
        Set("Line", "#D9E0EE", "#394254");
        Set("Segment", "#E5EAF3", "#272D3B");
        Set("Track", "#CDD4E0", "#414B60");
        Set("Ink", "#1B2130", "#EFF2FA");
        Set("Muted", "#555F73", "#ABB5C9");
        Set("Accent", "#1C52D8", "#91B5FF");
        Set("Soft", "#17245FE8", "#1D91B5FF");
    }

    public void OpenAt(int x, int y)
    {
        anchor = new PixelPoint(x, y);
        handle = new WindowInteropHelper(this).EnsureHandle();
        ApplyTheme();
        ShowSettings(false);
        UpdateControls();
        // GetDpiForWindow follows the HWND, not the pointer. Place the hidden
        // HWND on the requested monitor before computing the DIP limits.
        var work = Screen.FromPoint(anchor).WorkingArea;
        SetWindowPos(handle, 0, work.Left, work.Top, 0, 0, KeepSizeAndFocus);
        LimitToScreen();
        Show();
        Activate();
        UpdateLayout();
        AlignToTray();
    }

    private void LimitToScreen()
    {
        var work = Screen.FromPoint(anchor).WorkingArea;
        double scale = Math.Max(1, GetDpiForWindow(handle) / 96d);
        Width = Math.Min(424, Math.Floor(work.Width / scale));
        MaxHeight = Math.Min(795, Math.Floor(work.Height / scale));
        // On short displays, scroll the entire form with a single scrollbar.
        Picker.MaxHeight = MaxHeight < 710 ? double.PositiveInfinity : 198;
    }

    private void AlignToTray()
    {
        if (positioning || !IsVisible || handle == 0 || !GetWindowRect(handle, out var rect)) return;
        var work = Screen.FromPoint(anchor).WorkingArea;
        int width = rect.Right - rect.Left, height = rect.Bottom - rect.Top;
        int x = Math.Clamp(anchor.X - width / 2, work.Left, Math.Max(work.Left, work.Right - width));
        int y = anchor.Y >= work.Top + work.Height / 2 ? anchor.Y - height : anchor.Y;
        y = Math.Clamp(y, work.Top, Math.Max(work.Top, work.Bottom - height));
        if (x == rect.Left && y == rect.Top) return;
        positioning = true;
        try { SetWindowPos(handle, 0, x, y, 0, 0, KeepSizeAndFocus); }
        finally { positioning = false; }
    }

    private void ScreenChanged(object? sender, EventArgs e) => Dispatcher.BeginInvoke(() =>
    {
        if (IsVisible) { AlignToTray(); LimitToScreen(); }
    });

    private void PreferencesChanged(object? sender, UserPreferenceChangedEventArgs e) => Dispatcher.BeginInvoke(() =>
    {
        if (IsVisible) { ApplyTheme(); LimitToScreen(); AlignToTray(); }
    });

    private void ShowSettings(bool open)
    {
        SettingsPage.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
        MainPage.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
        SettingsTitle.Text = open ? "返回" : "设置";
        Body.ScrollToTop();
    }

    private void PickerWheel(object sender, MouseWheelEventArgs e)
    {
        // A nested ScrollViewer consumes wheel events even at its boundary.
        if (Body.ScrollableHeight <= 0 ||
            (e.Delta > 0 ? Picker.VerticalOffset > 0 : Picker.VerticalOffset < Picker.ScrollableHeight))
            return;
        e.Handled = true;
        Body.ScrollToVerticalOffset(Body.VerticalOffset - e.Delta * 0.4);
    }

    private void Settings(object sender, RoutedEventArgs e) => ShowSettings(!SettingsPage.IsVisible);
    private void SetScope(object sender, RoutedEventArgs e) => model.Specific = sender == Specific;
    private void ToggleExclusion(object sender, RoutedEventArgs e) => model.ToggleExclusion();
    private void RemoveExclusion(object sender, RoutedEventArgs e)
    {
        if (sender is Button { DataContext: Exclusion item }) model.RemoveExclusion(item.Key);
    }
    private void SelectAll(object sender, RoutedEventArgs e) => model.SelectAll();
    private void ClearSelection(object sender, RoutedEventArgs e) => model.ClearSelection();
    private void RemoveMissing(object sender, RoutedEventArgs e) => model.RemoveMissing();
    private void Refresh(object sender, RoutedEventArgs e) => model.Refresh();
    private void Arrange(object sender, RoutedEventArgs e) => model.Arrange();
    private void Quit(object sender, RoutedEventArgs e) => model.Quit();
    private void ToggleCards(object sender, RoutedEventArgs e) => model.ToggleCards();
    private void NewNote(object sender, RoutedEventArgs e) { Hide(); model.NewNote(); }
    private void Capture(object sender, RoutedEventArgs e)
    {
        Hide();
        Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, () => model.Capture(sender == OcrButton));
    }

    // A tray popup stays alive for the next activation, including after Alt+F4.
    protected override void OnClosing(CancelEventArgs e)
    {
        base.OnClosing(e);
        e.Cancel = true;
        Hide();
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RectPx { public int Left, Top, Right, Bottom; }
    private const uint KeepSizeAndFocus = 0x0001 | 0x0004 | 0x0010; // NOSIZE | NOZORDER | NOACTIVATE
    [DllImport("user32.dll")] private static extern uint GetDpiForWindow(nint hwnd);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(nint hwnd, out RectPx rect);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int width, int height, uint flags);
}
