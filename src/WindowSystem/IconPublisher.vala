/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * Oculus Desktop downstream.
 */

/** Tells the shell where the icon of each window is, so that it can minimize windows into them. */
public class Dock.IconPublisher : Object {
    public delegate DesktopIntegration.IconGeometry[] CollectFunc ();

    // Long enough for the dock to be done with moving its icons around
    private const uint DELAY_MS = 500;

    private CollectFunc collect;
    private uint timeout_id = 0;
    private DesktopIntegration.IconGeometry[]? sent = null;

    public IconPublisher (owned CollectFunc collect) {
        this.collect = (owned) collect;
    }

    /** Something may have moved: look again once things are quiet. */
    public void queue () {
        if (timeout_id != 0) {
            Source.remove (timeout_id);
        }

        timeout_id = Timeout.add_once (DELAY_MS, () => {
            timeout_id = 0;
            publish.begin ();
        });
    }

    private async void publish () {
        unowned var desktop_integration = WindowSystem.get_default ().desktop_integration;
        if (desktop_integration == null) {
            return;
        }

        var geometries = collect ();
        if (sent != null && equal (sent, geometries)) {
            return;
        }

        sent = geometries;
        try {
            yield desktop_integration.set_icon_geometries (geometries);
        } catch (Error e) {
            // An older shell does not have the method
            debug ("Could not send the icon positions: %s", e.message);
            sent = null;
        }
    }

    private static bool equal (DesktopIntegration.IconGeometry[] a, DesktopIntegration.IconGeometry[] b) {
        if (a.length != b.length) {
            return false;
        }

        for (int i = 0; i < a.length; i++) {
            if (a[i].uid != b[i].uid || a[i].x != b[i].x || a[i].y != b[i].y
                || a[i].width != b[i].width || a[i].height != b[i].height) {
                return false;
            }
        }

        return true;
    }
}
