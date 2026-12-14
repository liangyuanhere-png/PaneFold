namespace PaneFold;

// All desktop coordinates are physical pixels, including negative monitor origins.
// Only the preference for gap is in device-independent pixels.
public readonly record struct Box(int X, int Y, int Width, int Height)
{
    public int Right => X + Width;
    public int Bottom => Y + Height;
    public long Intersection(Box other) =>
        (long)Math.Max(0, Math.Min(Right, other.Right) - Math.Max(X, other.X)) *
        Math.Max(0, Math.Min(Bottom, other.Bottom) - Math.Max(Y, other.Y));
    public bool Near(Box b, int tolerance = 2) => Math.Abs(X - b.X) <= tolerance &&
        Math.Abs(Y - b.Y) <= tolerance && Math.Abs(Right - b.Right) <= tolerance &&
        Math.Abs(Bottom - b.Bottom) <= tolerance;
}

public sealed record Display(string Id, Box Bounds, Box Work, int Dpi, bool Primary)
{
    public int Pixels(int dip) => (dip * Dpi + 48) / 96;
}

public readonly record struct WindowId(nint Handle, int Pid);
public sealed record DesktopWindow(WindowId Id, string AppKey, string AppName, string Title,
    Box Frame, bool Minimized, bool Maximized, bool Resizable);
public sealed record DesktopSnapshot(Display[] Displays, DesktopWindow[] Windows, WindowId? Foreground, bool Dragging);
public readonly record struct Arrangement(int Layout, int Gap, int Ratio, bool SmartFit);
public readonly record struct Minimum(int Width, int Height);
public sealed record LayoutResult(int Layout, Box[] Frames);
public enum Direction { Left, Up, Right, Down }

public static class Tiling
{
    public static Display? Owner(Box frame, IEnumerable<Display> displays)
    {
        Display? best = null;
        long area = 0;
        foreach (var screen in displays)
        {
            long overlap = frame.Intersection(screen.Bounds);
            if (overlap <= area) continue;
            best = screen;
            area = overlap;
        }
        return best;
    }

    public static int Neighbor(Box[] frames, int index, Direction direction)
    {
        if ((uint)index >= frames.Length) return -1;
        bool horizontal = direction is Direction.Left or Direction.Right;
        int sign = direction is Direction.Right or Direction.Down ? 1 : -1;
        var a = frames[index];
        int nearest = -1, score = int.MaxValue;
        for (int i = 0; i < frames.Length; ++i)
        {
            var b = frames[i];
            int dx = b.X + b.Right - a.X - a.Right, dy = b.Y + b.Bottom - a.Y - a.Bottom;
            int along = (horizontal ? dx : dy) * sign, across = Math.Abs(horizontal ? dy : dx);
            if (along <= 0 || across >= (horizontal ? a.Height + b.Height : a.Width + b.Width)) continue;
            int distance = 2 * along + across;
            if (distance < score) (nearest, score) = (i, distance);
        }
        return nearest;
    }

    public static Box[] Frames(Box area, int count, int layout, int gap, int ratio) =>
        count <= 0 ? [] : TryLayout(area, layout, gap, ratio, new Minimum[count], false) ?? [];

    public static LayoutResult? Fit(Display display, Arrangement settings, Minimum[] minimums)
    {
        int gap = display.Pixels(settings.Gap);
        int main = settings.Layout == 4 ? 4 : 3;
        foreach (var layout in new[] { settings.Layout, 0, main, 1, 2 }.Distinct())
        {
            var result = TryLayout(display.Work, layout, gap, settings.Ratio, minimums, false);
            if (result == null && layout == 0)
                result = TryLayout(display.Work, layout, gap, settings.Ratio, minimums, true);
            if (result != null) return new(layout, result);
        }
        return null;
    }

    // A band is a stack of cells, either a whole row or a whole column.
    private static Box[]? TryLayout(Box area, int layout, int gap, int ratio, Minimum[] limits, bool transpose)
    {
        int count = limits.Length;
        if (count < 1 || area.Width < 1 || area.Height < 1) return null;
        bool landscape = area.Width >= area.Height;
        int[] bands;
        bool vertical;
        switch (layout)
        {
            case 1: case 2:
                bands = [count]; vertical = layout == 2; break;
            case 3: case 4:
                bands = count == 1 ? [1] : [1, count - 1]; vertical = true; break;
            case 0 when count == 3:
                bands = [1, 2]; vertical = landscape; break;
            case 0:
                int lines = (int)Math.Round(Math.Sqrt(count));
                bands = Enumerable.Range(0, lines).Select(i => count / lines + (i < count % lines ? 1 : 0)).ToArray();
                vertical = !landscape; break;
            default: return null;
        }
        vertical ^= transpose;
        int across = vertical ? area.Width : area.Height;
        int along = vertical ? area.Height : area.Width;
        int longest = bands.Max();
        gap = Math.Max(0, Math.Min(gap, Math.Min((across - bands.Length) / (bands.Length + 1),
                                               (along - longest) / (longest + 1))));
        int[] outerMin = new int[bands.Length];
        int[] innerMin = new int[count];
        int start = 0;
        for (int i = 0; i < bands.Length; i++)
        {
            for (int j = 0; j < bands[i]; j++)
            {
                var limit = limits[start + j];
                outerMin[i] = Math.Max(outerMin[i], vertical ? limit.Width : limit.Height);
                innerMin[start + j] = vertical ? limit.Height : limit.Width;
            }
            start += bands[i];
        }
        int split = layout is 3 or 4 ? Math.Clamp(ratio, 10, 90) : 0;
        var outer = Divide(across, gap, outerMin, split);
        if (outer == null) return null;
        var result = new Box[count];
        int offset = gap, next = 0;
        for (int i = 0; i < bands.Length; i++)
        {
            var inner = Divide(along, gap, innerMin[next..(next + bands[i])], 0);
            if (inner == null) return null;
            int y = gap;
            foreach (int size in inner)
            {
                int x = layout == 4 ? area.Right - offset - outer[i] : area.X + offset;
                result[next++] = vertical ? new(x, area.Y + y, outer[i], size)
                                          : new(area.X + y, area.Y + offset, size, outer[i]);
                y += size + gap;
            }
            offset += outer[i] + gap;
        }
        return result;
    }

    // Reserve oversize cells first, then round cumulative edges, never individual widths.
    private static int[]? Divide(int length, int gap, int[] minimums, int split)
    {
        int count = minimums.Length;
        int space = length - (count + 1) * gap;
        var mins = minimums.Select(n => Math.Max(1, n)).ToArray();
        if (mins.Sum(n => (long)n) > space) return null;
        if (split > 0 && count == 2)
        {
            int first = Math.Clamp((space * split + 50) / 100, mins[0], space - mins[1]);
            return [first, space - first];
        }
        foreach (int size in mins.OrderDescending())
        {
            if (size <= space / count) break;
            space -= size;
            count--;
        }
        int previous = 0, slot = 0;
        for (int i = 0; i < mins.Length; i++)
        {
            if (mins[i] > space / count) continue;
            int edge = (space * ++slot + count / 2) / count;
            mins[i] = edge - previous;
            previous = edge;
        }
        return mins;
    }
}
