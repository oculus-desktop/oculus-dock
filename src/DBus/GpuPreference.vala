/*
 * SPDX-License-Identifier: GPL-3.0+
 * SPDX-FileCopyrightText: 2025 Oculus Desktop
 */

/**
 * Which graphics card an app should run on. The user can choose it per app, separately for "plugged in" and
 * "on battery", in System Settings → Applications. The choice is stored in the io.elementary.settings-daemon.graphics
 * schema and is only applied by launchers that read it (this dock and the Applications menu); an app started any
 * other way uses its own default.
 */
public class Dock.GpuPreference : Object {
    private const string SCHEMA_ID = "io.elementary.settings-daemon.graphics";

    private static GpuPreference? instance = null;
    public static unowned GpuPreference get_default () {
        if (instance == null) {
            instance = new GpuPreference ();
        }

        return instance;
    }

    /** The power state or a stored choice changed, so cached labels and menus should be refreshed. */
    public signal void changed ();

    public bool on_battery { get; private set; default = false; }

    private Settings? settings = null;
    private DBusProxy? upower = null;

    private GpuPreference () {}

    construct {
        var source = SettingsSchemaSource.get_default ();
        if (source != null && source.lookup (SCHEMA_ID, true) != null) {
            settings = new Settings (SCHEMA_ID);
            settings.changed["app-gpu"].connect (() => changed ());
        }

        try {
            upower = new DBusProxy.for_bus_sync (
                BusType.SYSTEM, DBusProxyFlags.NONE, null,
                "org.freedesktop.UPower", "/org/freedesktop/UPower", "org.freedesktop.UPower"
            );
            update_on_battery ();
            upower.g_properties_changed.connect ((changed_properties) => {
                if (changed_properties.lookup_value ("OnBattery", null) != null) {
                    update_on_battery ();
                    changed ();
                }
            });
        } catch (Error e) {
            debug ("UPower not available, treating the computer as plugged in: %s", e.message);
        }
    }

    private void update_on_battery () {
        var value = upower.get_cached_property ("OnBattery");
        on_battery = value != null && value.get_boolean ();
    }

    /** "default", "integrated" or "discrete": what the user chose for this app in the current power state. */
    public string get_choice (string app_id) {
        if (settings == null) {
            return "default";
        }

        var choices = settings.get_value ("app-gpu");
        var entry = choices.lookup_value (app_id, null);
        if (entry == null) {
            return "default";
        }

        string plugged_in, battery;
        entry.get ("(ss)", out plugged_in, out battery);
        return on_battery ? battery : plugged_in;
    }

    /**
     * Whether the app should run on switcheroo-control's default (integrated) GPU right now.
     * prefers_nondefault_gpu is the app's own PrefersNonDefaultGPU desktop-file key.
     */
    public bool use_default_gpu (string app_id, bool prefers_nondefault_gpu) {
        switch (get_choice (app_id)) {
            case "integrated":
                return true;
            case "discrete":
                return false;
            default:
                return !prefers_nondefault_gpu;
        }
    }
}
