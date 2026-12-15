/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2022-2026 elementary, Inc. (https://elementary.io)
 */

public class Dock.MainWindow : Gtk.ApplicationWindow {
    private class Container : Gtk.Widget {
        class construct {
            set_css_name ("dock");
        }

        construct {
            vexpand = true;
        }
    }

    private Settings transparency_settings;
    private static Settings settings = new Settings ("io.elementary.dock");

    private static Settings? behavior_settings;

    private OculusDesktop.Shell? desktop_shell;
    private OculusDesktop.SurfaceExtras? surface_extras;

    private ItemManager item_manager;
    private WindowDragManager window_drag_manager;
    private bool initialized_blur = false;
    private int border_radius = 0;

    class construct {
        set_css_name ("dock-window");
    }

    construct {
        overflow = VISIBLE;
        resizable = false;

        // The dock is a layer-shell surface on the top layer, centered at the bottom of the screen. Its surface also holds
        // room for shadows and bouncing icons, so the exclusive zone and the input region are set to the dock proper.
        GtkLayerShell.init_for_window (this);
        GtkLayerShell.set_namespace (this, "dock");
        GtkLayerShell.set_layer (this, TOP);
        GtkLayerShell.set_anchor (this, BOTTOM, true);
        GtkLayerShell.set_keyboard_mode (this, ON_DEMAND);
        init_monitor ();
        titlebar = new Gtk.Label ("") { visible = false };

        var dock_box = new Gtk.Box (VERTICAL, 0);
        dock_box.append (new TopMargin ());
        dock_box.append (new Container ());
        dock_box.append (new BottomMargin ());

        item_manager = new ItemManager ();

        // Don't clip launchers to dock background https://github.com/elementary/dock/issues/275
        var overlay = new Gtk.Overlay () {
            child = dock_box
        };
        overlay.add_overlay (item_manager);

        var size_group = new Gtk.SizeGroup (Gtk.SizeGroupMode.BOTH);
        size_group.add_widget (dock_box);
        size_group.add_widget (item_manager);

        child = overlay;

        remove_css_class ("background");

        // Fixes DnD reordering of launchers failing on a very small line between two launchers
        var drop_target_launcher = new Gtk.DropTarget (typeof (Launcher), MOVE);
        item_manager.add_controller (drop_target_launcher);

        item_manager.realize.connect (init_panel);

        settings.changed["autohide-mode"].connect (() => {
            if (surface_extras != null) {
                surface_extras.set_hide_mode ((OculusDesktop.HideMode) settings.get_enum ("autohide-mode"));
            }

            update_layer_geometry ();
        });

        var transparency_schema = SettingsSchemaSource.get_default ().lookup ("io.elementary.desktop.wingpanel", true);
        if (transparency_schema != null && transparency_schema.has_key ("use-transparency")) {
            transparency_settings = new Settings ("io.elementary.desktop.wingpanel");
            transparency_settings.changed["use-transparency"].connect (update_transparency);
            update_transparency ();
        }

        window_drag_manager = new WindowDragManager (this);
    }

    private void update_transparency () {
        if (transparency_settings.get_boolean ("use-transparency")) {
            remove_css_class ("reduce-transparency");
        } else {
            add_css_class ("reduce-transparency");

        }
    }

    /** The dock can be put on another display with the dock-monitor setting of the shell. */
    private void init_monitor () {
        var schema = SettingsSchemaSource.get_default ().lookup ("io.elementary.desktop.wm.behavior", true);
        if (schema == null || !schema.has_key ("dock-monitor")) {
            return;
        }

        behavior_settings = new Settings ("io.elementary.desktop.wm.behavior");
        behavior_settings.changed["dock-monitor"].connect (update_monitor);
        get_display ().get_monitors ().items_changed.connect (update_monitor);
        update_monitor ();
    }

    private void update_monitor () {
        Gdk.Monitor? target = null;

        var connector = behavior_settings.get_string ("dock-monitor");
        if (connector != "") {
            var monitors = get_display ().get_monitors ();
            for (uint i = 0; i < monitors.get_n_items (); i++) {
                var monitor = (Gdk.Monitor) monitors.get_item (i);
                if (monitor.connector == connector) {
                    target = monitor;
                    break;
                }
            }
        }

        // No monitor lets the compositor choose, which is the primary one
        if (GtkLayerShell.get_monitor (this) != target) {
            GtkLayerShell.set_monitor (this, target);
        }
    }

    public override void size_allocate (int width, int height, int baseline) {
        base.size_allocate (width, height, baseline);
        update_layer_geometry ();
    }

    private int get_shadow_size () {
        // The surface is wider than the dock by the room for icons that bounce
        return (get_width () - item_manager.get_width ()) / 2;
    }

    /**
     * Gives the shell the parts of the surface that are the dock itself: the room it takes from windows (when it never
     * hides), where it takes input and where it is visible.
     */
    private void update_layer_geometry () {
        var width = get_width ();
        var height = get_height ();
        if (width <= 0 || height <= 0 || item_manager.get_width () <= 0) {
            return;
        }

        var item_manager_width = item_manager.get_width ();
        var shadow_size = get_shadow_size ();
        var top_margin = TopMargin.SIZE + shadow_size;

        // A dock that hides doesn't keep windows out of its way
        GtkLayerShell.set_exclusive_zone (this, settings.get_enum ("autohide-mode") == 0 ? height - (top_margin - 1) : 0);

        var surface = get_surface ();
        if (surface == null) {
            return;
        }

        // manually set input region since container's shadow are is the content of the window and it still gets window events
        surface.set_input_region (new Cairo.Region.rectangle ({
            shadow_size,
            top_margin,
            item_manager_width,
            height - top_margin
        }));

        if (surface_extras != null) {
            surface_extras.set_content_insets (shadow_size, shadow_size, top_margin - 1, shadow_size);
            update_blur ();
        }
    }

    private void update_blur () {
        if (initialized_blur) {
            return;
        }

        var new_snapshot = new Gtk.Snapshot ();
        snapshot (new_snapshot);

        var widget_border_radius = RenderNodeWalker.get_first_border_radius (new_snapshot.free_to_node (), null);

        if (widget_border_radius != null) {
            border_radius = widget_border_radius;
        }

        initialized_blur = true;

        var shadow_size = get_shadow_size ();
        surface_extras.add_blur (shadow_size, shadow_size, TopMargin.SIZE + shadow_size - 1, shadow_size + BottomMargin.get_size (), border_radius);
    }

    public void registry_handle_global (Wl.Registry wl_registry, uint32 name, string @interface, uint32 version) {
        if (@interface == "oculus_desktop_shell_v1") {
            desktop_shell = wl_registry.bind<OculusDesktop.Shell> (name, ref OculusDesktop.Shell.iface, uint32.min (version, 2));
        }
    }

    private static Wl.RegistryListener registry_listener;
    private void init_panel () {
        if (desktop_shell != null) {
            return;
        }

        registry_listener.global = registry_handle_global;
        unowned var display = Gdk.Display.get_default ();
        if (!(display is Gdk.Wayland.Display)) {
            return;
        }

        unowned var wl_display = ((Gdk.Wayland.Display) display).get_wl_display ();
        var wl_registry = wl_display.get_registry ();
        wl_registry.add_listener (
            registry_listener,
            this
        );

        if (wl_display.roundtrip () < 0 || desktop_shell == null || desktop_shell.get_version () < 2) {
            return;
        }

        unowned var surface = get_surface ();
        if (!(surface is Gdk.Wayland.Surface)) {
            return;
        }

        unowned var wl_surface = ((Gdk.Wayland.Surface) surface).get_wl_surface ();
        surface_extras = desktop_shell.get_surface_extras (wl_surface);
        surface_extras.set_hide_mode ((OculusDesktop.HideMode) settings.get_enum ("autohide-mode"));
#if WORKSPACE_SWITCHER
        surface_extras.request_visible_in_multitasking_view ();
#endif
        update_layer_geometry ();
    }
}
