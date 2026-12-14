using System.Runtime.CompilerServices;

namespace PaneFold;

internal static class EngineTests
{
    private static readonly Display Main = new("main", new(0, 0, 1440, 900), new(0, 0, 1440, 860), 96, true);
    private static readonly Display Left = new("left", new(-1600, -400, 1600, 900), new(-1540, -400, 1540, 900), 144, false);
    private static readonly Arrangement Columns = new(1, 8, 60, true);

    public static void Run()
    {
        MultipleDisplays();
        Selection();
        Rollback();
        Adaptation();
        Cancellation();
        InterruptedMove();
        RejectedSwap();
    }

    private static void Check(bool condition, [CallerArgumentExpression(nameof(condition))] string? expression = null)
    {
        if (!condition) throw new InvalidOperationException($"Engine test failed: {expression}");
    }

    private static DesktopWindow Window(int handle, int x = 20, string app = "editor") =>
        new(new(handle, app == "editor" ? 41 : 42), app, app, "", new(x, 90, 500, 370), false, false, true);

    private static void MultipleDisplays()
    {
        var a = Window(1);
        var b = Window(2);
        var c = Window(3, -1200);
        var d = Window(4, -340); // Straddles the boundary, majority on the left.
        var desk = new FakeDesktop(a, c, b, d);
        Check(desk.Run(Intent.Inspect).Snapshot.Windows.All(w => w.Title == ""));
        Check(desk.Run(Intent.Inspect, titles: true).Snapshot.Windows.All(w => w.Title.Length > 0));
        Check(desk.Moves.Count == 0);
        desk.Run();
        Check(desk[a].Frame == new Box(8, 8, 708, 844) && desk[b].Frame == new Box(724, 8, 708, 844));
        Check(desk[c].Frame == new Box(-1528, -388, 752, 876) && desk[d].Frame == new Box(-764, -388, 752, 876));

        // Z-order and keyboard focus change, but the layout order does not.
        desk.Moves.Clear();
        desk.Windows.Reverse();
        desk.Foreground = a.Id;
        desk.Run();
        desk.Run(Intent.Swap, direction: Direction.Left); // Never swap onto the adjacent monitor.
        Check(desk.Moves.Count == 0);
        desk.Run(Intent.Swap, direction: Direction.Right);
        Check(desk[a].Frame.X == 724 && desk[b].Frame.X == 8);
        Check(desk.Moves.Count == 2 && desk.Moves.All(id => id == a.Id || id == b.Id));

        desk.Moves.Clear();
        desk.Windows.Remove(desk[c]);
        desk.Run();
        Check(desk.Moves.SequenceEqual([d.Id]));
        Check(desk[d].Frame == new Box(-1528, -388, 1516, 876));
        Check(desk[b].Frame.X == 8 && desk[a].Frame.X == 724);

        // While dragging, do not snap. On release, refill both groups and
        // append the arrival after the existing occupant, even if it has focus.
        desk.Moves.Clear();
        desk.Windows.Reverse();
        desk.Dragging = true;
        desk[a] = desk[a] with { Frame = new(-900, 30, 500, 300) };
        desk.Run();
        Check(desk.Moves.Count == 0);
        desk.Dragging = false;
        desk.Run();
        Check(desk[b].Frame == new Box(8, 8, 1424, 844));
        Check(desk[d].Frame.X == -1528 && desk[a].Frame.X == -764);

        // DPI and taskbar changes invalidate only the affected screen.
        desk.Moves.Clear();
        desk.Displays = [Main, Left with { Dpi = 192, Work = new(-1600, -320, 1600, 820) }];
        desk.Run();
        Check(desk.Moves.Count == 2 && !desk.Moves.Contains(b.Id));
        Check(desk[d].Frame == new Box(-1584, -304, 776, 788));
    }

    private static void Selection()
    {
        var first = Window(1);
        var second = Window(2) with { Minimized = true };
        var sibling = Window(3) with { Minimized = true };
        var other = Window(4);
        var desk = new FakeDesktop(first, second, sibling, other);
        var picked = new[] { first, second }.ToDictionary(w => w.Id, w => w.AppKey);
        Check(desk.Run(Intent.Confirm, selected: new()).Pending);
        Check(!desk.Run(Intent.Confirm, picked).Pending);
        Check(desk.Restores.SequenceEqual([second.Id]) && desk.Waits >= 2);
        Check(desk[sibling] == sibling && desk[other] == other);
        Check(desk[first].Frame.Width == 708 && !desk[second].Minimized);

        desk[second] = desk[second] with { Minimized = true };
        desk.Run(Intent.Automatic, picked);
        desk.Run(Intent.Arrange, picked);
        Check(desk.Restores.Count == 1 && desk[second].Minimized && desk[first].Frame.Width == 1424);

        // The same HWND on a different desktop is temporarily unavailable.
        // Only a confirmed closure may be removed from an active selection.
        desk.Windows.Remove(desk[second]);
        desk.OffDesktop.Add(second.Id);
        desk.Moves.Clear();
        Check(desk.Run(Intent.Automatic, picked).Pending && desk.Moves.Count == 0);
        desk.OffDesktop.Clear();
        Check(desk.Run(Intent.Confirm, picked).Pending);
        Check(desk.Run(Intent.Automatic, picked).Closed!.SequenceEqual([second.Id]));
        desk.Windows.Add(second with { AppKey = "different" });
        Check(desk.Run(Intent.Confirm, picked).Pending && desk.Restores.Count == 1);

        var excluded = Window(5, app: "excluded");
        var fixedWindow = Window(6) with { Resizable = false };
        desk = new FakeDesktop(first, excluded, fixedWindow, sibling);
        desk.Excluded.Add(excluded.AppKey);
        desk.Run(Intent.Arrange);
        Check(desk.Moves.SequenceEqual([first.Id]) && desk.Restores.Count == 0);
        Check(desk[first].Frame.Width == 1424 && desk[fixedWindow] == fixedWindow && desk[excluded] == excluded);
    }

    private static void Rollback()
    {
        var a = Window(1) with { Maximized = true };
        var b = Window(2);
        var c = Window(3, -900);
        var desk = new FakeDesktop(a, b, c) { Refused = b.Id };
        var report = desk.Run(Intent.Arrange);
        Check(!string.IsNullOrEmpty(report.Detail) && desk.Reverted.SequenceEqual([a.Id]));
        Check(desk[a] == a && desk[b] == b && desk[c].Frame.Width == 1516);
        desk.Moves.Clear();
        desk.Run();
        Check(desk.Moves.Count == 0); // Do not continuously retry a rejected write.
        desk.Refused = null;
        desk.Run(Intent.Arrange);
        Check(!desk[a].Maximized && desk[a].Frame.Width == 708 && desk[b].Frame.Width == 708);
    }

    private static void Adaptation()
    {
        var a = Window(1);
        var b = Window(2);
        var c = Window(3);
        var settings = new Arrangement(4, 8, 68, true);
        var desk = new FakeDesktop(a, b, c);
        desk.Minimums[b.Id] = new(600, 502);
        desk.Run(Intent.Arrange, settings: settings);
        Check(desk[a].Frame == new Box(616, 8, 816, 844));
        Check(desk[b].Frame == new Box(8, 8, 600, 502));
        Check(desk[c].Frame == new Box(8, 518, 600, 334));
        desk.Moves.Clear();
        desk.Run(Intent.Arrange, settings: settings);
        Check(desk.Moves.Count == 0); // Reuse the adapted result on unchanged inputs.
        desk.Windows.Remove(desk[b]);
        desk.Run(settings: settings);
        Check(desk[a].Frame.Width == 963); // Return to the preferred split.

        desk = new FakeDesktop(a, b, c);
        desk.Minimums[b.Id] = new(600, 502);
        desk.Run(Intent.Arrange, settings: settings with { SmartFit = false });
        Check(desk[a] == a && desk[b] == b && desk[c] == c && desk.Reverted.Count == 3);
    }

    private static void Cancellation()
    {
        var desk = new FakeDesktop(Window(1), Window(2), Window(3, -800));
        using var cancellation = new CancellationTokenSource();
        desk.AfterMove = cancellation.Cancel;
        try
        {
            desk.Run(token: cancellation.Token);
            throw new InvalidOperationException("Expected cancellation during placement.");
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        Check(desk.Moves.Count == 1 && desk.Reverted.Count == 0);
    }

    private static void RejectedSwap()
    {
        var a = Window(1);
        var b = Window(2);
        var desk = new FakeDesktop(a, b) { Foreground = a.Id };
        desk.Run();
        var left = desk[a].Frame;
        var right = desk[b].Frame;
        desk.Refused = a.Id;
        desk.Run(Intent.Swap, direction: Direction.Right);
        Check(desk[a].Frame == left && desk[b].Frame == right);
        desk.Refused = null;
        desk.Run(Intent.Swap, direction: Direction.Right);
        Check(desk[a].Frame == right && desk[b].Frame == left);
    }

    private static void InterruptedMove()
    {
        var a = Window(1);
        var desk = new FakeDesktop(a, Window(2));
        var dragged = new Box(-1200, -90, 410, 330);
        // A complete drag can happen between sending a move and its readback.
        desk.OnNextWait = () => desk[a] = desk[a] with { Frame = dragged };
        desk.Run(Intent.Arrange);
        Check(desk[a].Frame == dragged && !desk.Reverted.Contains(a.Id));
    }

    private sealed class FakeDesktop(params DesktopWindow[] initial) : IDesktop
    {
        public Display[] Displays = [Main, Left];
        public readonly List<DesktopWindow> Windows = [.. initial];
        public readonly HashSet<WindowId> OffDesktop = [];
        public readonly HashSet<string> Excluded = [];
        public readonly Dictionary<WindowId, Minimum> Minimums = [];
        public readonly List<WindowId> Moves = [], Restores = [], Reverted = [];
        public WindowId? Refused, Foreground;
        public bool Dragging;
        public int Waits;
        public Action? AfterMove, OnNextWait;
        private Engine? engine;

        public DesktopWindow this[DesktopWindow window]
        {
            get => Windows.Single(w => w.Id == window.Id);
            set => Windows[Windows.FindIndex(w => w.Id == window.Id)] = value;
        }

        public Report Run(Intent intent = Intent.Automatic, Dictionary<WindowId, string>? selected = null,
                          bool titles = false, Direction direction = default, Arrangement? settings = null,
                          CancellationToken token = default) =>
            (engine ??= new(this)).Run(new(intent, settings ?? Columns, Excluded, selected, titles, direction), token);

        public DesktopSnapshot Read(bool includeTitles) =>
            new(Displays, Windows.Select(w => w with { Title = includeTitles ? "document" : "" }).ToArray(), Foreground, Dragging);
        public bool IsDragging() => Dragging;
        public bool IsAlive(WindowId id) => Windows.Any(w => w.Id == id) || OffDesktop.Contains(id);

        public bool Restore(DesktopWindow window)
        {
            Restores.Add(window.Id);
            this[window] = this[window] with { Minimized = false };
            return true;
        }

        public bool Move(DesktopWindow window, Box target)
        {
            Moves.Add(window.Id);
            if (window.Id == Refused) return false;
            var minimum = Minimums.GetValueOrDefault(window.Id);
            this[window] = window with
            {
                Maximized = false,
                Frame = target with { Width = Math.Max(minimum.Width, target.Width), Height = Math.Max(minimum.Height, target.Height) }
            };
            AfterMove?.Invoke();
            return true;
        }

        public bool Revert(DesktopWindow original)
        {
            Reverted.Add(original.Id);
            this[original] = original;
            return true;
        }

        public void Wait(CancellationToken token)
        {
            token.ThrowIfCancellationRequested();
            Waits++;
            OnNextWait?.Invoke();
            OnNextWait = null;
        }
    }
}
