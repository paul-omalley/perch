using System.Windows.Automation;
using Perch.Platform;

namespace Perch.Input;

/// <summary>
/// Says whether a password field has the keyboard focus, so key counting can stop while one does. It asks Windows' UI Automation
/// about the focused control four times a second on its own thread. If it cannot tell (the answer is old, the app is not
/// answering, an error), it says "yes": counting stops rather than guess. It reads only the "is a password" flag, never any text.
/// </summary>
public sealed class PasswordFocusWatcher : IDisposable
{
    private volatile bool password = true;
    private long lastAnswerTicks;
    private volatile bool stop;
    private Thread? thread;

    public void Start()
    {
        if (thread != null) return;
        stop = false;
        thread = new Thread(Loop) { IsBackground = true, Name = "Perch password focus watcher" };
        thread.SetApartmentState(ApartmentState.MTA);
        thread.Start();
    }

    /// <summary>True when a password field is focused or when that is unknown.</summary>
    public bool PasswordFocusedOrUnknown
    {
        get
        {
            var age = Environment.TickCount64 - Interlocked.Read(ref lastAnswerTicks);
            return age > 1500 || password;
        }
    }

    private void Loop()
    {
        while (!stop)
        {
            try
            {
                var el = AutomationElement.FocusedElement;
                var isPassword = el != null && el.Current.IsPassword;
                password = isPassword;
                Interlocked.Exchange(ref lastAnswerTicks, Environment.TickCount64);
            }
            catch (Exception) { password = true; }
            Thread.Sleep(250);
        }
    }

    public void Dispose() { stop = true; }
}
