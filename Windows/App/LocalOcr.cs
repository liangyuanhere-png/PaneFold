using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PaneFold;

internal static class LocalOcr
{
    private static readonly SemaphoreSlim Queue = new(1);
    private static readonly CancellationTokenSource Shutdown = new();

    public static void Stop() => Shutdown.Cancel();

    // Feed only the selected PNG via stdin. No temporary screenshots and no
    // shell interpolation, including for non-ASCII installation directories.
    public static async Task<string> RecognizeAsync(byte[] png)
    {
        await Queue.WaitAsync(Shutdown.Token).ConfigureAwait(false);
        try
        {
            string directory = Path.Combine(AppContext.BaseDirectory, "ocr");
            var start = new ProcessStartInfo(Path.Combine(directory, "tesseract.exe"))
            {
                WorkingDirectory = directory, CreateNoWindow = true, UseShellExecute = false,
                RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8
            };
            foreach (var arg in new[] { "stdin", "stdout", "--tessdata-dir", "tessdata", "-l",
                                       "chi_sim+eng+chi_tra", "--psm", "6", "--dpi", "150" })
                start.ArgumentList.Add(arg);
            using var process = Process.Start(start) ?? throw new IOException();
            using var limit = CancellationTokenSource.CreateLinkedTokenSource(Shutdown.Token);
            limit.CancelAfter(TimeSpan.FromSeconds(60));
            try
            {
                var text = process.StandardOutput.ReadToEndAsync(limit.Token);
                var error = process.StandardError.ReadToEndAsync(limit.Token);
                await process.StandardInput.BaseStream.WriteAsync(png, limit.Token).ConfigureAwait(false);
                process.StandardInput.Close();
                await process.WaitForExitAsync(limit.Token).ConfigureAwait(false);
                await error.ConfigureAwait(false);
                if (process.ExitCode != 0) throw new IOException();
                string result = (await text.ConfigureAwait(false)).Trim();
                return result.Length > 0 ? result : throw new InvalidOperationException("没有识别到文字，请框选更清晰的区域。");
            }
            finally
            {
                if (!process.HasExited) process.Kill();
            }
        }
        catch (OperationCanceledException)
        {
            throw new InvalidOperationException("识别已停止，请缩小选区后重试。");
        }
        catch (Exception ex) when (ex is IOException or System.ComponentModel.Win32Exception or UnauthorizedAccessException)
        {
            throw new InvalidOperationException("本地识别失败，请确认已完整解压 ocr 文件夹后重试。", ex);
        }
        finally { Queue.Release(); }
    }
}
