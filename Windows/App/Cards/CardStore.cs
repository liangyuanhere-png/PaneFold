using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace PaneFold;

// Store the expanded bounds in desktop pixels, including negative monitor coordinates.
internal sealed class CardRecord
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public string Text { get; set; } = "";
    public int X { get; set; }
    public int Y { get; set; }
    public int Width { get; set; }
    public int Height { get; set; }
    public int Dpi { get; set; } = 96;
    public string? DockEdge { get; set; }
    public bool HasImage { get; init; }

    [JsonIgnore]
    public Rectangle Bounds
    {
        get => new(X, Y, Width, Height);
        set => (X, Y, Width, Height) = (value.X, value.Y, value.Width, value.Height);
    }
}

internal sealed class CardStore(string directory)
{
    private string FileName(Guid id, string extension) => Path.Combine(directory, $"{id:D}.{extension}");
    private string VisibilityFile => Path.Combine(directory, "hidden");

    public bool Hidden
    {
        get => File.Exists(VisibilityFile);
        set
        {
            Directory.CreateDirectory(directory);
            if (value) Write(VisibilityFile, []);
            else File.Delete(VisibilityFile);
        }
    }

    public IEnumerable<CardRecord> Load(Action onInvalid)
    {
        Directory.CreateDirectory(directory);
        foreach (var path in Directory.EnumerateFiles(directory, "*.json"))
        {
            CardRecord? record;
            try
            {
                if (File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint)) continue;
                record = JsonSerializer.Deserialize<CardRecord>(File.ReadAllBytes(path));
                if (record is null || record.Text is null ||
                    !string.Equals(Path.GetFileName(path), $"{record.Id:D}.json", StringComparison.OrdinalIgnoreCase) ||
                    record.Dpi is < 48 or > 960 || record.Width is <= 0 or > 100000 ||
                    record.Height is <= 0 or > 100000 || record.X is < -1000000 or > 1000000 ||
                    record.Y is < -1000000 or > 1000000 || record.DockEdge is not (null or "left" or "right"))
                    throw new InvalidDataException();
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException or InvalidDataException)
            {
                onInvalid();
                continue;
            }
            yield return record;
        }
    }

    public byte[] Image(Guid id)
    {
        var path = FileName(id, "png");
        if (File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint)) throw new InvalidDataException();
        return File.ReadAllBytes(path);
    }

    // A screenshot is immutable. Ordinary note edits only replace the metadata.
    public void Save(CardRecord record, byte[]? newImage)
    {
        Directory.CreateDirectory(directory);
        var json = JsonSerializer.SerializeToUtf8Bytes(record);
        string image = FileName(record.Id, "png");
        bool created = newImage != null && !File.Exists(image);
        try
        {
            if (newImage != null) Write(image, newImage);
            Write(FileName(record.Id, "json"), json);
        }
        catch
        {
            if (created) File.Delete(image);
            throw;
        }
    }

    public void Delete(Guid id)
    {
        File.Delete(FileName(id, "json"));
        File.Delete(FileName(id, "png"));
    }

    private static void Write(string path, byte[] data)
    {
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllBytes(temp, data);
            File.Move(temp, path, overwrite: true);
        }
        finally { File.Delete(temp); }
    }
}
