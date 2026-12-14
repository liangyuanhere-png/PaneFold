using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Threading;

namespace PaneFold;

// Serialize native window operations off the UI thread. Keep COM objects on
// the same STA for the lifetime of the worker.
internal sealed class DesktopWorker : IDesktop, IDisposable
{
    private readonly Dispatcher dispatcher;
    private readonly Engine engine;

    public DesktopWorker()
    {
        engine = new Engine(this);
        var ready = new TaskCompletionSource<Dispatcher>(TaskCreationOptions.RunContinuationsAsynchronously);
        var thread = new Thread(() =>
        {
            ready.SetResult(Dispatcher.CurrentDispatcher);
            Dispatcher.Run();
        }) { IsBackground = true, Name = "PaneFold windows" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        dispatcher = ready.Task.GetAwaiter().GetResult();
    }

    public Task<Report> Run(Request request, CancellationToken token) =>
        dispatcher.InvokeAsync(() => engine.Run(request, token), DispatcherPriority.Normal, token).Task;

    public DesktopSnapshot Read(bool includeTitles) => DesktopApi.Read(includeTitles);
    public bool Restore(DesktopWindow window) => DesktopApi.Restore(window);
    public bool Move(DesktopWindow window, Box target) => DesktopApi.Move(window, target);
    public bool Revert(DesktopWindow original) => DesktopApi.Revert(original);
    public bool IsAlive(WindowId id) => DesktopApi.IsAlive(id);
    public bool IsDragging() => DesktopApi.IsDragging();
    public void Wait(CancellationToken token)
    {
        if (token.WaitHandle.WaitOne(120)) token.ThrowIfCancellationRequested();
    }
    public void Dispose() => dispatcher.BeginInvokeShutdown(DispatcherPriority.Send);
}
