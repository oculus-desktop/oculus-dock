/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2023-2026 elementary, Inc. (https://elementary.io)
 */

 public class Dock.ItemManager : Gtk.Box {
    private static Settings settings;

    private ItemGroup app_group;
    private IconPublisher icon_publisher;

    public Launcher? added_launcher { get; set; default = null; }

#if WORKSPACE_SWITCHER
    private Gtk.Separator separator;
    private DynamicWorkspaceIcon dynamic_workspace_item;
#endif

    static construct {
        settings = new Settings ("io.elementary.dock");
    }

    construct {
        app_group = new ItemGroup (AppSystem.get_default ().apps, (obj) => new Launcher ((App) obj));
        app_group.reorder_requested.connect (AppSystem.get_default ().reorder_app);

        var background_item = new BackgroundItem ();
        var background_group = new ItemGroup (background_item.group_model, (obj) => (BackgroundItem) obj);

#if WORKSPACE_SWITCHER
        separator = new Gtk.Separator (VERTICAL) {
            margin_top = Launcher.PADDING
        };
        settings.bind ("icon-size", separator, "height-request", GET);

        var separator_box = new Gtk.Box (VERTICAL, 0);
        separator_box.append (new TopMargin ());
        separator_box.append (separator);

        var workspace_system = WorkspaceSystem.get_default ();
        var workspace_group = new ItemGroup (workspace_system.workspaces, (obj) => new WorkspaceIconGroup ((Workspace) obj));
        workspace_group.reorder_requested.connect (workspace_system.reorder_workspace);

        dynamic_workspace_item = new DynamicWorkspaceIcon ();
#endif

        append (app_group);
        append (background_group);
#if WORKSPACE_SWITCHER
        append (separator_box);
        append (workspace_group);
        append (dynamic_workspace_item);
#endif
        overflow = VISIBLE;

        var drop_target_file = new Gtk.DropTarget (typeof (File), COPY) {
            preload = true
        };
        add_controller (drop_target_file);

        double drop_x, drop_y;
        drop_target_file.enter.connect ((x, y) => {
            drop_x = x;
            drop_y = y;
            return COPY;
        });

        drop_target_file.notify["value"].connect (() => {
            if (drop_target_file.get_value () == null) {
                return;
            }

            if (drop_target_file.get_value ().get_object () == null) {
                return;
            }

            if (!(drop_target_file.get_value ().get_object () is File)) {
                return;
            }

            var file = (File) drop_target_file.get_value ().get_object ();
            var app_info = new DesktopAppInfo.from_filename (file.get_path ());

            if (app_info == null) {
                return;
            }

            var app_system = AppSystem.get_default ();

            var app = app_system.get_app (app_info.get_id ());
            if (app != null) {
                app.pinned = true;
                drop_target_file.reject ();
                return;
            }

            app = app_system.add_app_for_id (app_info.get_id ());

            for (var child = app_group.get_first_child (); child != null; child = child.get_next_sibling ()) {
                if (child is Launcher && child.app == app) {
                    added_launcher = (Launcher) child;
                    added_launcher.moving = true;
                    break;
                }
            }
        });

        BaseItem? current_base_item = null;
        drop_target_file.motion.connect ((x, y) => {
            if (added_launcher == null) {
                current_base_item = null;
                return COPY;
            }

            var base_item = (BaseItem) pick (x, y, DEFAULT).get_ancestor (typeof (BaseItem));
            if (base_item == current_base_item) {
                return COPY;
            }

            current_base_item = base_item;

            if (base_item != null) {
                Graphene.Point translated;
                compute_point (base_item, { (float) x, (float) y}, out translated);
                base_item.calculate_dnd_move (added_launcher, translated.x, translated.y);
            }

            return COPY;
        });

        drop_target_file.leave.connect (() => {
            current_base_item = null;

            if (added_launcher != null) {
                //Without idle it crashes when the cursor is above the launcher
                Idle.add (() => {
                    added_launcher.app.pinned = false;
                    added_launcher = null;
                    return Source.REMOVE;
                });
            }
        });

        drop_target_file.drop.connect (() => {
            if (added_launcher != null) {
                added_launcher.moving = false;
                added_launcher = null;
                return true;
            }
            return false;
        });

        icon_publisher = new IconPublisher (collect_icon_geometries);
        AppSystem.get_default ().apps.items_changed.connect (() => icon_publisher.queue ());
        WindowSystem.get_default ().notify["windows"].connect (() => icon_publisher.queue ());
        WindowSystem.get_default ().notify["desktop-integration"].connect (() => icon_publisher.queue ());
        settings.changed["icon-size"].connect (() => icon_publisher.queue ());

        // The dock is mapped again when the monitors change, so only load on the first time
        var loaded = false;
        map.connect (() => {
            if (loaded) {
                return;
            }

            loaded = true;
            AppSystem.get_default ().load.begin ();
            background_item.load ();
#if WORKSPACE_SWITCHER
            WorkspaceSystem.get_default ().load.begin ();
#endif
        });
    }

    public override void size_allocate (int width, int height, int baseline) {
        base.size_allocate (width, height, baseline);
        icon_publisher.queue ();
    }

    /** One entry for each window that has an icon in the dock. */
    private DesktopIntegration.IconGeometry[] collect_icon_geometries () {
        DesktopIntegration.IconGeometry[] geometries = {};
        unowned var window = get_root () as Gtk.Window;
        if (window == null) {
            return geometries;
        }

        for (var child = app_group.get_first_child (); child != null; child = child.get_next_sibling ()) {
            unowned var launcher = child as Launcher;
            if (launcher == null) {
                continue;
            }

            Graphene.Rect bounds;
            if (!launcher.get_icon_bounds (window, out bounds)) {
                continue;
            }

            foreach (unowned var app_window in launcher.app.windows) {
                geometries += DesktopIntegration.IconGeometry () {
                    uid = app_window.uid,
                    x = (int) Math.roundf (bounds.origin.x),
                    y = (int) Math.roundf (bounds.origin.y),
                    width = (int) Math.roundf (bounds.size.width),
                    height = (int) Math.roundf (bounds.size.height)
                };
            }
        }

        return geometries;
    }
}
