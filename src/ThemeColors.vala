/*
 * SPDX-License-Identifier: GPL-3.0
 * SPDX-FileCopyrightText: 2026 Oculus Desktop
 */

/** Colours the stylesheet takes from the theme, for the themes that do not define them. */
namespace Dock.ThemeColors {
    // Only the Stained Glass themes define this colour; under any other theme the surfaces are as before
    private const string FALLBACKS = "@define-color dock_bg_color @bg_color;";

    public static Gtk.CssProvider add_fallbacks (Gdk.Display display) {
        var provider = new Gtk.CssProvider ();
        provider.load_from_string (FALLBACKS);
        Gtk.StyleContext.add_provider_for_display (display, provider, Gtk.STYLE_PROVIDER_PRIORITY_FALLBACK);
        return provider;
    }
}
