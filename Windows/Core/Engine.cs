namespace PaneFold;

public interface IDesktop
{
    DesktopSnapshot Read(bool includeTitles);
    bool IsAlive(WindowId id);
    bool IsDragging();
    bool Restore(DesktopWindow window);
    bool Move(DesktopWindow window, Box target);
    bool Revert(DesktopWindow original);
    void Wait(CancellationToken token);
}

public enum Intent { Inspect, Automatic, Arrange, Confirm, Swap }

public sealed record Request(Intent Intent, Arrangement Settings, HashSet<string> Excluded,
    Dictionary<WindowId, string>? Selected = null, bool Titles = false, Direction Direction = default);

public sealed record Report(DesktopSnapshot Snapshot, string? Detail = null, bool Pending = false,
    WindowId[]? Closed = null);

// Each instance is owned by one worker. Only immutable snapshots cross over to the UI.
// Remember both successful and failed groups: do not keep moving an uncooperative
// application on every poll, or disturb the other screen when just one changes.
public sealed class Engine(IDesktop desktop)
{
    private sealed record Group(Display Display, Arrangement Settings, WindowId[] Order,
                                LayoutResult Placement, string? Notice, bool Failed = false);
    private Dictionary<string, Group> groups = new();
    private static readonly string[] Names = ["网格", "分列", "分行", "左主窗", "右主窗"];

    public Report Run(Request request, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var snapshot = desktop.Read(request.Titles);
        if (request.Intent == Intent.Inspect) return new(snapshot);
        bool confirm = request.Intent == Intent.Confirm;
        bool automatic = request.Intent == Intent.Automatic;
        if (snapshot.Dragging)
            return new(snapshot, automatic ? null : "请松开鼠标后重试。", confirm);
        var closed = new List<WindowId>();
        var picked = request.Selected;
        bool Included(DesktopWindow w) => !request.Excluded.Contains(w.AppKey)
            && (picked == null || (picked.TryGetValue(w.Id, out var app) && w.AppKey == app));
        if (picked != null)
        {
            if (picked.Count == 0) return new(snapshot, "请先勾选窗口。", true);
            var available = snapshot.Windows.Where(w => w.Resizable && Included(w)).ToDictionary(w => w.Id);
            foreach (var id in picked.Keys.Except(available.Keys))
            {
                if (!confirm && !desktop.IsAlive(id)) closed.Add(id);
                else return new(snapshot, "部分窗口不可用或已离开当前桌面，请刷新后核对勾选。", true);
            }
            if (confirm)
            {
                foreach (var window in available.Values.Where(w => w.Minimized))
                {
                    token.ThrowIfCancellationRequested();
                    if (!desktop.Restore(window))
                        return new(snapshot, $"无法恢复「{window.AppName}」，请手动展开后重试。", true);
                }
                // A restored HWND may still be animating or changing monitor.
                for (int attempt = 0; ; attempt++)
                {
                    desktop.Wait(token);
                    var check = desktop.Read(request.Titles);
                    var live = check.Windows.Where(w => Included(w) && w.Resizable && !w.Minimized)
                        .ToDictionary(w => w.Id);
                    snapshot = check;
                    if (check.Dragging || attempt == 8)
                        return new(snapshot, "窗口尚未就绪，请松开鼠标并重新确认排列。", true);
                    if (live.Count == picked.Count && live.All(p => available.TryGetValue(p.Key, out var old)
                        && !old.Minimized && old.Frame.Near(p.Value.Frame)
                        && Tiling.Owner(p.Value.Frame, check.Displays) != null)) break;
                    available = live;
                }
            }
        }

        var candidates = snapshot.Windows.Where(w => Included(w) && !w.Minimized && w.Resizable)
            .ToDictionary(w => w.Id);
        var byDisplay = candidates.Values.ToLookup(w => Tiling.Owner(w.Frame, snapshot.Displays)?.Id);
        var next = new Dictionary<string, Group>();
        var messages = new List<string>();
        bool swapped = false;
        for (int index = 0; index < snapshot.Displays.Length; index++)
        {
            token.ThrowIfCancellationRequested();
            var display = snapshot.Displays[index];
            var ids = byDisplay[display.Id].Select(w => w.Id).ToArray();
            if (ids.Length == 0) continue;
            groups.TryGetValue(display.Id, out var prior);
            var order = prior == null ? ids : prior.Order.Intersect(ids).Union(ids).ToArray();
            bool same = prior != null && prior.Display == display && prior.Settings == request.Settings &&
                        prior.Order.SequenceEqual(order);
            var beforeSwap = order;
            bool swap = request.Intent == Intent.Swap;
            int source = snapshot.Foreground is { } active ? Array.IndexOf(order, active) : -1;
            if (swap && source >= 0)
            {
                var frames = same ? prior!.Placement.Frames : order.Select(id => candidates[id].Frame).ToArray();
                int target = Tiling.Neighbor(frames, source, request.Direction);
                if (target >= 0)
                {
                    order = order.ToArray();
                    (order[source], order[target]) = (order[target], order[source]);
                    swap = false;
                    same = false;
                    swapped = true;
                }
            }
            if (swap)
            {
                if (prior != null) next.Add(display.Id, prior);
                continue;
            }
            Group group;
            if (automatic && same) group = prior!;
            else
            {
                var actual = order.Select(id => candidates[id]).ToArray();
                group = Place(display, request.Settings, actual, same ? prior!.Placement : null, token);
                if (request.Intent == Intent.Swap && group.Failed)
                    group = prior != null && prior.Order.SequenceEqual(beforeSwap)
                        ? prior with { Notice = group.Notice }
                        : group with { Order = beforeSwap };
            }
            next.Add(display.Id, group);
            if (group.Notice != null) messages.Add($"屏幕 {index + 1} · {group.Notice}");
        }
        if (request.Intent == Intent.Swap && !swapped) return new(snapshot, "该方向没有同屏相邻窗口。");
        token.ThrowIfCancellationRequested();
        groups = next;
        if (!automatic && picked == null)
        {
            var fixedSize = snapshot.Windows.Where(w => Included(w) && !w.Resizable && !w.Minimized)
                .Select(w => w.AppName).Distinct().ToArray();
            if (fixedSize.Length > 0) messages.Add("跳过不可调节窗口 · " + string.Join("、", fixedSize));
        }
        if (next.Count == 0) messages.Add("当前没有可排列的窗口。");
        return new(snapshot, string.Join("  ", messages), Closed: closed.ToArray());
    }

    private Group Place(Display screen, Arrangement settings, DesktopWindow[] originals,
                        LayoutResult? cached, CancellationToken token)
    {
        var keys = originals.Select(w => w.Id).ToArray();
        var preferred = new LayoutResult(settings.Layout, Tiling.Frames(screen.Work, keys.Length,
            settings.Layout, screen.Pixels(settings.Gap), settings.Ratio));
        var plan = cached ?? preferred;
        var minima = new Minimum[keys.Length];
        var expected = originals.ToArray();
        Group Failure(string message) => new(screen, settings, keys, preferred, message, Failed: true);
        if (plan.Frames.Length != keys.Length) return Failure("可用区域不足。");

        DesktopWindow[]? ReadCurrent()
        {
            token.ThrowIfCancellationRequested();
            var current = desktop.Read(false);
            if (current.Dragging || !current.Displays.Contains(screen)) return null;
            var windows = current.Windows.ToDictionary(w => w.Id);
            if (originals.Any(w => !windows.TryGetValue(w.Id, out var now) || now.AppKey != w.AppKey ||
                             !now.Resizable || now.Minimized)) return null;
            return keys.Select(id => windows[id]).ToArray();
        }
        bool Unchanged(DesktopWindow[] current) =>
            current.Select((w, i) => w.Frame.Near(expected[i].Frame) && w.Maximized == expected[i].Maximized).All(v => v);
        Group RollBack(string message)
        {
            var live = ReadCurrent();
            if (live == null) return Failure(message + " 桌面已变化。");
            bool ok = true;
            for (int i = originals.Length - 1; i >= 0; i--)
            {
                token.ThrowIfCancellationRequested();
                if (live[i].Frame.Near(originals[i].Frame) && originals[i].Maximized == live[i].Maximized) continue;
                if (desktop.IsDragging() || !live[i].Frame.Near(expected[i].Frame) ||
                    live[i].Maximized != expected[i].Maximized || !desktop.Revert(originals[i])) ok = false;
            }
            return Failure(message + (ok ? " 已尝试还原。" : " 部分窗口未能还原。"));
        }

        for (int pass = 0; pass < 6; pass++)
        {
            var before = ReadCurrent();
            if (before == null || !Unchanged(before)) return Failure("窗口位置已变化，请重试。");
            var refused = new List<string>();
            bool moved = false;
            for (int i = 0; i < originals.Length; i++)
            {
                token.ThrowIfCancellationRequested();
                if (!before[i].Maximized && before[i].Frame.Near(plan.Frames[i])) continue;
                if (desktop.IsDragging()) return Failure("检测到手动操作，已停止排列。");
                if (!desktop.Move(before[i], plan.Frames[i])) refused.Add(before[i].AppName);
                moved = true;
            }
            if (moved)
            {
                desktop.Wait(token);
                var after = ReadCurrent();
                if (after == null) return Failure("窗口或显示器已变化，请重试。");
                // A drag can begin and finish between two samples. Never adopt
                // an unrelated new position as one of our own writes.
                for (int i = 0; i < after.Length; i++)
                {
                    var observed = after[i].Frame;
                    if (observed.Near(before[i].Frame)) continue;
                    if (Math.Abs(observed.X - plan.Frames[i].X) > 3 ||
                        Math.Abs(observed.Y - plan.Frames[i].Y) > 3)
                        return Failure("窗口位置已变化，已停止排列。");
                }
                expected = after;
            }
            var failed = Enumerable.Range(0, keys.Length).Where(i =>
                expected[i].Maximized || !expected[i].Frame.Near(plan.Frames[i])).ToArray();
            if (failed.Length == 0)
            {
                string? notice = null;
                if (!plan.Frames.SequenceEqual(preferred.Frames))
                {
                    notice = $"已适配为{Names[plan.Layout]}";
                    if (plan.Layout is 3 or 4 && keys.Length > 1)
                        notice += $" {100.0 * plan.Frames[0].Width / (plan.Frames[0].Width + plan.Frames[1].Width):F0}%";
                }
                return new(screen, settings, keys, plan, notice);
            }
            if (refused.Count > 0)
                return RollBack("无法调整 " + string.Join("、", refused.Distinct()) + "。");
            // Require two consistent reads, with an anchor close to the requested
            // origin. A blocked move or a manual drag is not a size constraint.
            desktop.Wait(token);
            var verified = ReadCurrent();
            if (verified == null || !Unchanged(verified)) return Failure("窗口仍在变化，请稍后重试。");
            string issue = string.Join("、", failed.Select(i => originals[i].AppName).Distinct()) + " 尺寸受限。";
            if (!settings.SmartFit) return RollBack(issue);
            foreach (int i in failed)
            {
                var actual = verified[i].Frame;
                var wanted = plan.Frames[i];
                bool wide = actual.Width > wanted.Width + 2, tall = actual.Height > wanted.Height + 2;
                if (verified[i].Maximized || (!wide && !tall) ||
                    Math.Abs(actual.X - wanted.X) > 3 || Math.Abs(actual.Y - wanted.Y) > 3)
                    return RollBack(issue);
                minima[i] = new(Math.Max(minima[i].Width, wide ? actual.Width : 0),
                                Math.Max(minima[i].Height, tall ? actual.Height : 0));
            }
            var adapted = Tiling.Fit(screen, settings, minima);
            if (adapted == null || adapted.Frames.SequenceEqual(plan.Frames)) return RollBack(issue);
            plan = adapted;
        }
        return RollBack("无法在同一屏幕内适配。");
    }
}
