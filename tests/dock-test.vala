// Drives the dock's own items and models against fake services and fake apps. MainWindow is left out: it needs
// a Wayland compositor with layer shell.

private Fakes fakes;
private DBusConnection session_bus;
private DBusConnection system_bus;
private string temp_dir;
private Gtk.Window window;
private Dock.ItemManager manager;

private delegate bool Condition ();

private void settle (uint ms = 100) {
    var loop = new MainLoop ();
    Timeout.add (ms, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
}

private void wait_for (Condition condition, string what) {
    var deadline = get_monotonic_time () + 8 * TimeSpan.SECOND;
    while (!condition ()) {
        if (get_monotonic_time () > deadline) {
            error ("Timed out waiting for %s", what);
        }
        settle (20);
    }
}

private void collect (Gtk.Widget widget, Type type, GenericArray<Gtk.Widget> into) {
    if (widget.get_type ().is_a (type)) {
        into.add (widget);
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect (child, type, into);
    }
}

private GenericArray<Gtk.Widget> all (Gtk.Widget root, Type type) {
    var found = new GenericArray<Gtk.Widget> ();
    collect (root, type, found);
    return found;
}

private Dock.Launcher? launcher_for (string id) {
    foreach (var widget in all (manager, typeof (Dock.Launcher))) {
        var launcher = (Dock.Launcher) widget;
        if (launcher.app.id == id) {
            return launcher;
        }
    }
    return null;
}

private Dock.App app (string id) {
    return Dock.AppSystem.get_default ().get_app (id);
}

private string marker (string name) {
    return Path.build_filename (temp_dir, name);
}

// What a fake app's program wrote when it was started, or null if it was not
private string? started (string name) {
    string contents;
    try {
        FileUtils.get_contents (marker (name), out contents);
    } catch (FileError e) {
        return null;
    }
    return contents.has_suffix ("\n") ? contents : null;
}

private void forget_starts () {
    foreach (unowned var name in new string[] { "alpha", "alpha-new", "beta", "gamma" }) {
        FileUtils.remove (marker (name));
    }
}

private void write_desktop_file (string id, string name, string program, string extra = "") {
    var script = marker (program + ".sh");
    try {
        FileUtils.set_contents (script, """#!/bin/sh
echo "$OCULUS_GPU_APP $FAKE_GPU $*" > "%s"
""".printf (marker (program)));
        FileUtils.chmod (script, 0755);
        FileUtils.set_contents (
            Path.build_filename (temp_dir, "data", "applications", id),
            "[Desktop Entry]\nType=Application\nName=%s\nExec=%s %%U\nIcon=application-x-executable\n%s".printf (
                name, script, extra
            )
        );
    } catch (FileError e) {
        error (e.message);
    }
}

private Dock.DesktopIntegration.Window make_window (
    uint64 uid, string app_id, int workspace = 0, bool focus = false, string? icon_name = null, bool png = false
) {
    var properties = new HashTable<string, Variant> (str_hash, str_equal);
    properties["app-id"] = app_id;
    properties["title"] = "Window %llu".printf (uid);
    properties["has-focus"] = focus;
    properties["workspace-index"] = workspace;
    properties["time-appeared-on-workspace"] = (int64) uid;
    properties["on-all-workspaces"] = false;
    if (icon_name != null) {
        properties["icon-name"] = icon_name;
    }
    if (png) {
        properties["icon-png"] = new Variant.from_bytes (VariantType.BYTESTRING, new Bytes ({ 1, 2, 3, 0 }), true);
    }
    return { uid, properties };
}

private void set_windows (owned Dock.DesktopIntegration.Window[] windows, int n_workspaces) {
    var expected = windows.length;
    fakes.integration.set_windows ((owned) windows, n_workspaces);
    wait_for (() => Dock.WindowSystem.get_default ().windows.length == expected, "the window list");
    settle (300);
}

// Two workspaces of windows, for the cases that need the dock to have some
private void show_windows () {
    set_windows ({
        make_window (1, "org.example.Alpha.desktop", 0, true),
        make_window (2, "org.example.Alpha.desktop", 1),
        make_window (3, "org.example.Gamma.desktop", 1),
        make_window (4, "x11:tool", 0, false, "utilities-terminal"),
        make_window (5, "x11:painted", 0, false, null, true),
        make_window (6, "no.such.app")
    }, 3);
    wait_for (() => launcher_for ("x11:painted") != null, "the running launchers");
}

private void pinned_apps_become_launchers () {
    wait_for (() => launcher_for ("org.example.Beta.desktop") != null, "the pinned launchers");
    var system = Dock.AppSystem.get_default ();
    assert_cmpuint (system.apps.get_n_items (), CompareOperator.EQ, 2);
    assert_cmpuint (all (manager, typeof (Dock.Launcher)).length, CompareOperator.EQ, 2);
    assert_cmpuint (launcher_for ("org.example.Alpha.desktop").index, CompareOperator.EQ, 0);
    assert_cmpuint (launcher_for ("org.example.Beta.desktop").index, CompareOperator.EQ, 1);
    assert_true (launcher_for ("org.example.Alpha.desktop").tooltip_text.contains ("Alpha"));
    assert_false (app ("org.example.Alpha.desktop").running);
    assert_true (launcher_for ("org.example.Alpha.desktop").state == Dock.BaseItem.State.HIDDEN);
}

private void other_programs_add_and_remove_launchers () {
    var items = new Dock.ItemInterface ();
    var system = Dock.AppSystem.get_default ();
    try {
        items.add_launcher ("org.example.Gamma.desktop");
        assert_cmpstr (string.joinv (" ", items.list_launchers ()), CompareOperator.EQ,
            "org.example.Alpha.desktop org.example.Beta.desktop org.example.Gamma.desktop");
        wait_for (() => launcher_for ("org.example.Gamma.desktop") != null, "the added launcher");

        // Dragging one launcher onto another reorders what is saved
        var gamma = launcher_for ("org.example.Gamma.desktop");
        launcher_for ("org.example.Alpha.desktop").calculate_dnd_move (gamma, 0, 0);
        assert_cmpstr (items.list_launchers ()[0], CompareOperator.EQ, "org.example.Gamma.desktop");
        system.reorder_app (0, 2);
        assert_cmpstr (items.list_launchers ()[2], CompareOperator.EQ, "org.example.Gamma.desktop");

        // "Keep in Dock" turned off on an app that is not running removes it
        launcher_for ("org.example.Gamma.desktop").activate_action ("launcher.pinned", null);
        assert_null (system.get_app ("org.example.Gamma.desktop"));
        assert_cmpint (items.list_launchers ().length, CompareOperator.EQ, 2);
        wait_for (() => launcher_for ("org.example.Gamma.desktop") == null, "the launcher to go");

        items.add_launcher ("org.example.Alpha.desktop");
        items.remove_launcher ("org.example.Nothing.desktop");
        assert_cmpint (items.list_launchers ().length, CompareOperator.EQ, 2);
    } catch (Error e) {
        error (e.message);
    }
}

private void windows_show_as_running_apps () {
    var alpha = "org.example.Alpha.desktop";
    show_windows ();
    assert_true (app (alpha).running);
    assert_cmpint (app (alpha).windows.length, CompareOperator.EQ, 2);
    assert_true (launcher_for (alpha).state == Dock.BaseItem.State.ACTIVE);
    assert_true (launcher_for ("org.example.Gamma.desktop").state == Dock.BaseItem.State.INACTIVE);
    assert_false (app ("org.example.Gamma.desktop").pinned);
    assert_true (app ("x11:tool").synthetic);
    assert_null (Dock.AppSystem.get_default ().get_app ("no.such.app"));
    assert_true (FileUtils.test (
        Path.build_filename (Environment.get_user_cache_dir (), "oculus-dock", "window-icons", "x11-painted.png"),
        FileTest.EXISTS
    ));
    // Running apps that are not kept in the dock are not saved
    assert_cmpint (Dock.AppSystem.get_default ().list_launchers ().length, CompareOperator.EQ, 2);

    fakes.integration.set_active (1);
    wait_for (() => launcher_for (alpha).state == Dock.BaseItem.State.ACTIVE
        && launcher_for ("org.example.Gamma.desktop").state == Dock.BaseItem.State.ACTIVE, "the new workspace");
    assert_false (app ("x11:tool").running_on_active_workspace);
    fakes.integration.set_active (0);
    wait_for (() => launcher_for ("org.example.Gamma.desktop").state == Dock.BaseItem.State.INACTIVE, "workspace one");
}

private void workspaces_are_listed () {
    show_windows ();
    // The "new workspace" button names Gala's new key, and the old one with an older Gala
    var button = (Dock.DynamicWorkspaceIcon) all (manager, typeof (Dock.DynamicWorkspaceIcon))[0];
    assert_true (button.tooltip_text.contains ("End"));
    assert_false (button.tooltip_text.contains ("F12"));
    var older = SettingsSchemaSource.get_default ().lookup ("test.older-gala.keybindings", true);
    assert_cmpstr (Dock.DynamicWorkspaceIcon.shortcut_key (older), CompareOperator.EQ, "switch-to-workspace-last");

    var workspaces = Dock.WorkspaceSystem.get_default ().workspaces;
    wait_for (() => all (manager, typeof (Dock.WorkspaceIconGroup)).length == 2, "two workspaces");
    var first = (Dock.Workspace) workspaces.get_item (0);
    var second = (Dock.Workspace) workspaces.get_item (1);
    assert_cmpuint (first.windows.get_n_items (), CompareOperator.EQ, 4);
    assert_cmpuint (second.windows.get_n_items (), CompareOperator.EQ, 2);
    assert_true (first.is_active_workspace);
    assert_false (second.is_active_workspace);

    fakes.calls.clear ();
    second.activate ();
    wait_for (() => fakes.calls.has ("workspace 1"), "the workspace switch");
    first.activate ();
    wait_for (() => fakes.calls.has ("gala 1"), "the multitasking view");

    var group = (Dock.WorkspaceIconGroup) all (manager, typeof (Dock.WorkspaceIconGroup))[1];
    var icons = group.icons.get_n_items ();
    group.window_entered (Dock.WindowSystem.get_default ().find_window (1));
    assert_cmpuint (group.icons.get_n_items (), CompareOperator.EQ, icons + 1);
    group.window_left ();
    assert_cmpuint (group.icons.get_n_items (), CompareOperator.EQ, icons);

    Dock.WorkspaceSystem.get_default ().reorder_workspace (0, 1);
    assert_true (workspaces.get_item (1) == first);
    wait_for (() => fakes.calls.has ("reorder-workspace 0 1"), "the reorder to reach the window manager");
    Dock.WorkspaceSystem.get_default ().reorder_workspace (1, 0);
}

private void launching_starts_focuses_or_shows () {
    show_windows ();
    var context = Gdk.Display.get_default ().get_app_launch_context ();
    fakes.calls.clear ();
    forget_starts ();

    // Not running: start it, on the other GPU when the app asks for it
    app ("org.example.Beta.desktop").launch (context);
    wait_for (() => started ("beta") != null, "beta to start");
    assert_cmpstr (started ("beta").strip (), CompareOperator.EQ, "org.example.Beta discrete");

    app ("org.example.Gamma.desktop").launch (context);
    wait_for (() => fakes.calls.has ("focus 3"), "the only window to be focused");

    var alpha = app ("org.example.Alpha.desktop");
    alpha.launch (context);
    wait_for (() => fakes.calls.has ("show org.example.Alpha.desktop"), "the windows to be shown");

    alpha.launch (context, "compose");
    wait_for (() => started ("alpha-new") != null, "the app action");

    alpha.next_window.begin (false);
    wait_for (() => fakes.calls.has ("focus 2"), "the next window");
    settle (300);
    alpha.next_window.begin (true);
    wait_for (() => fakes.calls.has ("focus 1"), "the previous window");

    alpha.app_action_group.activate_action ("quit", null);
    wait_for (() => fakes.calls.has ("quit org.example.Alpha.desktop"), "quit");
}

private void new_instances_follow_the_desktop_file () {
    // Gamma is not pinned: the dock only knows it while it has a window
    show_windows ();
    var context = Gdk.Display.get_default ().get_app_launch_context ();
    forget_starts ();
    // Alpha has a NewWindow action, Beta says it has only one window, Gamma allows several
    assert_true (app ("org.example.Alpha.desktop").launch_new_instance (context));
    wait_for (() => started ("alpha-new") != null, "a new window");
    assert_false (app ("org.example.Beta.desktop").launch_new_instance (context));
    assert_true (app ("org.example.Gamma.desktop").launch_new_instance (context));
    wait_for (() => started ("gamma") != null, "a new instance");
    assert_null (started ("beta"));
}

private string menu_label (Dock.App target, string action) {
    var menu = target.app_action_menu;
    for (var i = 0; i < menu.get_n_items (); i++) {
        string name, label;
        menu.get_item_attribute (i, Menu.ATTRIBUTE_ACTION, "s", out name);
        if (name == action) {
            menu.get_item_attribute (i, Menu.ATTRIBUTE_LABEL, "s", out label);
            return label;
        }
    }
    return "";
}

private void report_on_battery (bool on_battery) {
    fakes.upower.on_battery = on_battery;
    var properties = new VariantBuilder (new VariantType ("a{sv}"));
    properties.add ("{sv}", "OnBattery", new Variant.boolean (on_battery));
    string[] invalidated = {};
    try {
        fakes.connection.emit_signal (
            null, "/org/freedesktop/UPower", "org.freedesktop.DBus.Properties", "PropertiesChanged",
            new Variant ("(s@a{sv}^as)", "org.freedesktop.UPower", properties.end (), invalidated)
        );
    } catch (Error e) {
        error (e.message);
    }
}

private void graphics_choice_follows_settings_and_power () {
    var beta = app ("org.example.Beta.desktop");
    var preference = Dock.GpuPreference.get_default ();
    assert_cmpstr (menu_label (beta, "app-actions.switcheroo"), CompareOperator.EQ, "Open with Intel Graphics");

    var settings = new Settings ("io.elementary.settings-daemon.graphics");
    var choices = new VariantBuilder (new VariantType ("a{s(ss)}"));
    choices.add ("{s(ss)}", "org.example.Beta", "discrete", "integrated");
    settings.set_value ("app-gpu", choices.end ());
    wait_for (() => preference.get_choice ("org.example.Beta") == "discrete", "the plugged in choice");
    assert_false (preference.use_default_gpu ("org.example.Beta", false));

    var changed = false;
    var handler = preference.changed.connect (() => { changed = true; });
    report_on_battery (true);
    wait_for (() => changed, "the power change");
    preference.disconnect (handler);
    assert_true (preference.on_battery);
    assert_true (preference.use_default_gpu ("org.example.Beta", true));
    assert_cmpstr (menu_label (beta, "app-actions.switcheroo"), CompareOperator.EQ, "Open with NVIDIA Graphics");

    // "Open with ... Graphics" uses the GPU that is not the preferred one
    forget_starts ();
    beta.app_action_group.activate_action ("switcheroo", null);
    wait_for (() => started ("beta") != null, "beta on the other GPU");
    assert_cmpstr (started ("beta").strip (), CompareOperator.EQ, "org.example.Beta discrete");
    settings.reset ("app-gpu");
}

private void launcher_counts_come_over_dbus () {
    var alpha = app ("org.example.Alpha.desktop");
    var launcher = launcher_for ("org.example.Alpha.desktop");
    try {
        var sender = new DBusConnection.for_address_sync (
            Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS"),
            DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION
        );
        // The entry is dropped when the name matching the app leaves the bus
        sender.call_sync (
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "RequestName",
            new Variant ("(su)", "org.example.Alpha", 0), null, DBusCallFlags.NONE, -1
        );

        var properties = new VariantBuilder (new VariantType ("a{sv}"));
        properties.add ("{sv}", "count", new Variant.int64 (7));
        properties.add ("{sv}", "count-visible", new Variant.boolean (true));
        properties.add ("{sv}", "progress", new Variant.double (0.25));
        properties.add ("{sv}", "progress-visible", new Variant.boolean (true));
        sender.emit_signal (
            null, "/org/example/Alpha", "com.canonical.Unity.LauncherEntry", "Update",
            new Variant ("(s@a{sv})", "application://org.example.Alpha.desktop", properties.end ())
        );

        wait_for (() => alpha.current_count == 7 && alpha.progress_visible, "the launcher entry");
        assert_true (alpha.count_visible);
        var labels = all (launcher, typeof (Gtk.Label));
        var shown = false;
        foreach (var label in labels) {
            shown = shown || ((Gtk.Label) label).label == "7";
        }
        assert_true (shown);
        var bars = all (launcher, typeof (Gtk.ProgressBar));
        assert_cmpuint (bars.length, CompareOperator.EQ, 1);
        assert_true (((Gtk.ProgressBar) bars[0]).fraction == 0.25);

        sender.close_sync ();
    } catch (Error e) {
        error (e.message);
    }
    wait_for (() => alpha.current_count == 0 && !alpha.progress_visible, "the entry to be dropped");
    assert_false (alpha.count_visible);
}

private void software_can_uninstall_what_it_knows () {
    var alpha = app ("org.example.Alpha.desktop").app_action_group;
    var beta = app ("org.example.Beta.desktop").app_action_group;
    wait_for (() => alpha.get_action_enabled ("uninstall"), "the component id");
    assert_true (alpha.get_action_enabled ("view-in-appcenter"));
    assert_false (beta.get_action_enabled ("uninstall"));
    fakes.calls.clear ();
    alpha.activate_action ("uninstall", null);
    wait_for (() => fakes.calls.has ("uninstall org.example.alpha"), "the uninstall request");
}

private void recent_files_of_the_app_are_offered () {
    var alpha = app ("org.example.Alpha.desktop");
    var recent = Gtk.RecentManager.get_default ();
    var file = marker ("letter.txt");
    try {
        FileUtils.set_contents (file, "Dear all");
    } catch (FileError e) {
        error (e.message);
    }
    var data = Gtk.RecentData () {
        display_name = "letter.txt",
        mime_type = "text/plain",
        app_name = "Alpha",
        app_exec = "alpha %u"
    };
    assert_true (recent.add_full (File.new_for_path (file).get_uri (), data));
    wait_for (() => {
        alpha.refresh_recent_items ();
        return alpha.recent_menu.get_n_items () == 1;
    }, "the recent file");
    var beta = app ("org.example.Beta.desktop");
    beta.refresh_recent_items ();
    assert_cmpint (beta.recent_menu.get_n_items (), CompareOperator.EQ, 0);

    forget_starts ();
    alpha.app_action_group.activate_action ("open-recent", new Variant.string (File.new_for_path (file).get_uri ()));
    wait_for (() => started ("alpha") != null, "the file to open");
    assert_true (started ("alpha").contains ("letter.txt"));

    var privacy = SettingsSchemaSource.get_default ().lookup ("org.gnome.desktop.privacy", true);
    if (privacy != null) {
        var settings = new Settings ("org.gnome.desktop.privacy");
        settings.set_boolean ("remember-recent-files", false);
        alpha.refresh_recent_items ();
        assert_cmpint (alpha.recent_menu.get_n_items (), CompareOperator.EQ, 0);
        settings.reset ("remember-recent-files");
    }
}

private Gtk.EventController controller_of (Gtk.Widget widget, Type type) {
    var controllers = widget.observe_controllers ();
    for (var i = 0; i < controllers.get_n_items (); i++) {
        var controller = (Gtk.EventController) controllers.get_item (i);
        if (controller.get_type () == type) {
            return controller;
        }
    }
    error ("no %s", type.name ());
}

// What a launcher does with the pointer and a finger, and an app's own menu actions
private void launchers_answer_input () {
    var alpha = app ("org.example.Alpha.desktop");
    var launcher = launcher_for ("org.example.Alpha.desktop");

    var motion = controller_of (launcher, typeof (Gtk.EventControllerMotion));
    Signal.emit_by_name (motion, "motion", 1.0, 1.0);
    Signal.emit_by_name (motion, "leave");
    settle (300);

    Signal.emit_by_name (controller_of (launcher, typeof (Gtk.GestureLongPress)), "pressed", 1.0, 1.0);
    settle (300);

    bool handled = false;
    Signal.emit_by_name (controller_of (launcher, typeof (Gtk.EventControllerScroll)), "scroll", 0.0, 1.0, out handled);
    assert_true (handled == Gdk.EVENT_STOP);

    launcher.notify_property ("moving");
    launcher.notify_property ("state");

    // It bounces while the app starts, and stops when it has not
    alpha.launched ();
    settle (1200);

    forget_starts ();
    var actions = alpha.app_action_menu;
    for (var i = 0; i < actions.get_n_items (); i++) {
        string name;
        actions.get_item_attribute (i, Menu.ATTRIBUTE_ACTION, "s", out name);
        if (name.has_prefix ("app-actions.action.")) {
            alpha.app_action_group.activate_action (name.substring ("app-actions.".length), null);
        }
    }
    wait_for (() => started ("alpha-new") != null, "its action");
}

private void shortcuts_start_the_nth_launcher () {
    fakes.calls.clear ();
    ShellKeyGrabber.init ();
    wait_for (() => fakes.calls.has ("grab <Super>9"), "the shortcuts to be grabbed");
    assert_true (fakes.calls.has ("grab <Super>1"));

    // The second launcher
    var second = (Dock.App) Dock.AppSystem.get_default ().apps.get_item (1);
    assert_cmpstr (second.id, CompareOperator.EQ, "org.example.Beta.desktop");
    forget_starts ();
    fakes.shell.accelerator_activated (fakes.shell.id_of ("<Super>2"), new HashTable<string, Variant> (str_hash, str_equal));
    wait_for (() => started ("beta") != null, "the second launcher to start");

    var keys = new Settings ("io.elementary.dock.keybindings");
    keys.set_strv ("launch-dock-1", { "<Super>a" });
    wait_for (() => fakes.calls.has ("grab <Super>a"), "the new shortcut");
    assert_true (fakes.calls.has ("ungrab"));
}

private void background_apps_can_be_ended () {
    assert_cmpuint (all (manager, typeof (Dock.BackgroundItem)).length, CompareOperator.EQ, 0);
    fakes.monitor.set_apps (fakes.connection, { "org.example.Hidden", "org.example.Stubborn", "org.example.Hidden", "gone" });
    wait_for (() => all (manager, typeof (Dock.BackgroundItem)).length == 1, "the background apps item");

    var item = all (manager, typeof (Dock.BackgroundItem))[0];
    var rows = all (item, typeof (Dock.BackgroundAppRow));
    assert_cmpuint (rows.length, CompareOperator.EQ, 2);

    fakes.calls.clear ();
    foreach (var row in rows) {
        var button = (Gtk.Button) all (row, typeof (Gtk.Button))[0];
        button.clicked ();
    }
    wait_for (() => fakes.calls.has ("action quit"), "the app to be asked to quit");
    // Stubborn does not answer on the bus, so it is killed through Flatpak
    wait_for (() => started ("flatpak") != null, "flatpak kill");
    assert_cmpstr (started ("flatpak").strip (), CompareOperator.EQ, "kill org.example.Stubborn");

    fakes.monitor.set_apps (fakes.connection, {});
    wait_for (() => all (manager, typeof (Dock.BackgroundItem)).length == 0, "the item to go");
}

private void closed_windows_leave_only_pinned_apps () {
    show_windows ();

    // The apps that leave with their windows are freed, and their launchers with them
    var kept = 0;
    foreach (unowned var id in new string[] { "x11:tool", "org.example.Gamma.desktop" }) {
        kept += 2;
        app (id).weak_ref (() => kept--);
        launcher_for (id).weak_ref (() => kept--);
    }

    set_windows ({}, 1);
    wait_for (() => kept == 0, "the closed apps to be freed");
    var system = Dock.AppSystem.get_default ();
    wait_for (() => all (manager, typeof (Dock.Launcher)).length == 2, "only the pinned launchers");
    assert_cmpuint (system.apps.get_n_items (), CompareOperator.EQ, 2);
    assert_false (app ("org.example.Alpha.desktop").running);
    assert_false (app ("org.example.Alpha.desktop").app_action_group.get_action_enabled ("quit"));
}

private void icon_size_resizes_the_items () {
    var settings = new Settings ("io.elementary.dock");
    settings.set_int ("icon-size", 64);
    var launcher = launcher_for ("org.example.Alpha.desktop");
    wait_for (() => launcher.icon_size == 64, "the icon size");
    wait_for (() => launcher_for ("org.example.Beta.desktop").current_pos == 64 + Dock.Launcher.PADDING * 2, "the move");
    settings.reset ("icon-size");
}

private Dock.DesktopIntegration.IconGeometry[] icons () {
    int n_calls;
    return fakes.integration.get_icons (out n_calls);
}

private int icon_calls () {
    int n_calls;
    fakes.integration.get_icons (out n_calls);
    return n_calls;
}

private Dock.DesktopIntegration.IconGeometry? icon_of (uint64 uid) {
    foreach (unowned var icon in icons ()) {
        if (icon.uid == uid) {
            return icon;
        }
    }
    return null;
}

// Longer than the dock waits before it sends the positions
private void let_icons_settle () {
    settle (1200);
}

private void the_shell_is_told_where_the_icons_are () {
    show_windows ();
    wait_for (() => icons ().length == 5, "an icon for every window with a launcher");
    let_icons_settle ();

    // Both windows of one app go into the same icon, and another app's into its own
    var first = icon_of (1);
    var second = icon_of (2);
    var gamma = icon_of (3);
    assert_cmpint (first.x, CompareOperator.EQ, second.x);
    assert_cmpint (first.y, CompareOperator.EQ, second.y);
    assert_cmpint (gamma.x, CompareOperator.GT, first.x);
    assert_cmpint (first.width, CompareOperator.GT, 0);
    assert_cmpint (first.width, CompareOperator.EQ, first.height);
    assert_true (icon_of (6) == null);

    // Changes that move nothing are not sent again
    var calls = icon_calls ();
    show_windows ();
    let_icons_settle ();
    assert_cmpint (icon_calls (), CompareOperator.EQ, calls);

    // A burst of changes is sent once, with where things ended up
    var settings = new Settings ("io.elementary.dock");
    settings.set_int ("icon-size", 56);
    settings.set_int ("icon-size", 64);
    wait_for (() => icon_of (1).width == 64, "the larger icons");
    let_icons_settle ();
    assert_cmpint (icon_calls (), CompareOperator.EQ, calls + 1);
    assert_cmpint (icon_of (3).x, CompareOperator.GT, gamma.x);

    set_windows ({}, 1);
    wait_for (() => icons ().length == 0, "no icons");
}

private void a_shell_without_icon_positions_is_no_trouble () {
    fakes.integration.refuse_icons (true);
    var calls = icon_calls ();
    show_windows ();
    wait_for (() => icon_calls () > calls, "the refused call");
    let_icons_settle ();

    // What was refused is sent again at the next change
    fakes.integration.refuse_icons (false);
    calls = icon_calls ();
    show_windows ();
    wait_for (() => icon_calls () > calls && icons ().length == 5, "the positions");
}

private void losing_the_bus_is_only_a_warning () {
    Test.expect_message (null, LogLevelFlags.LEVEL_WARNING, "*com.canonical.Unity failed*");
    try {
        session_bus.close_sync ();
    } catch (Error e) {
        error (e.message);
    }
    settle (300);
    Test.assert_expected_messages ();
}

/* The dock's singletons (its app list, windows and services) last as long as the program, so each case starts from the
 * same state rather than from new objects: two pinned apps, no windows, plugged in and default settings */
private void set_up (void* fixture) {
    fakes.calls.clear ();
    forget_starts ();
}

private void tear_down (void* fixture) {
    set_windows ({}, 1);
    fakes.integration.set_active (0);
    fakes.monitor.set_apps (fakes.connection, {});
    if (Dock.GpuPreference.get_default ().on_battery) {
        report_on_battery (false);
    }
    new Settings ("io.elementary.settings-daemon.graphics").reset ("app-gpu");
    new Settings ("io.elementary.dock.keybindings").reset ("launch-dock-1");
    new Settings ("io.elementary.dock").reset ("icon-size");
    wait_for (() => all (manager, typeof (Dock.Launcher)).length == 2
        && all (manager, typeof (Dock.BackgroundItem)).length == 0, "the dock as it started");
    settle (300);
}

public static int main (string[] args) {
    try {
        temp_dir = DirUtils.make_tmp ("dock-test-XXXXXX");
    } catch (FileError e) {
        error (e.message);
    }
    DirUtils.create_with_parents (Path.build_filename (temp_dir, "data", "applications"), 0700);
    DirUtils.create_with_parents (Path.build_filename (temp_dir, "bin"), 0700);
    Environment.set_variable ("XDG_DATA_HOME", Path.build_filename (temp_dir, "data"), true);
    Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (temp_dir, "cache"), true);
    Environment.set_variable (
        "PATH", Path.build_filename (temp_dir, "bin") + ":" + Environment.get_variable ("PATH"), true
    );

    if (Environment.find_program_in_path ("dbus-daemon") == null) {
        return 77;
    }

    // Starting the bus unsets DISPLAY, which GTK still needs to reach Xvfb
    var display = Environment.get_variable ("DISPLAY");
    var wayland = Environment.get_variable ("WAYLAND_DISPLAY");
    var bus = new TestDBus (TestDBusFlags.NONE);
    bus.up ();
    if (display != null) {
        Environment.set_variable ("DISPLAY", display, true);
    }
    if (wayland != null) {
        Environment.set_variable ("WAYLAND_DISPLAY", wayland, true);
    }
    // The system services the dock asks are fakes on the same private bus
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", bus.get_bus_address (), true);

    if (!Gtk.init_check ()) {
        bus.stop ();
        return 77;
    }

    // Stopping the private bus at the end must not take the test down with it
    try {
        // Kept, or GLib drops these shared connections and later makes new ones that exit when closed
        session_bus = Bus.get_sync (BusType.SESSION);
        session_bus.exit_on_close = false;
        system_bus = Bus.get_sync (BusType.SYSTEM);
        system_bus.exit_on_close = false;
    } catch (IOError e) {
        error (e.message);
    }

    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);

    fakes = new Fakes (bus.get_bus_address ());

    write_desktop_file (
        "org.example.Alpha.desktop", "Alpha", "alpha",
        "Actions=NewWindow;compose;\n"
        + "[Desktop Action NewWindow]\nName=New Window\nExec=%s\n".printf (marker ("alpha-new.sh"))
        + "[Desktop Action compose]\nName=Compose\nExec=%s\n".printf (marker ("alpha-new.sh"))
    );
    write_desktop_file ("org.example.Beta.desktop", "Beta", "beta", "PrefersNonDefaultGPU=true\nSingleMainWindow=true\n");
    write_desktop_file ("org.example.Gamma.desktop", "Gamma", "gamma", "SingleMainWindow=false\n");
    write_desktop_file ("org.example.Hidden.desktop", "Hidden", "hidden");
    write_desktop_file ("org.example.Stubborn.desktop", "Stubborn", "stubborn");
    try {
        FileUtils.set_contents (marker ("alpha-new.sh"), "#!/bin/sh\necho new > \"%s\"\n".printf (marker ("alpha-new")));
        FileUtils.chmod (marker ("alpha-new.sh"), 0755);
        var bin = Path.build_filename (temp_dir, "bin");
        FileUtils.set_contents (
            Path.build_filename (bin, "flatpak"), "#!/bin/sh\necho \"$*\" > \"%s\"\n".printf (marker ("flatpak"))
        );
        FileUtils.chmod (Path.build_filename (bin, "flatpak"), 0755);
        FileUtils.set_contents (Path.build_filename (bin, "com.oculusdesktop.software"), "#!/bin/sh\n");
        FileUtils.chmod (Path.build_filename (bin, "com.oculusdesktop.software"), 0755);
    } catch (FileError e) {
        error (e.message);
    }

    new Settings ("io.elementary.dock").set_strv (
        "launchers", { "org.example.Alpha.desktop", "org.example.Beta.desktop" }
    );
    Dock.GalaDBus.init.begin ();
    Dock.Unity.get_default ().add_client (Dock.AppSystem.get_default ());

    manager = new Dock.ItemManager ();
    window = new Gtk.Window () {
        child = manager,
        default_width = 900,
        default_height = 200
    };
    window.present ();

    var suite = new TestSuite ("dock");
    suite.add (new TestCase ("launchers-pinned", set_up, (fixture) => pinned_apps_become_launchers (), tear_down));
    suite.add (new TestCase ("launchers-add-remove-reorder", set_up, (fixture) => other_programs_add_and_remove_launchers (), tear_down));
    suite.add (new TestCase ("windows-running-apps", set_up, (fixture) => windows_show_as_running_apps (), tear_down));
    suite.add (new TestCase ("windows-workspaces", set_up, (fixture) => workspaces_are_listed (), tear_down));
    suite.add (new TestCase ("apps-launch", set_up, (fixture) => launching_starts_focuses_or_shows (), tear_down));
    suite.add (new TestCase ("apps-new-instance", set_up, (fixture) => new_instances_follow_the_desktop_file (), tear_down));
    suite.add (new TestCase ("apps-graphics", set_up, (fixture) => graphics_choice_follows_settings_and_power (), tear_down));
    suite.add (new TestCase ("apps-launcher-entry", set_up, (fixture) => launcher_counts_come_over_dbus (), tear_down));
    suite.add (new TestCase ("apps-uninstall", set_up, (fixture) => software_can_uninstall_what_it_knows (), tear_down));
    suite.add (new TestCase ("apps-recent-files", set_up, (fixture) => recent_files_of_the_app_are_offered (), tear_down));
    suite.add (new TestCase ("launchers-input", set_up, (fixture) => launchers_answer_input (), tear_down));
    suite.add (new TestCase ("shortcuts", set_up, (fixture) => shortcuts_start_the_nth_launcher (), tear_down));
    suite.add (new TestCase ("background-apps", set_up, (fixture) => background_apps_can_be_ended (), tear_down));
    suite.add (new TestCase ("windows-closed", set_up, (fixture) => closed_windows_leave_only_pinned_apps (), tear_down));
    suite.add (new TestCase ("launchers-icon-size", set_up, (fixture) => icon_size_resizes_the_items (), tear_down));
    suite.add (new TestCase ("windows-icon-positions", set_up, (fixture) => the_shell_is_told_where_the_icons_are (), tear_down));
    suite.add (new TestCase ("windows-icon-positions-old-shell", set_up, (fixture) => a_shell_without_icon_positions_is_no_trouble (), tear_down));
    TestSuite.get_root ().add_suite ((owned) suite);
    // Closes the session bus, so it stays last and has no fixture, which needs that bus
    Test.add_func ("/dock/theme-colors", () => {
        var provider = Dock.ThemeColors.add_fallbacks (Gdk.Display.get_default ());
        assert_true (provider.to_string ().contains ("dock_bg_color"));
    });
    Test.add_func ("/dock/bus-lost", losing_the_bus_is_only_a_warning);

    var result = Test.run ();
    // Leaving at once: tearing the dock down while the private bus goes away only raises noise
    bus.stop ();
    Process.exit (result);
}
