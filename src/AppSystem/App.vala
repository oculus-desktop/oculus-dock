/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2024-2025 elementary, Inc. (https://elementary.io)
 */

public class Dock.App : Object {
    public const string ACTION_GROUP_PREFIX = "app-actions";
    public const string ACTION_PREFIX = ACTION_GROUP_PREFIX + ".";
    public const string UNINSTALL_ACTION = "uninstall";
    public const string VIEW_ACTION = "view-in-appcenter";
    public const string QUIT_ACTION = "quit";

    public const string OPEN_RECENT_ACTION = "open-recent";
    private const int MAX_RECENT_ITEMS = 5;

    private const string SWITCHEROO_ACTION = "switcheroo";
    private const string APP_ACTION = "action.%s";

    public signal void launched () {
        if (!running && app_info.get_boolean ("StartupNotify")) {
            launching = true;

            Timeout.add_seconds (10, () => {
                launching = false;
                return Source.REMOVE;
            });
        }
    }

    public signal void removed ();

    public bool pinned { get; construct set; }
    public GLib.DesktopAppInfo app_info { get; construct; }

    /**
     * What Gala calls the app. The desktop file id for a normal app. An app without a desktop file, shown
     * because its window has an icon of its own, has no desktop file id, so it has the id of its window.
     */
    public string id { get; construct; }
    public bool synthetic { get; construct; default = false; }

    public bool count_visible { get; private set; default = false; }
    public int64 current_count { get; private set; default = 0; }
    public bool progress_visible { get; set; default = false; }
    public double progress { get; set; default = 0; }
    public bool prefers_nondefault_gpu { get; private set; default = false; }
    public bool running { get { return windows.length > 0; } }
    public bool running_on_active_workspace {
        get {
            var active_workspace = WindowSystem.get_default ().active_workspace;
            foreach (var win in windows) {
                if (win.workspace_index == active_workspace) {
                    return true;
                }
            }

            return false;
        }
    }
    public bool launching { get; private set; default = false; }

    public SimpleActionGroup app_action_group { get; construct; }
    public Menu app_action_menu { get; construct; }
    // Oculus (oculus/dock-extras): recent documents of this app, refreshed when the menu is about to open.
    public Menu recent_menu { get; private set; default = new Menu (); }

    public GLib.GenericArray<Window> windows { get; private owned set; } // Ordered by stacking order with topmost at 0

    private static Dock.SwitcherooControl switcheroo_control;
    private int switcheroo_menu_index = -1;
    private GLib.SimpleAction uninstall_action;
    private GLib.SimpleAction view_action;

    private string appstream_comp_id = "";

    public App (GLib.DesktopAppInfo app_info, bool pinned, string? id = null, bool synthetic = false) {
        Object (app_info: app_info, pinned: pinned, id: id ?? app_info.get_id (), synthetic: synthetic);
    }

    static construct {
        switcheroo_control = new Dock.SwitcherooControl ();
    }

    construct {
        windows = new GLib.GenericArray<Window> ();

        app_action_group = new SimpleActionGroup ();

        app_action_menu = new Menu ();
        foreach (var action in app_info.list_actions ()) {
            app_action_menu.append (app_info.get_action_name (action), ACTION_PREFIX + APP_ACTION.printf (action));
        }

        if (switcheroo_control != null && switcheroo_control.has_dual_gpu) {
            prefers_nondefault_gpu = app_info.get_boolean ("PrefersNonDefaultGPU");

            var switcheroo_action = new SimpleAction (SWITCHEROO_ACTION, null);
            switcheroo_action.activate.connect (on_switcheroo_activated);

            app_action_group.add_action (switcheroo_action);

            switcheroo_menu_index = (int) app_action_menu.get_n_items ();
            update_switcheroo_menu_item ();

            // The graphics card an app uses depends on the power state and the user's per-app choice, so the
            // offered alternative has to follow them.
            GpuPreference.get_default ().changed.connect (update_switcheroo_menu_item);
        }

        var open_recent_action = new SimpleAction (OPEN_RECENT_ACTION, VariantType.STRING);
        // Methods throughout, not closures: the app holds its actions, and the desktop's singletons outlive it
        open_recent_action.activate.connect (on_open_recent);
        app_action_group.add_action (open_recent_action);

        foreach (var action in app_info.list_actions ()) {
            var simple_action = new SimpleAction (APP_ACTION.printf (action), null);
            simple_action.activate.connect (on_app_action);
            app_action_group.add_action (simple_action);
        }

        // Disabled while the app isn't running, which also hides the menu item
        var quit_action = new SimpleAction (QUIT_ACTION, null);
        quit_action.set_enabled (false);
        quit_action.activate.connect (quit);
        app_action_group.add_action (quit_action);
        notify["running"].connect (on_running_changed);

        if (Environment.find_program_in_path ("com.oculusdesktop.software") != null) {
            uninstall_action = new SimpleAction (UNINSTALL_ACTION, null);
            uninstall_action.activate.connect (action_uninstall);

            view_action = new SimpleAction (VIEW_ACTION, null);
            view_action.activate.connect (open_in_appcenter);

            app_action_group.add_action (uninstall_action);
            app_action_group.add_action (view_action);

            var appcenter = Dock.AppCenter.get_default ();
            appcenter.notify["dbus"].connect (on_appcenter_dbus_notify);
            on_appcenter_dbus_changed.begin ();
        }

        notify["pinned"].connect (on_pinned_changed);

        WindowSystem.get_default ().notify["active-workspace"].connect (on_active_workspace_changed);
    }

    private void on_switcheroo_activated () {
        var context = Gdk.Display.get_default ().get_app_launch_context ();
        context.set_timestamp (Gdk.CURRENT_TIME);
        launch (context, null, false);
    }

    private void on_open_recent (SimpleAction action, Variant? parameter) {
        var context = Gdk.Display.get_default ().get_app_launch_context ();
        context.set_timestamp (Gdk.CURRENT_TIME);
        launched ();
        try {
            var uris = new List<string> ();
            uris.append (parameter.get_string ());
            app_info.launch_uris (uris, context);
        } catch (Error e) {
            warning ("Could not open recent item with %s: %s", app_info.get_id (), e.message);
        }
    }

    private void on_app_action (SimpleAction action, Variant? parameter) {
        var context = Gdk.Display.get_default ().get_app_launch_context ();
        context.set_timestamp (Gdk.CURRENT_TIME);

        var split = action.name.split (".");
        launch (context, split[1]);
    }

    private void on_running_changed () {
        ((SimpleAction) app_action_group.lookup_action (QUIT_ACTION)).set_enabled (running);
    }

    private void on_appcenter_dbus_notify () {
        on_appcenter_dbus_changed.begin ();
    }

    private void on_pinned_changed () {
        check_remove ();
    }

    private void on_active_workspace_changed () {
        notify_property ("running-on-active-workspace");
    }

    private static Settings? privacy_settings = null;

    private static bool recent_files_enabled () {
        if (!Gtk.Settings.get_default ().gtk_recent_files_enabled) {
            return false;
        }

        if (privacy_settings == null) {
            var source = SettingsSchemaSource.get_default ();
            if (source != null && source.lookup ("org.gnome.desktop.privacy", true) != null) {
                privacy_settings = new Settings ("org.gnome.desktop.privacy");
            }
        }

        return privacy_settings == null || privacy_settings.get_boolean ("remember-recent-files");
    }

    private bool recent_info_is_ours (Gtk.RecentInfo info) {
        var our_exec = app_info.get_executable ();
        var our_exec_name = our_exec != null ? Path.get_basename (our_exec) : null;

        foreach (unowned var name in info.get_applications ()) {
            if (name == app_info.get_name () || name == app_info.get_display_name ()) {
                return true;
            }

            string? exec = null;
            uint count = 0;
            GLib.DateTime? stamp = null;
            if (our_exec_name == null || !info.get_application_info (name, out exec, out count, out stamp)) {
                continue;
            }

            if (exec != null) {
                // Recent files store the full command line, e.g. "gimp-2.10 %u"
                var command = exec.strip ().split (" ")[0];
                if (Path.get_basename (command.replace ("'", "").replace ("\"", "")) == our_exec_name) {
                    return true;
                }
            }
        }

        return false;
    }

    /**
     * Rebuilds {@link recent_menu} from Gtk.RecentManager (the same store Files and Slingshot read).
     * Oculus downstream: elementary's dock has no recent items and avoids Zeitgeist.
     */
    public void refresh_recent_items () {
        recent_menu.remove_all ();

        if (!recent_files_enabled ()) {
            return;
        }

        // Whose file it is costs nothing to ask; whether it still exists reads the disk, so that comes last
        var matching = new GLib.List<Gtk.RecentInfo> ();
        foreach (unowned var info in Gtk.RecentManager.get_default ().get_items ()) {
            if (info.is_local () && recent_info_is_ours (info)) {
                matching.prepend (info);
            }
        }

        matching.sort ((a, b) => b.get_modified ().compare (a.get_modified ()));

        uint shown = 0;
        foreach (unowned var info in matching) {
            if (shown >= MAX_RECENT_ITEMS) {
                break;
            }

            if (!info.exists ()) {
                continue;
            }

            var item = new MenuItem (info.get_display_name (), null);
            item.set_action_and_target_value (ACTION_PREFIX + OPEN_RECENT_ACTION, new Variant.string (info.get_uri ()));
            recent_menu.append_item (item);
            shown++;
        }
    }

    private static void on_app_launched (AppInfo info, Variant platform_data) {
        int32 pid;
        if (!platform_data.lookup ("pid", "i", out pid) || pid == 0) {
            return;
        }

        var name = info.get_id () ?? info.get_executable ();
        Gnome.start_systemd_scope.begin (name, pid, null, null, null);
    }

    // The id the user's graphics choices are stored under (the Flatpak app id, without ".desktop")
    private string gpu_app_id () {
        var id = app_info.get_id () ?? "";
        return id.has_suffix (".desktop") ? id.substring (0, id.length - ".desktop".length) : id;
    }

    // Whether this app runs on the default (integrated) GPU right now
    private bool uses_default_gpu () {
        return GpuPreference.get_default ().use_default_gpu (gpu_app_id (), prefers_nondefault_gpu);
    }

    // The menu offers the *other* graphics card than the one the app normally uses at the moment
    private void update_switcheroo_menu_item () {
        if (switcheroo_menu_index < 0 || switcheroo_menu_index > app_action_menu.get_n_items ()) {
            return;
        }

        if (switcheroo_menu_index < app_action_menu.get_n_items ()) {
            app_action_menu.remove (switcheroo_menu_index);
        }

        app_action_menu.insert (
            switcheroo_menu_index,
            _("Open with %s Graphics").printf (switcheroo_control.get_gpu_name (!uses_default_gpu ())),
            ACTION_PREFIX + SWITCHEROO_ACTION
        );
    }

    public void launch (AppLaunchContext context, string? action = null, bool use_preferred_gpu = true) {
        launched ();

        context.launched.connect (App.on_app_launched);

        // use_preferred_gpu = false is the "Open with ... Graphics" menu action: the other card, just this once
        switcheroo_control.apply_gpu_environment (
            context, use_preferred_gpu ? uses_default_gpu () : !uses_default_gpu (), gpu_app_id ()
        );

        try {
            if (action != null) {
                app_info.launch_action (action, context);
            } else if (windows.length == 0) {
                app_info.launch (null, context);
            } else if (windows.length == 1) {
                WindowSystem.get_default ().desktop_integration.focus_window.begin (windows[0].uid);
            } else if (WindowSystem.get_default ().desktop_integration != null) {
                WindowSystem.get_default ().desktop_integration.show_windows_for.begin (id);
            }
        } catch (Error e) {
            critical (e.message);
        }
    }

    public bool launch_new_instance (AppLaunchContext context) {
        // Treat this as a string to distinguish between false and null
        var single_main_window = app_info.get_string ("SingleMainWindow");
        if (single_main_window == "true") {
            return false;
        }

        context.launched.connect (App.on_app_launched);

        switcheroo_control.apply_gpu_environment (context, uses_default_gpu (), gpu_app_id ());

        if ("new-window" in app_info.list_actions ()) {
            app_info.launch_action ("new-window", context);
            return true;
        }

        if ("NewWindow" in app_info.list_actions ()) {
            app_info.launch_action ("NewWindow", context);
            return true;
        }

        if (single_main_window == "false") {
            try {
                app_info.launch (null, context);
                return true;
            } catch (Error e) {
                critical (e.message);
            }
        }

        return false;
    }

    private void check_remove () {
        if (!pinned && !running) {
            removed ();
        }
    }

    public void update_windows (GLib.GenericArray<Window>? new_windows) {
        if (new_windows == null) {
            windows = new GLib.GenericArray<Window> ();
        } else {
            windows = new_windows;
        }

        notify_property ("running-on-active-workspace");
        notify_property ("running");

        if (launching && running) {
            launching = false;
        }

        check_remove ();
    }

    public void perform_unity_update (VariantIter prop_iter) {
        string prop_key;
        Variant prop_value;
        while (prop_iter.next ("{sv}", out prop_key, out prop_value)) {
            switch (prop_key) {
                case "count":
                    current_count = prop_value.get_int64 ();
                    break;
                case "count-visible":
                    count_visible = prop_value.get_boolean ();
                    break;
                case "progress":
                    progress = prop_value.get_double ();
                    break;
                case "progress-visible":
                    progress_visible = prop_value.get_boolean ();
                    break;
            }
        }
    }

    public void remove_launcher_entry () {
        count_visible = false;
        current_count = 0;
        progress_visible = false;
        progress = 0;
    }

    private Window[] current_windows;
    private uint current_index;
    private uint timer_id = 0;
    private bool should_wait = false;

    public async void next_window (bool backwards) {
        if (should_wait) {
            return;
        }
        should_wait = true;

        if (backwards) {
            current_index = current_index <= 0 ? current_windows.length - 1 : current_index - 1;
        } else {
            current_index = current_index >= current_windows.length - 1 ? 0 : current_index + 1;
        }

        yield start_cycle ();

        if (current_windows.length == 0) {
            return;
        }

        WindowSystem.get_default ().desktop_integration.focus_window.begin (current_windows[current_index].uid);

        // Throttle the scroll for performance and better visibility of the windows
        Timeout.add (250, () => {
            should_wait = false;
            return Source.REMOVE;
        });
    }

    // The windows list is always sorted by stacking but when cycling we need to know the order
    // from when the cycling was started for the duration of the cycling
    private async void start_cycle () {
        if (timer_id != 0) {
            Source.remove (timer_id);
        } else {
            yield AppSystem.get_default ().sync_windows (); // Get the current stacking order
            current_index = windows.length > 1 && windows[0].has_focus ? 1 : 0;
            current_windows = {};
            foreach (var window in windows) {
                current_windows += window;
            }
        }

        timer_id = Timeout.add_seconds (2, () => {
            timer_id = 0;
            current_windows = null;
            return Source.REMOVE;
        });
    }

    // Gala closes the windows and offers to force quit the app if they stay open
    private void quit () {
        unowned var desktop_integration = WindowSystem.get_default ().desktop_integration;
        if (desktop_integration == null) {
            return;
        }

        desktop_integration.quit_app.begin (id, (obj, res) => {
            try {
                desktop_integration.quit_app.end (res);
            } catch (Error e) {
                warning ("Could not quit %s: %s", id, e.message);
            }
        });
    }

    private void action_uninstall () {
        var appcenter = Dock.AppCenter.get_default ();
        if (appcenter.dbus == null || appstream_comp_id == "") {
            return;
        }

        appcenter.dbus.uninstall.begin (appstream_comp_id, (obj, res) => {
            try {
                appcenter.dbus.uninstall.end (res);
            } catch (GLib.Error e) {
                warning (e.message);
            }
        });
    }

    private void open_in_appcenter () {
        AppInfo.launch_default_for_uri_async.begin ("appstream://" + appstream_comp_id, null, null, (obj, res) => {
            try {
                AppInfo.launch_default_for_uri_async.end (res);
            } catch (Error error) {
                var message_dialog = new Granite.MessageDialog.with_image_from_icon_name (
                    "Unable to open %s in Software".printf (app_info.get_display_name ()),
                    "",
                    "dialog-error",
                    Gtk.ButtonsType.CLOSE
                );
                message_dialog.show_error_details (error.message);
                message_dialog.response.connect (message_dialog.destroy);
                message_dialog.present ();
            }
        });
    }

    private async void on_appcenter_dbus_changed () {
        if (synthetic) {
            return;
        }

        var appcenter = Dock.AppCenter.get_default ();
        if (appcenter.dbus != null) {
            try {
                appstream_comp_id = yield appcenter.dbus.get_component_from_desktop_id (app_info.get_id ());
            } catch (GLib.Error e) {
                appstream_comp_id = "";
                warning (e.message);
            }
        } else {
            appstream_comp_id = "";
        }

        uninstall_action.set_enabled (appstream_comp_id != "");
        view_action.set_enabled (appstream_comp_id != "");
    }
}
