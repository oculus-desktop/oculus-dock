/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2024-2025 elementary, Inc. (https://elementary.io)
 */

public class Dock.AppSystem : Object, UnityClient {
    private static Settings settings;
    private static GLib.Once<AppSystem> instance;

    static construct {
        settings = new Settings ("io.elementary.dock");
    }

    public static unowned AppSystem get_default () {
        return instance.once (() => { return new AppSystem (); });
    }

    private ListStore apps_store;
    public ListModel apps { get { return apps_store; } }

    private GLib.HashTable<unowned string, App> id_to_app;

    private AppSystem () { }

    construct {
        apps_store = new ListStore (typeof (App));
        apps_store.items_changed.connect (save_pinned);

        id_to_app = new HashTable<unowned string, App> (str_hash, str_equal);
    }

    public App? get_app (string id) {
        return id_to_app[id];
    }

    // Apps that were replaced by another one under a new ID: a launcher saved before keeps working, and is saved again
    // under the new ID. Only when the new app is installed, so the old one stays pinned until then.
    private string replaced_app_id (string id) {
        if (id == "org.gnome.Epiphany.desktop" && new DesktopAppInfo ("com.oculusdesktop.web.desktop") != null) {
            return "com.oculusdesktop.web.desktop";
        }

        // Renamed apps keep their place
        string[] old_ids = { "com.oculusdesktop.settings.desktop", "com.oculusdesktop.wingpanel.desktop" }; // orbylis-keep
        string[] new_ids = { "org.orbylis.settings.desktop", "org.orbylis.panel.desktop" };
        for (int i = 0; i < old_ids.length; i++) {
            if (id == old_ids[i] && new DesktopAppInfo (new_ids[i]) != null) {
                return new_ids[i];
            }
        }

        return id;
    }

    public async void load () {
        foreach (string saved_id in settings.get_strv ("launchers")) {
            var app_id = replaced_app_id (saved_id);

            // Skip IDs that are saved more than once
            if (app_id in id_to_app) {
                continue;
            }

            var app_info = new GLib.DesktopAppInfo (app_id);
            add_app (app_info, true);
        }

        yield sync_windows ();
        WindowSystem.get_default ().notify["windows"].connect (sync_windows);
    }

    private App add_app (DesktopAppInfo app_info, bool pinned, string? id = null, bool synthetic = false) {
        var app = new App (app_info, pinned, id, synthetic);
        app.removed.connect (remove_app);
        app.notify["pinned"].connect (save_pinned);
        id_to_app[app.id] = app;
        apps_store.append (app);
        return app;
    }

    private void remove_app (App app) {
        id_to_app.remove (app.id);

        uint pos;
        if (apps_store.find (app, out pos)) {
            apps_store.remove (pos);
        }
    }

    public void reorder_app (uint pos, uint new_pos) {
        var app = apps_store.get_item (pos);
        apps_store.remove (pos);
        apps_store.insert (new_pos, app);
    }

    private void save_pinned () {
        string[] new_pinned_ids = {};

        for (uint i = 0; i < apps_store.get_n_items (); i++) {
            var app = (App) apps_store.get_item (i);
            if (app.pinned && !app.synthetic) {
                new_pinned_ids += app.id;
            }
        }

        settings.set_strv ("launchers", new_pinned_ids);
    }

    public async void sync_windows () {
        var windows = WindowSystem.get_default ().windows;

        var app_window_list = new GLib.HashTable<App, GLib.GenericArray<Window>> (direct_hash, direct_equal);
        foreach (var window in windows) {
            App? app = id_to_app[window.app_id];
            if (app == null) {
                var app_info = new GLib.DesktopAppInfo (window.app_id);
                if (app_info != null) {
                    app = add_app (app_info, false);
                } else if (window.has_own_icon) {
                    // No desktop file, but the window has an icon of its own: that is what the Dock shows
                    app_info = create_window_app_info (window);
                    if (app_info == null) {
                        continue;
                    }

                    app = add_app (app_info, false, window.app_id, true);
                } else {
                    continue;
                }
            }

            var window_list = app_window_list.get (app);
            if (window_list == null) {
                var new_window_list = new GLib.GenericArray<Window> ();
                new_window_list.add (window);
                app_window_list.set (app, new_window_list);
            } else {
                window_list.add (window);
            }
        }

        foreach (var app in id_to_app.get_values ()) {
            app.update_windows (app_window_list[app]);
            app_window_list.remove (app);
        }
    }

    /** An app info for an app without a desktop file, with the icon and the title of its window. */
    private GLib.DesktopAppInfo? create_window_app_info (Window window) {
        string? icon = window.own_icon_name;

        if (icon == null && window.own_icon_png != null) {
            var dir = Path.build_filename (Environment.get_user_cache_dir (), "oculus-dock", "window-icons");
            var path = Path.build_filename (dir, "%s.png".printf (window.app_id.replace (":", "-")));
            try {
                DirUtils.create_with_parents (dir, 0700);
                FileUtils.set_data (path, window.own_icon_png.get_data ());
                icon = path;
            } catch (Error e) {
                warning ("Could not save the icon of a window: %s", e.message);
            }
        }

        if (icon == null) {
            return null;
        }

        var key_file = new KeyFile ();
        key_file.set_string ("Desktop Entry", "Type", "Application");
        key_file.set_string ("Desktop Entry", "Name", window.title != "" ? window.title : window.app_id);
        key_file.set_string ("Desktop Entry", "Exec", "true");
        key_file.set_string ("Desktop Entry", "Icon", icon);
        key_file.set_boolean ("Desktop Entry", "NoDisplay", true);

        return new GLib.DesktopAppInfo.from_keyfile (key_file);
    }

    public App? add_app_for_id (string app_id) {
        if (app_id in id_to_app) {
            id_to_app[app_id].pinned = true;
            return id_to_app[app_id];
        }

        var app_info = new DesktopAppInfo (app_id);

        if (app_info == null) {
            warning ("App not found: %s", app_id);
            return null;
        }

        return add_app (app_info, true);
    }

    public void remove_app_by_id (string app_id) {
        if (app_id in id_to_app) {
            id_to_app[app_id].pinned = false;
        }
    }

    public string[] list_launchers () {
        return settings.get_strv ("launchers");
    }

    private void update_launcher_entry (string sender_name, GLib.Variant parameters, bool is_retry = false) {
        if (!is_retry) {
            // Wait to let further update requests come in to catch the case where one application
            // sends out multiple LauncherEntry-updates with different application-uris, e.g. Nautilus
            Idle.add (() => {
                update_launcher_entry (sender_name, parameters, true);
                return false;
            });

            return;
        }

        string app_uri;
        VariantIter prop_iter;
        parameters.get ("(sa{sv})", out app_uri, out prop_iter);

        var app_id = app_uri.replace ("application://", "");
        if (id_to_app[app_id] != null) {
            id_to_app[app_id].perform_unity_update (prop_iter);
        } else {
            critical ("unable to update missing launcher: %s", app_id);
        }
    }

    private void remove_launcher_entry (string sender_name) {
        var app_id = sender_name + ".desktop";
        if (id_to_app[app_id] != null) {
            id_to_app[app_id].remove_launcher_entry ();
        }
    }
}
