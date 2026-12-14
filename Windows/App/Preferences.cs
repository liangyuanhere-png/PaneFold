using System;
using System.Collections.Generic;
using System.IO;
using System.Text.Json;
using Microsoft.Win32;

namespace PaneFold;

internal static class Theme
{
    public static bool IsDark
    {
        get
        {
            try
            {
                return Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
                                         "AppsUseLightTheme", 1) is 0;
            }
            catch (Exception) { return false; }
        }
    }
}

internal sealed class Preferences
{
    private static readonly string Folder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "PaneFold");
    private static readonly string FileName = Path.Combine(Folder, "settings.json");
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public bool Enabled { get; set; }
    public bool Specific { get; set; }
    public bool SmartFit { get; set; } = true;
    public int Layout { get; set; }
    public int Gap { get; set; } = 8;
    public int Ratio { get; set; } = 60;
    public Dictionary<string, string> Excluded { get; set; } = new();

    internal static Preferences Load(out string note)
    {
        note = "";
        if (!File.Exists(FileName))
        {
            note = "选择布局后点「立即排列」，或开启自动排列，让窗口在各自屏幕上补位。";
            return new();
        }
        try
        {
            var settings = JsonSerializer.Deserialize<Preferences>(File.ReadAllText(FileName)) ?? throw new JsonException();
            settings.Layout = Math.Clamp(settings.Layout, 0, 4);
            settings.Gap = Math.Clamp(settings.Gap, 0, 32);
            settings.Ratio = Math.Clamp(settings.Ratio, 40, 75);
            settings.Excluded ??= new();
            return settings;
        }
        catch (Exception)
        {
            note = "无法读取设置，已暂停自动排列。";
            return new();
        }
    }

    internal bool Save()
    {
        try
        {
            Directory.CreateDirectory(Folder);
            File.WriteAllText(FileName + ".tmp", JsonSerializer.Serialize(this));
            File.Move(FileName + ".tmp", FileName, true);
            return true;
        }
        catch (Exception) { return false; }
    }

    internal static bool LoginEnabled
    {
        get
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunKey);
                return key?.GetValue("PaneFold") is string value && value == LoginCommand;
            }
            catch (Exception) { return false; }
        }
        set
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            if (value) key.SetValue("PaneFold", LoginCommand);
            else key.DeleteValue("PaneFold", false);
        }
    }

    private static string LoginCommand => $"\"{Environment.ProcessPath}\" --login";
}
