using System;
using System.Linq;
using System.Runtime.CompilerServices;

namespace PaneFold;

internal static class GeometryTests
{
    private const int Grid = 0, Columns = 1, Rows = 2, LeftMain = 3, RightMain = 4;

    public static void Run()
    {
        Displays();
        Layouts();
        Adaptive();
        Neighbors();
    }

    private static void Check(bool condition, [CallerArgumentExpression(nameof(condition))] string? expression = null)
    {
        if (!condition) throw new InvalidOperationException($"Geometry test failed: {expression}");
    }

    private static void Displays()
    {
        // Bottom taskbar on primary, left taskbar on portrait, top taskbar above.
        var primary = new Display("main", new(0, 0, 1920, 1080), new(0, 0, 1920, 1040), 96, true);
        var left = new Display("left", new(-1440, -320, 1440, 2560), new(-1368, -320, 1368, 2560), 144, false);
        var above = new Display("above", new(0, -2160, 3840, 2160), new(0, -2064, 3840, 2064), 192, false);
        Display[] screens = [primary, left, above];
        Check(Tiling.Owner(new(-310, 100, 500, 400), screens) == left);
        Check(Tiling.Owner(new(-120, 100, 500, 400), screens) == primary);
        Check(Tiling.Owner(new(900, -400, 800, 500), screens) == above);
        Check(Tiling.Owner(new(-10, 20, 20, 30), screens) == primary); // Equal area keeps the first display.
        Check(Tiling.Owner(new(10, 1040, 100, 30), screens) == primary); // Ownership uses bounds, not work area.
        Check(Tiling.Owner(new(1920, 0, 100, 100), screens) == null);
        Check(Tiling.Owner(new(-32000, -32000, 200, 200), screens) == null);

        var settings = new Arrangement(Columns, 8, 60, true);
        Check(primary.Pixels(8) == 8 && left.Pixels(8) == 12 && above.Pixels(8) == 16);
        Check(left.Pixels(1) == 2);
        foreach (var screen in screens)
        {
            var frames = Tiling.Fit(screen, settings, [default, default])!.Frames;
            Coverage(frames, screen.Work, screen.Pixels(8));
            Check(frames.All(frame => Tiling.Owner(frame, screens) == screen));
        }
        Check(Tiling.Fit(left, settings, [default, default])!.Frames.SequenceEqual(
            [new Box(-1356, -308, 666, 2536), new Box(-678, -308, 666, 2536)]));
        Check(Tiling.Fit(above, settings, [default])!.Frames.Single() == new Box(16, -2048, 3808, 2032));
    }

    private static void Layouts()
    {
        // Same integer-coordinate cases as Tests/GeometryTests.swift.
        var screen = new Box(-1600, 23, 1600, 900);
        var portrait = new Box(120, -1600, 900, 1600);
        Box[] Frames(int layout, int count, int ratio = 60) => Tiling.Frames(screen, count, layout, 10, ratio);
        Check(Frames(LeftMain, 3).SequenceEqual([
            new Box(-1590, 33, 942, 880), new Box(-638, 33, 628, 435), new Box(-638, 478, 628, 435)]));
        Check(Frames(RightMain, 3).SequenceEqual([
            new Box(-952, 33, 942, 880), new Box(-1590, 33, 628, 435), new Box(-1590, 478, 628, 435)]));
        Check(Frames(Grid, 2).SequenceEqual(Frames(Columns, 2)));
        Check(Frames(Grid, 3).SequenceEqual(Frames(LeftMain, 3, 50)));
        Check(Frames(Grid, 6).All(f => f.Width == 520 && f.Height == 435));
        Check(Tiling.Frames(portrait, 2, Grid, 10, 60).SequenceEqual(Tiling.Frames(portrait, 2, Rows, 10, 60)));
        Check(Tiling.Frames(portrait, 3, Grid, 10, 60).SequenceEqual([
            new Box(130, -1590, 880, 785), new Box(130, -795, 435, 785), new Box(575, -795, 435, 785)]));
        Check(Frames(LeftMain, 2, 70)[0].Width == 1099);
        Check(Frames(LeftMain, 2, 100).SequenceEqual(Frames(LeftMain, 2, 90)));
        Check(Tiling.Frames(screen, 2, Rows, -1, 60).SequenceEqual(Tiling.Frames(screen, 2, Rows, 0, 60)));

        Box[] areas = [screen, portrait, new(-52, 3, 1440, 811), new(0, 0, 3441, 1441)];
        for (int layout = Grid; layout <= RightMain; ++layout)
        {
            Check(Frames(layout, 0).Length == 0 && Frames(layout, -1).Length == 0);
            Check(Frames(layout, 1).Single() == new Box(-1590, 33, 1580, 880));
            Check(Tiling.Frames(default, 2, layout, 8, 60).Length == 0);
            Check(Tiling.Frames(new(0, 0, 9, 6), 5, layout, 9999, -1).Length == 5);
            foreach (var area in areas)
            foreach (int gap in new[] { 0, 1, 8, 16 })
            for (int count = 1; count <= 36; count++)
            {
                var frames = Tiling.Frames(area, count, layout, gap, 68);
                Check(frames.Length == count);
                Coverage(frames, area, gap);
                var limits = frames.Select(f => new Minimum(f.Width, f.Height)).ToArray();
                var fit = Tiling.Fit(new("screen", area, area, 96, true), new(layout, gap, 68, true), limits);
                Check(fit?.Layout == layout && fit.Frames.SequenceEqual(frames));
            }
        }
    }

    // Append one gap to each tile on its right and bottom. The resulting cells
    // must partition the screen excluding the leading gap, even for odd sizes.
    private static void Coverage(Box[] frames, Box area, int gap)
    {
        long covered = 0;
        for (int i = 0; i < frames.Length; i++)
        {
            var a = frames[i];
            Check(a.Width > 0 && a.Height > 0 && a.X >= area.X + gap && a.Y >= area.Y + gap &&
                  a.Right + gap <= area.Right && a.Bottom + gap <= area.Bottom);
            for (int j = 0; j < i; ++j)
            {
                var b = frames[j];
                Check(a.Right + gap <= b.X || b.Right + gap <= a.X || a.Bottom + gap <= b.Y || b.Bottom + gap <= a.Y);
            }
            covered += (long)(a.Width + gap) * (a.Height + gap);
        }
        Check(covered == (long)(area.Width - gap) * (area.Height - gap));
    }

    private static void Adaptive()
    {
        var area = new Box(-1440, 23, 1440, 900);
        var display = new Display("left", area, area, 96, false);
        Box[] Fit(int layout, Minimum[] limits, int? fallback = null)
        {
            var result = Tiling.Fit(display, new(layout, 1, 68, true), limits)!;
            Check(result.Layout == (fallback ?? layout) && result.Frames.Length == limits.Length);
            for (int i = 0; i < limits.Length; i++)
                Check(result.Frames[i].Width >= limits[i].Width && result.Frames[i].Height >= limits[i].Height);
            Coverage(result.Frames, area, 1);
            return result.Frames;
        }

        Minimum[] limits = [new(650, 800), new(600, 502), new(400, 300)];
        Check(Fit(RightMain, limits).SequenceEqual([
            new Box(-838, 24, 837, 898), new Box(-1439, 24, 600, 502), new Box(-1439, 527, 600, 395)]));
        Check(Fit(LeftMain, limits)[0] == new Box(-1439, 24, 837, 898));
        Check(Fit(Columns, [default, new(700, 0), default]).Select(f => f.Width).SequenceEqual([368, 700, 368]));
        Check(Fit(Rows, [new(0, 500), default, default]).Select(f => f.Height).SequenceEqual([500, 198, 198]));
        var top = Fit(RightMain, [new(1180, 520), new(600, 300), new(600, 300)], Grid);
        Check(top[0].Width == 1438 && top[0].Height == 520 && top[1].Right < top[2].X);
        var rotated = Fit(Grid, [new(800, 600), new(800, 150), new(200, 600), new(200, 150)]);
        Check(rotated[0].X == rotated[1].X && rotated[2].X == rotated[3].X);
        Fit(Rows, [new(370, 700), new(370, 700), new(370, 700)], Columns);
        Fit(Columns, [new(970, 250), new(970, 250), new(970, 250)], Rows);

        var settings = new Arrangement(RightMain, 1, 68, true);
        Check(Tiling.Fit(display, settings, []) == null);
        Check(Tiling.Fit(display, settings, [new(1439, 1)]) == null);
        Check(Tiling.Fit(display, settings, [new(1000, 800), new(800, 500)]) == null);
    }

    private static void Neighbors()
    {
        var grid = Tiling.Frames(new(-1600, -70, 1600, 900), 4, Grid, 8, 60);
        Check(Tiling.Neighbor(grid, 0, Direction.Right) == 1);
        Check(Tiling.Neighbor(grid, 1, Direction.Down) == 3);
        Check(Tiling.Neighbor(grid, 3, Direction.Left) == 2);
        Check(Tiling.Neighbor(grid, 2, Direction.Up) == 0);
        Check(Tiling.Neighbor(grid, 2, Direction.Left) == -1);
        Check(Tiling.Neighbor(grid, -1, Direction.Down) == -1);
        Check(Tiling.Neighbor([grid[0], grid[3]], 0, Direction.Down) == -1);
        var main = Tiling.Frames(new(0, 0, 1440, 900), 4, RightMain, 8, 60);
        Check(Tiling.Neighbor(main, 0, Direction.Left) == 2);
        Check(Tiling.Neighbor(main, 3, Direction.Right) == 0);
        Check(Tiling.Neighbor(main, 1, Direction.Down) == 2);
    }
}
