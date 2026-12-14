using System.Drawing;
using System.Runtime.CompilerServices;

namespace PaneFold;

internal static class CardTests
{
    private static readonly Rectangle Second = new(-3840, -1200, 3840, 2110);
    private static readonly Rectangle Primary = new(0, 0, 1920, 1040);
    private static readonly Rectangle Frame = new(-3680, -1000, 730, 640);

    public static void Run()
    {
        Check(CardGeometry.Fit(Frame, Second, 192) == Frame);
        Check(CardGeometry.Fit(Frame, Primary, 96) == new Rectangle(0, 0, 730, 640));
        Check(CardGeometry.Fit(new(-15, -15, 5000, 3000), Primary, 96) == Primary);
        Check(CardGeometry.Fit(new(0, 0, 1, 1), Second, 192) == new Rectangle(-580, 0, 580, 430));
        Check(CardGeometry.Edge(Frame, Second, 192) == null);
        Check(CardGeometry.Edge(new(-3830, -1000, 730, 640), Second, 192) == "left");
        Check(CardGeometry.Edge(new(-750, -1000, 730, 640), Second, 192) == "right");
        Check(CardGeometry.Edge(new(-750, -1000, 730, 640), Second, 96) == null);

        foreach (int dpi in new[] { 96, 120, 144, 192, 240 })
        foreach (var display in new[] { Second, Primary })
        foreach (string edge in new[] { "left", "right" })
        {
            var previous = new List<Rectangle>();
            for (int i = 0; i < 5; i++)
            {
                var tab = CardGeometry.Tab(CardGeometry.Fit(Frame, display, dpi), display, dpi, edge, previous);
                Check(display.Contains(tab));
                Check(!previous.Any(tab.IntersectsWith));
                Check(CardGeometry.Edge(tab, display, dpi) == edge);
                previous.Add(tab);
            }
        }

        var directory = Directory.CreateTempSubdirectory("PaneFold-Cards-");
        try { RoundTrip(directory.FullName); }
        finally { directory.Delete(recursive: true); }
    }

    private static void RoundTrip(string directory)
    {
        var store = new CardStore(directory);
        var first = new CardRecord { Text = "截图", HasImage = true, DockEdge = "left", Dpi = 192, Bounds = Frame };
        var second = new CardRecord { Text = "副屏", Bounds = Primary };
        const string pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
        var attachment = Convert.FromBase64String(pngBase64);
        store.Save(first, attachment);
        store.Save(second, null);
        first.Text += " · 批注";
        store.Save(first, null);
        store.Hidden = true;

        store = new CardStore(directory);
        Check(store.Hidden);
        var restored = store.Load(() => throw new InvalidDataException()).ToArray();
        Check(restored.Length == 2);
        var card = restored.Single(item => item.Id == first.Id);
        Check(card.Text == first.Text && card.HasImage);
        Check(card.Bounds == Frame && card.Dpi == 192 && card.DockEdge == "left");
        Check(store.Image(first.Id).SequenceEqual(attachment));
        store.Hidden = false;
        Check(!new CardStore(directory).Hidden);
        store.Delete(second.Id);
        Check(store.Load(() => throw new InvalidDataException()).Count() == 1);

        // One damaged card and one missing screenshot cannot hide the remaining text.
        File.WriteAllText(Path.Combine(directory, second.Id + ".json"), "bad");
        File.Delete(Path.Combine(directory, first.Id + ".png"));
        int invalid = 0;
        Check(store.Load(() => invalid++).Single().Text == first.Text);
        Check(invalid == 1);
        store.Delete(first.Id);
        Check(!store.Load(() => { }).Any());
    }

    private static void Check(bool result, [CallerArgumentExpression(nameof(result))] string? expression = null)
    {
        if (!result) throw new InvalidOperationException($"Card test failed: {expression}");
    }
}
