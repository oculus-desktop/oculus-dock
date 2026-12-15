/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Client bindings for oculus-desktop-shell-v1 (version 2), downstream only.
 */

namespace OculusDesktop {
    [CCode (cheader_filename = "oculus-desktop-shell-v1-client-protocol.h", cname = "struct oculus_desktop_shell_v1", cprefix = "oculus_desktop_shell_v1_", free_function = "oculus_desktop_shell_v1_destroy")]
    public class Shell : Wl.Proxy {
        [CCode (cheader_filename = "oculus-desktop-shell-v1-client-protocol.h", cname = "oculus_desktop_shell_v1_interface")]
        public static Wl.Interface iface;
        public void make_desktop (Wl.Surface surface, string connector);
        public void set_launcher_key (uint32 enabled);
        public SurfaceExtras get_surface_extras (Wl.Surface surface);
    }

    [CCode (cheader_filename = "oculus-desktop-shell-v1-client-protocol.h", cname = "enum oculus_surface_extras_v1_hide_mode", cprefix = "OCULUS_SURFACE_EXTRAS_V1_HIDE_MODE_", has_type_id = false)]
    public enum HideMode {
        NEVER,
        MAXIMIZED_FOCUS_WINDOW,
        OVERLAPPING_FOCUS_WINDOW,
        OVERLAPPING_WINDOW,
        ALWAYS
    }

    [CCode (cheader_filename = "oculus-desktop-shell-v1-client-protocol.h", cname = "struct oculus_surface_extras_v1", cprefix = "oculus_surface_extras_v1_", free_function = "oculus_surface_extras_v1_destroy")]
    public class SurfaceExtras : Wl.Proxy {
        public void set_hide_mode (HideMode hide_mode);
        public void request_visible_in_multitasking_view ();
        public void set_content_insets (uint left, uint right, uint top, uint bottom);
        public void make_desktop ();
        public void add_blur (uint left, uint right, uint top, uint bottom, uint clip_radius);
        public void remove_blur ();
    }
}
