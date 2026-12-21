using Perch.Platform;
using Perch.Pointer.Core.Teleprompter;

namespace Perch.Pointer.Teleprompter;

/// <summary>Coalesces script saves and deletes on one background worker thread so the UI thread never blocks on disk I/O.</summary>
internal sealed class ScriptLibraryWriter : IDisposable
{
    private readonly ScriptLibrary library;
    private readonly PendingLibraryWrites pending = new();
    private readonly object gate = new();
    private readonly AutoResetEvent wake = new(false);
    private readonly ManualResetEventSlim idle = new(true);
    private readonly Thread worker;
    private bool stopping;

    public ScriptLibraryWriter(ScriptLibrary library)
    {
        this.library = library;
        worker = new Thread(Run) { IsBackground = true, Name = "Perch teleprompter library writer" };
        worker.Start();
    }

    public void Save(StoredScript script)
    {
        var copy = script.Clone();
        lock (gate)
        {
            if (stopping) return;
            idle.Reset();
            pending.Save(copy);
        }
        wake.Set();
    }

    public void Delete(string id)
    {
        lock (gate)
        {
            if (stopping) return;
            idle.Reset();
            pending.Delete(id);
        }
        wake.Set();
    }

    public void WaitUntilWritten(int timeoutMs = 5000) => idle.Wait(timeoutMs);

    private void Run()
    {
        while (true)
        {
            List<PendingLibraryWrites.Write> batch;
            lock (gate)
            {
                if (pending.IsEmpty)
                {
                    idle.Set();
                    if (stopping) return;
                }
                batch = pending.Take();
            }
            if (batch.Count == 0)
            {
                wake.WaitOne();
                continue;
            }
            foreach (var item in batch)
            {
                try
                {
                    if (item is PendingLibraryWrites.Write.Save s) library.Save(s.Script);
                    else if (item is PendingLibraryWrites.Write.Delete d) library.Delete(d.Id);
                }
                catch (Exception e)
                {
                    Log.Warn("teleprompter: library write failed: " + e.GetType().Name);
                }
            }
        }
    }

    public void Dispose()
    {
        lock (gate) { stopping = true; }
        wake.Set();
        worker.Join(TimeSpan.FromSeconds(3));
        wake.Dispose();
        idle.Dispose();
    }
}
