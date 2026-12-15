/*
 * Copyright 2022, 2025 elementary, Inc. <https://elementary.io>
 * Copyright 2022 Corentin Noël <tintou@noel.tf>
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Dock.Window : GLib.Object {
    public uint64 uid { get; construct set; }

    public string app_id { get; private set; default = ""; }
    public bool has_focus { get; private set; default = false; }
    public int workspace_index { get; private set; default = 0; }
    public int64 time_appeared_on_workspace { get; private set; default = 0; }
    public bool on_all_workspaces { get; private set; default = false; }

    public string title { get; private set; default = ""; }
    // The icon the app gave this window itself (xdg-toplevel-icon), by name or as a PNG
    public string? own_icon_name { get; private set; default = null; }
    public Bytes? own_icon_png { get; private set; default = null; }
    public bool has_own_icon { get { return own_icon_name != null || own_icon_png != null; } }

    public GLib.Icon icon { get; private set; default = new GLib.ThemedIcon ("application-default-icon"); }

    public Window (uint64 uid) {
        Object (uid: uid);
    }

    public void update_properties (GLib.HashTable<string, Variant> properties) {
        if ("app-id" in properties) {
            app_id = properties["app-id"].get_string ();
        }

        if ("has-focus" in properties) {
            has_focus = (bool) properties["has-focus"];
        }

        if ("workspace-index" in properties) {
            workspace_index = (int) properties["workspace-index"];
        }

        if ("time-appeared-on-workspace" in properties) {
            time_appeared_on_workspace = (int64) properties["time-appeared-on-workspace"];
        }

        if ("on-all-workspaces" in properties) {
            on_all_workspaces = (bool) properties["on-all-workspaces"];
        }

        if ("title" in properties) {
            title = properties["title"].get_string ();
        }

        own_icon_name = "icon-name" in properties ? properties["icon-name"].get_string () : null;
        own_icon_png = "icon-png" in properties ? properties["icon-png"].get_data_as_bytes () : null;

        var app_info = new GLib.DesktopAppInfo (app_id);
        if (app_info != null) {
            var icon = app_info.get_icon ();
            if (icon != null && Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).has_gicon (icon)) {
                this.icon = icon;
            }
        }
    }
}
