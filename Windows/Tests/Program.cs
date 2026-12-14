using PaneFold;

GeometryTests.Run();
Console.WriteLine("PASS  Layouts, adaptive sizing, monitor ownership and DPI");
EngineTests.Run();
Console.WriteLine("PASS  Desktop changes, selection, exclusions, swaps and rollback");
CardTests.Run();
Console.WriteLine("PASS  Floating cards, monitor removal, persistence and damaged files");
