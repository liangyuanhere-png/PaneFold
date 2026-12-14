using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Threading;
using System.Windows.Threading;

namespace PaneFold;

internal sealed record Exclusion(string Key, string Name);

internal sealed class WindowChoice(DesktopWindow window, string title, string badge,
    bool initial, Action<DesktopWindow, bool> update) : INotifyPropertyChanged
{
    internal WindowId Id => window.Id;
    public string AppName => window.AppName;
    public string Title => title;
    public string Badge => badge;
    public bool Selectable => window.Resizable;
    public bool Selected
    {
        get => field;
        set
        {
            if (field == value || (value && !Selectable)) return;
            field = value;
            update(window, value);
            PropertyChanged?.Invoke(this, new(nameof(Selected)));
        }
    } = initial;
    public event PropertyChangedEventHandler? PropertyChanged;
}

internal sealed class PanelModel : INotifyPropertyChanged, IDisposable
{
    private readonly DesktopWorker worker = new();
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(850) };
    private readonly DispatcherTimer debounce = new() { Interval = TimeSpan.FromMilliseconds(210) };
    private readonly Dictionary<WindowId, string> selection = new();
    private readonly Preferences prefs;
    private readonly CardShelf cards;
    private CancellationTokenSource? current;
    private bool visible, pending, disposed, batch, pickerLoaded;
    private string frontKey = "", notice = "", saveIssue = "";
    private WindowId? frontId;
    private readonly Action quit;

    public event PropertyChangedEventHandler? PropertyChanged;
    private void Notify(string property = "") => PropertyChanged?.Invoke(this, new(property));

    public PanelModel(Action quit)
    {
        this.quit = quit;
        prefs = Preferences.Load(out notice);
        cards = new CardShelf(message => { CardNotice = message; Notify(nameof(CardNotice)); }, () => Notify());
        timer.Tick += (_, _) =>
        {
            if (current != null || debounce.IsEnabled || Capturing) return;
            if (Active || visible) Submit(Active ? Intent.Automatic : Intent.Inspect);
            else RememberForeground();
        };
        debounce.Tick += (_, _) =>
        {
            debounce.Stop();
            if (Active) Submit(Intent.Arrange);
            else if (visible) Refresh();
        };
    }

    public void Start()
    {
        cards.Restore();
        RememberForeground();
        timer.Start();
        pending = Specific;
        if (Specific) notice = "请重新勾选要排列的窗口。";
        Submit(Active ? Intent.Arrange : Intent.Inspect);
    }

    private void RememberForeground()
    {
        var hwnd = DesktopNative.GetForegroundWindow();
        if (hwnd != 0 && DesktopNative.GetWindowThreadProcessId(hwnd, out int pid) != 0 && pid != Environment.ProcessId)
            frontId = new(hwnd, pid);
    }

    public void PanelVisible(bool value)
    {
        visible = value;
        pickerLoaded = false;
        if (value)
        {
            if (current == null) Refresh();
        }
        else { Choices = []; Notify(nameof(Choices)); }
        Notify(nameof(MissingCount));
        Notify(nameof(CanArrange));
    }

    public void DisplaysChanged()
    {
        if (disposed) return;
        cards.DisplaysChanged();
        Cancel();
        debounce.Stop();
        debounce.Start();
    }

    public bool Enabled
    {
        get => prefs.Enabled;
        set { if (value != Enabled) { prefs.Enabled = value; ConfigChanged(); } }
    }
    public int Gap
    {
        get => prefs.Gap;
        set { if (value != Gap) { prefs.Gap = Math.Clamp(value, 0, 32); ConfigChanged(); } }
    }
    public int Ratio
    {
        get => prefs.Ratio;
        set { if (value != Ratio) { prefs.Ratio = Math.Clamp(value, 40, 75); ConfigChanged(); } }
    }
    public int Layout
    {
        get => prefs.Layout;
        set { if (value != Layout) { prefs.Layout = Math.Clamp(value, 0, 4); ConfigChanged(); } }
    }
    public bool SmartFit
    {
        get => prefs.SmartFit;
        set { if (value != SmartFit) { prefs.SmartFit = value; ConfigChanged(); } }
    }
    public bool LoginEnabled
    {
        get => field;
        set
        {
            if (value == field) return;
            try { Preferences.LoginEnabled = value; }
            catch (Exception) { notice = "无法更改登录启动设置，请检查当前账户的权限。"; }
            field = Preferences.LoginEnabled;
            Notify();
        }
    } = Preferences.LoginEnabled;
    public bool Specific
    {
        get => prefs.Specific;
        set
        {
            if (value == prefs.Specific) return;
            prefs.Specific = value;
            saveIssue = prefs.Save() ? "" : "设置保存失败，请检查本地文件权限。";
            pending = value;
            pickerLoaded = false;
            Choices = [];
            notice = "";
            Cancel();
            debounce.Stop();
            Submit(Active ? Intent.Arrange : Intent.Inspect);
            Notify();
        }
    }
    public string Status => Busy ? "正在处理窗口…" : Specific && SelectedCount == 0 ? "等待选择窗口" :
        Specific && pending ? "等待确认排列" : Enabled ? "自动排列" : "已暂停";
    public bool Busy { get; private set; }
    public bool Active => Enabled && (!Specific || (!pending && selection.Count > 0));
    public bool CanArrange => !Busy && !Capturing && (!Specific || (pickerLoaded && SelectedCount > 0));
    public bool CanExclude => frontKey.Length != 0;
    public bool FrontExcluded => prefs.Excluded.ContainsKey(frontKey);
    public string FrontApp { get; private set; } = "";
    public string Detail => saveIssue.Length > 0 ? saveIssue : notice;
    public string DisplayInfo { get; private set; } = "";
    public string ShortcutWarning { get; set; } = "";
    public string CardNotice { get; private set; } = "";
    public bool Capturing => cards.Capturing;
    public int CardCount => cards.Count;
    public bool CardsHidden => cards.Hidden;
    public int SelectedCount => selection.Count;
    public int MissingCount => pickerLoaded ? selection.Keys.Count(id => !Choices.Any(c => c.Id == id && c.Selectable)) : 0;
    public IReadOnlyList<WindowChoice> Choices { get; private set; } = [];
    private Exclusion[]? exclusions;
    public IReadOnlyList<Exclusion> Exclusions => exclusions ??= prefs.Excluded
        .Select(p => new Exclusion(p.Key, p.Value)).OrderBy(e => e.Name).ToArray();

    public void ToggleExclusion()
    {
        if (!CanExclude) return;
        if (FrontExcluded) { RemoveExclusion(frontKey); return; }
        prefs.Excluded[frontKey] = FrontApp;
        exclusions = null;
        pickerLoaded = false;
        foreach (var id in selection.Where(p => p.Value == frontKey).Select(p => p.Key).ToList()) selection.Remove(id);
        Choices = [];
        ConfigChanged();
    }
    public void RemoveExclusion(string key)
    {
        if (!prefs.Excluded.Remove(key)) return;
        exclusions = null;
        ConfigChanged();
    }

    private void ConfigChanged()
    {
        Cancel();
        saveIssue = prefs.Save() ? "" : "设置保存失败，请检查本地文件权限。";
        notice = "";
        Notify();
        debounce.Stop();
        debounce.Start();
    }

    private void SelectionChanged(DesktopWindow window, bool selected)
    {
        if (selected) selection[window.Id] = window.AppKey;
        else selection.Remove(window.Id);
        if (!batch) MarkPending();
    }
    private void MarkPending()
    {
        Cancel();
        pending = true;
        notice = "";
        Notify();
    }
    public void SelectAll()
    {
        batch = true;
        foreach (var choice in Choices) if (choice.Selectable) choice.Selected = true;
        batch = false;
        MarkPending();
    }
    public void ClearSelection()
    {
        batch = true;
        foreach (var choice in Choices) choice.Selected = false;
        batch = false;
        selection.Clear();
        MarkPending();
    }
    public void RemoveMissing()
    {
        if (!pickerLoaded) return;
        foreach (var id in selection.Keys.Where(id => !Choices.Any(c => c.Id == id && c.Selectable)).ToList())
            selection.Remove(id);
        MarkPending();
    }
    public void Arrange()
    {
        if (CanArrange) Submit(Specific ? Intent.Confirm : Intent.Arrange);
    }
    public void Refresh()
    {
        if (!Busy) Submit(Intent.Inspect);
    }
    public void Shortcut(int index)
    {
        if (Capturing) return;
        if (index == 5) { Enabled = !Enabled; return; }
        if (index is 6 or 7) { Capture(index == 7); return; }
        if (index == 8) { NewNote(); return; }
        if (index == 9) { ToggleCards(); return; }
        if (index < 5) Layout = index;
        if (Specific && (pending || SelectedCount == 0)) return;
        if (index < 5) Submit(Intent.Arrange);
        else Submit(Intent.Swap, (Direction)(index - 10));
    }
    public void NewNote() { CardNotice = ""; cards.NewNote(); }
    public void ToggleCards() => cards.ToggleVisibility();
    public void Capture(bool recognize)
    {
        Cancel();
        debounce.Stop();
        CardNotice = "";
        cards.Capture(recognize);
    }
    public void Quit()
    {
        Dispose();
        quit();
    }

    private void Cancel()
    {
        current?.Cancel();
        current = null;
        Busy = false;
    }

    private async void Submit(Intent intent, Direction direction = default)
    {
        if (disposed || Capturing) return;
        if (intent != Intent.Inspect) debounce.Stop();
        Cancel();
        using var work = new CancellationTokenSource();
        current = work;
        Busy = intent is Intent.Confirm or Intent.Swap or Intent.Arrange;
        if (Busy) Notify();
        var request = new Request(intent, new(Layout, Gap, Ratio, SmartFit), new(prefs.Excluded.Keys),
            Specific ? new(selection) : null, visible && Specific, direction);
        try
        {
            var result = await worker.Run(request, work.Token);
            if (work.IsCancellationRequested) return;
            if (result.Closed != null) foreach (var id in result.Closed) selection.Remove(id);
            if (result.Pending || intent == Intent.Confirm) pending = result.Pending;
            if (result.Detail != null) notice = result.Detail;
            UpdateSnapshot(result.Snapshot, request.Titles);
        }
        catch (OperationCanceledException) { }
        catch (Exception ex)
        {
            if (work.IsCancellationRequested) return;
            if (intent == Intent.Confirm) pending = true;
            notice = ex is InvalidOperationException ? ex.Message : "暂时无法排列窗口，请稍后刷新。";
        }
        finally
        {
            if (current == work)
            {
                current = null;
                Busy = false;
                if (visible || intent != Intent.Automatic || pending) Notify();
                else Notify(nameof(Status));
            }
        }
    }

    private void UpdateSnapshot(DesktopSnapshot snapshot, bool hasTitles)
    {
        DisplayInfo = snapshot.Displays.Length > 1 ? $"{snapshot.Displays.Length} 台显示器 · 各屏独立排列" : "";
        frontId = snapshot.Foreground ?? frontId;
        var front = snapshot.Windows.FirstOrDefault(w => w.Id == frontId) ??
                    snapshot.Windows.FirstOrDefault(w => !w.Minimized);
        frontKey = front?.AppKey ?? "";
        FrontApp = front?.AppName ?? "";
        if (!visible || !Specific || !hasTitles) return;
        pickerLoaded = true;
        var rows = snapshot.Windows.Where(w => !prefs.Excluded.ContainsKey(w.AppKey)).ToArray();
        var duplicates = rows.GroupBy(w => (w.AppKey, w.Title)).Where(g => g.Count() > 1)
            .SelectMany(g => g.OrderBy(w => w.Id.Handle).Select((w, i) => (w.Id, Number: i + 1)))
            .ToDictionary(p => p.Id, p => p.Number);
        var choices = rows.Select(w =>
        {
            var owner = Tiling.Owner(w.Frame, snapshot.Displays);
            var labels = new List<string>();
            if (snapshot.Displays.Length > 1 && owner != null) labels.Add($"屏幕 {Array.IndexOf(snapshot.Displays, owner) + 1}");
            if (!w.Resizable) labels.Add("不可调整");
            else if (w.Minimized) labels.Add("最小化");
            else if (w.Maximized) labels.Add("最大化");
            string title = w.Title.Length > 0 ? w.Title : "无标题";
            if (duplicates.TryGetValue(w.Id, out int n)) title += $" ({n})";
            return new WindowChoice(w, title, string.Join(" · ", labels),
                selection.TryGetValue(w.Id, out var app) && w.AppKey == app, SelectionChanged);
        }).ToArray();
        if (choices.Length != Choices.Count || choices.Where((c, i) => Choices[i].Id != c.Id ||
            Choices[i].Title != c.Title || Choices[i].Badge != c.Badge || Choices[i].Selected != c.Selected).Any())
            Choices = choices;
    }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        timer.Stop();
        debounce.Stop();
        Cancel();
        worker.Dispose();
        LocalOcr.Stop();
        cards.Dispose();
    }
}
