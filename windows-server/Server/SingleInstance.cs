using System.Runtime.InteropServices;
using PCRemote.Server.Update;

namespace PCRemote.Server;

/// <summary>
/// Turns a second launch into "show the window I already have" instead of a silent exit. The
/// running instance waits on a named event; a later launch sets it and quits. Without this the
/// shortcut appears to do nothing at all whenever the dashboard is minimized or behind another
/// window, which reads as a crashed or broken install.
/// </summary>
public static class SingleInstance
{
    // ASFW_ANY: let whichever process the event wakes take the foreground. The running instance
    // is the only listener, so this grants it just enough to raise its own window.
    private const int ASFW_ANY = -1;

    [DllImport("user32.dll")]
    private static extern bool AllowSetForegroundWindow(int dwProcessId);

    private static string EventName => @"Local\" + Updater.AppMutexName + ".Show";

    /// <summary>Run in the first instance: raise <paramref name="onActivate"/> when a later launch asks for the window.</summary>
    public static void ListenForActivation(Action onActivate)
    {
        EventWaitHandle handle;
        try
        {
            handle = new EventWaitHandle(false, EventResetMode.AutoReset, EventName);
        }
        catch (Exception ex)
        {
            Console.WriteLine($"[System] Activation listener unavailable: {ex.Message}");
            return;
        }

        var thread = new Thread(() =>
        {
            while (true)
            {
                try
                {
                    handle.WaitOne();
                    onActivate();
                }
                catch { /* keep listening; a failed activation must not kill the server */ }
            }
        })
        {
            IsBackground = true,
            Name = "SingleInstanceActivation"
        };
        thread.Start();
    }

    /// <summary>Run in a second instance before exiting: ask the running one to show itself.</summary>
    public static void ActivateExistingInstance()
    {
        try
        {
            if (!EventWaitHandle.TryOpenExisting(EventName, out var handle)) return;
            using (handle)
            {
                AllowSetForegroundWindow(ASFW_ANY);
                handle.Set();
            }
        }
        catch { /* older instance without a listener, or no window; nothing to show */ }
    }
}
