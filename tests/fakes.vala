// Stand-ins for the services the dock talks to, served on a private bus from a thread of their own so the
// dock's blocking calls get answers

[DBus (name = "com.oculusdesktop.gala.DesktopIntegration")]
public class FakeIntegration : Object {
    private Dock.DesktopIntegration.Window[] windows = {};
    private int active = 0;
    private int count = 1;
    private Calls calls;

    public signal void windows_changed ();
    public signal void active_workspace_changed ();
    public signal void workspace_removed (int index);

    public FakeIntegration (Calls calls) {
        this.calls = calls;
    }

    [DBus (visible = false)]
    public void set_windows (owned Dock.DesktopIntegration.Window[] new_windows, int n_workspaces) {
        lock (windows) {
            windows = (owned) new_windows;
            count = n_workspaces;
        }
        windows_changed ();
    }

    [DBus (visible = false)]
    public void set_active (int index) {
        lock (windows) {
            active = index;
        }
        active_workspace_changed ();
    }

    private Dock.DesktopIntegration.IconGeometry[] icons = {};
    private int icon_calls = 0;
    private bool no_icons = false;

    public void set_icon_geometries (Dock.DesktopIntegration.IconGeometry[] geometries) throws Error {
        lock (windows) {
            icon_calls++;
            if (no_icons) {
                throw new DBusError.UNKNOWN_METHOD ("No such method");
            }
            icons = geometries;
        }
    }

    // As a shell from before the method would answer
    [DBus (visible = false)]
    public void refuse_icons (bool refuse) {
        lock (windows) {
            no_icons = refuse;
        }
    }

    [DBus (visible = false)]
    public Dock.DesktopIntegration.IconGeometry[] get_icons (out int n_calls) {
        lock (windows) {
            n_calls = icon_calls;
            return icons;
        }
    }

    public Dock.DesktopIntegration.Window[] get_windows () throws Error {
        lock (windows) {
            return windows;
        }
    }

    public int get_active_workspace () throws Error {
        return active;
    }

    public int get_n_workspaces () throws Error {
        return count;
    }

    public void focus_window (uint64 uid) throws Error {
        calls.add ("focus %llu".printf (uid));
    }

    public void show_windows_for (string app_id) throws Error {
        calls.add ("show " + app_id);
    }

    public void quit_app (string app_id) throws Error {
        calls.add ("quit " + app_id);
    }

    public void activate_workspace (int index) throws Error {
        calls.add ("workspace %d".printf (index));
    }

    public void reorder_workspace (int index, int new_index) throws Error {
        calls.add ("reorder-workspace %d %d".printf (index, new_index));
    }
}

public class Calls : Object {
    private string[] made = {};

    public void add (string call) {
        lock (made) {
            made += call;
        }
    }

    public bool has (string call) {
        lock (made) {
            return call in made;
        }
    }

    public int count (string call) {
        var n = 0;
        lock (made) {
            foreach (unowned var each in made) {
                if (each == call) {
                    n++;
                }
            }
        }
        return n;
    }

    public void clear () {
        lock (made) {
            made = {};
        }
    }
}

[DBus (name = "com.oculusdesktop.gala")]
public class FakeGala : Object {
    private Calls calls;

    public FakeGala (Calls calls) {
        this.calls = calls;
    }

    public void perform_action (int action) throws Error {
        calls.add ("gala %d".printf (action));
    }
}

[DBus (name = "org.gnome.Shell")]
public class FakeShell : Object {
    private Calls calls;
    private uint next = 0;
    private HashTable<string, uint> grabs = new HashTable<string, uint> (str_hash, str_equal);

    public signal void accelerator_activated (uint action, HashTable<string, Variant> parameters);

    public FakeShell (Calls calls) {
        this.calls = calls;
    }

    [DBus (visible = false)]
    public uint id_of (string accelerator) {
        lock (grabs) {
            return grabs[accelerator];
        }
    }

    public uint[] grab_accelerators (Accelerator[] accelerators) throws Error {
        uint[] ids = {};
        lock (grabs) {
            foreach (var accelerator in accelerators) {
                ids += ++next;
                grabs[accelerator.name] = next;
                calls.add ("grab " + accelerator.name);
            }
        }
        return ids;
    }

    public bool ungrab_accelerators (uint[] actions) throws Error {
        calls.add ("ungrab");
        return true;
    }
}

[DBus (name = "com.oculusdesktop.software")]
public class FakeSoftware : Object {
    private Calls calls;

    public FakeSoftware (Calls calls) {
        this.calls = calls;
    }

    public string get_component_from_desktop_id (string desktop_id) throws Error {
        return desktop_id == "org.example.Alpha.desktop" ? "org.example.alpha" : "";
    }

    public void uninstall (string component_id) throws Error {
        calls.add ("uninstall " + component_id);
    }
}

[DBus (name = "net.hadess.SwitcherooControl")]
public class FakeSwitcheroo : Object {
    [DBus (name = "HasDualGpu")]
    public bool has_dual_gpu { get { return true; } }

    [DBus (name = "GPUs")]
    public HashTable<string, Variant>[] gpus {
        owned get {
            return { gpu ("Intel Graphics", true, "integrated"), gpu ("NVIDIA GeForce", false, "discrete") };
        }
    }

    private static HashTable<string, Variant> gpu (string name, bool is_default, string which) {
        var table = new HashTable<string, Variant> (str_hash, str_equal);
        table["Name"] = name;
        table["Default"] = is_default;
        string[] environment = { "FAKE_GPU", which };
        table["Environment"] = environment;
        return table;
    }
}

[DBus (name = "org.freedesktop.UPower")]
public class FakeUPower : Object {
    [DBus (name = "OnBattery")]
    public bool on_battery { get; set; default = false; }
}

[DBus (name = "org.freedesktop.background.Monitor")]
public class FakeMonitor : Object {
    private HashTable<string, Variant>[] apps = {};

    public HashTable<string, Variant>[] background_apps {
        owned get {
            lock (apps) {
                return apps;
            }
        }
    }

    [DBus (visible = false)]
    public void set_apps (DBusConnection connection, string[] ids) {
        Variant[] entries = {};
        lock (apps) {
            apps = {};
            foreach (unowned var id in ids) {
                var table = new HashTable<string, Variant> (str_hash, str_equal);
                table["app_id"] = id;
                table["message"] = "Working";
                apps += table;

                var entry = new VariantBuilder (new VariantType ("a{sv}"));
                entry.add ("{sv}", "app_id", new Variant.string (id));
                entry.add ("{sv}", "message", new Variant.string ("Working"));
                entries += entry.end ();
            }
        }

        var changed = new VariantBuilder (new VariantType ("a{sv}"));
        changed.add ("{sv}", "BackgroundApps", new Variant.array (new VariantType ("a{sv}"), entries));
        string[] invalidated = {};
        try {
            connection.emit_signal (
                null, "/org/freedesktop/background/monitor", "org.freedesktop.DBus.Properties", "PropertiesChanged",
                new Variant ("(s@a{sv}^as)", "org.freedesktop.background.Monitor", changed.end (), invalidated)
            );
        } catch (Error e) {
            error (e.message);
        }
    }
}

[DBus (name = "org.freedesktop.Application")]
public class FakeApplication : Object {
    private Calls calls;

    public FakeApplication (Calls calls) {
        this.calls = calls;
    }

    public void activate_action (string name, Variant[] parameter, HashTable<string, Variant> data) throws Error {
        calls.add ("action " + name);
    }
}

// Granite asks the portal for the colour scheme the first time it builds a tooltip
[DBus (name = "org.freedesktop.portal.Settings")]
public class FakePortal : Object {
    public Variant read (string namespace, string key) throws Error {
        return new Variant.variant (value_of (key));
    }

    public Variant read_one (string namespace, string key) throws Error {
        return value_of (key);
    }

    private static Variant value_of (string key) {
        return key == "accent-color" ? new Variant ("(ddd)", 0.2, 0.4, 0.6) : new Variant.uint32 (0);
    }

    public HashTable<string, HashTable<string, Variant>> read_all (string[] namespaces) throws Error {
        return new HashTable<string, HashTable<string, Variant>> (str_hash, str_equal);
    }
}

public class Fakes : Object {
    public Calls calls = new Calls ();
    public FakeIntegration integration;
    public FakeShell shell;
    public FakeUPower upower = new FakeUPower ();
    public FakeMonitor monitor = new FakeMonitor ();
    public DBusConnection connection;

    private string address;
    private MainContext context = new MainContext ();
    private MainLoop loop;
    private Thread<void> thread;
    private AsyncQueue<bool> ready = new AsyncQueue<bool> ();

    public Fakes (string address) {
        this.address = address;
        integration = new FakeIntegration (calls);
        shell = new FakeShell (calls);
        loop = new MainLoop (context);
        thread = new Thread<void> ("fakes", serve);
        ready.pop ();
    }

    private void serve () {
        context.push_thread_default ();
        try {
            connection = new DBusConnection.for_address_sync (
                address,
                DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION
            );
            connection.register_object ("/com/oculusdesktop/gala/DesktopIntegration", integration);
            connection.register_object ("/com/oculusdesktop/gala", new FakeGala (calls));
            connection.register_object ("/org/gnome/Shell", shell);
            connection.register_object ("/com/oculusdesktop/software", new FakeSoftware (calls));
            connection.register_object ("/net/hadess/SwitcherooControl", new FakeSwitcheroo ());
            connection.register_object ("/org/freedesktop/UPower", upower);
            connection.register_object ("/org/freedesktop/background/monitor", monitor);
            connection.register_object ("/org/freedesktop/portal/desktop", new FakePortal ());
            connection.register_object ("/org/example/Hidden", new FakeApplication (calls));

            string[] names = {
                "com.oculusdesktop.gala.DesktopIntegration", "com.oculusdesktop.gala", "org.gnome.Shell",
                "com.oculusdesktop.software", "net.hadess.SwitcherooControl", "org.freedesktop.UPower",
                "org.freedesktop.background.Monitor", "org.example.Hidden",
                "org.freedesktop.portal.Desktop"
            };
            foreach (unowned var name in names) {
                connection.call_sync (
                    "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
                    new Variant ("(su)", name, 0), null, DBusCallFlags.NONE, -1
                );
            }
        } catch (Error e) {
            error (e.message);
        }

        ready.push (true);
        loop.run ();
        context.pop_thread_default ();
    }

    public void stop () {
        loop.quit ();
        thread.join ();
    }
}
