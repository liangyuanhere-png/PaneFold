using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;

namespace PaneFold;

internal static class CardGeometry
{
    public static int Scale(double value, int dpi) => (int)Math.Round(value * dpi / 96.0);

    public static Rectangle Fit(Rectangle desired, Rectangle area, int dpi)
    {
        int width = Math.Min(area.Width, Math.Max(Scale(290, dpi), desired.Width));
        int height = Math.Min(area.Height, Math.Max(Scale(215, dpi), desired.Height));
        return new(Math.Clamp(desired.X, area.Left, area.Right - width),
                   Math.Clamp(desired.Y, area.Top, area.Bottom - height), width, height);
    }

    public static string? Edge(Rectangle frame, Rectangle area, int dpi)
    {
        int left = Math.Abs(frame.Left - area.Left), right = Math.Abs(frame.Right - area.Right);
        if (Math.Min(left, right) > Scale(12, dpi)) return null;
        return left <= right ? "left" : "right";
    }

    public static Rectangle Tab(Rectangle frame, Rectangle area, int dpi, string edge, IEnumerable<Rectangle> occupied)
    {
        int width = Math.Min(area.Width, Scale(26, dpi)), height = Math.Min(area.Height, Scale(68, dpi));
        int inset = Math.Min(Scale(3, dpi), (area.Width - width) / 2);
        int x = edge == "right" ? area.Right - inset - width : area.Left + inset;
        int y = Math.Clamp(frame.Y + (frame.Height - height) / 2, area.Top, area.Bottom - height);
        int gap = Scale(4, dpi);
        var rail = new Rectangle(x, area.Top, width, area.Height);
        var others = occupied.Where(rail.IntersectsWith).ToArray();
        var positions = new List<int> { y, area.Top, area.Bottom - height };
        foreach (var item in others)
            positions.AddRange([item.Top - height - gap, item.Bottom + gap, item.Top - height, item.Bottom,
                                item.Top + item.Height / 2, item.Top + item.Height / 2 - height]);

        // Prefer a free slot close to the original card. On full edges, minimize overlap.
        (int total, int worst, int crowding, int distance) Score(int top)
        {
            int total = 0, worst = 0, crowding = 0;
            foreach (var other in others)
            {
                int shared = Math.Min(top + height, other.Bottom) - Math.Max(top, other.Top);
                total += Math.Max(0, shared);
                worst = Math.Max(worst, shared);
                crowding += Math.Max(0, shared + gap);
            }
            return (total, worst, crowding, Math.Abs(top - y));
        }
        var best = positions.Where(p => p >= area.Top && p <= area.Bottom - height).MinBy(Score);
        return new(x, best, width, height);
    }
}
