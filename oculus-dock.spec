
Name:           oculus-dock
Version:        27.0
Release:        %autorelease -b 21
Summary:        Dock for launching apps and switching windows
License:        GPL-3.0-or-later
URL:            https://github.com/oculus-desktop/oculus-dock
# This spec lives in the source repository; the archive is "git archive" of the released commit
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  meson
BuildRequires:  xorg-x11-server-Xvfb
BuildRequires:  dbus-daemon
BuildRequires:  gcc
BuildRequires:  vala
BuildRequires:  gettext
BuildRequires:  desktop-file-utils
BuildRequires:  libappstream-glib
BuildRequires:  sassc
BuildRequires:  git
BuildRequires:  pkgconfig(gio-2.0)
BuildRequires:  pkgconfig(gio-unix-2.0)
BuildRequires:  pkgconfig(glib-2.0)
BuildRequires:  pkgconfig(gnome-desktop-4)
BuildRequires:  pkgconfig(gobject-2.0)
BuildRequires:  pkgconfig(granite-7)
BuildRequires:  pkgconfig(gtk4)
BuildRequires:  pkgconfig(gtk4-wayland)
BuildRequires:  pkgconfig(gtk4-layer-shell-0)
BuildRequires:  pkgconfig(libadwaita-1)
BuildRequires:  pkgconfig(wayland-client)
BuildRequires:  pkgconfig(wayland-scanner)
Requires:       oculus-gala >= 27.0-21

%description
The dock of Oculus Desktop: pinned and running apps, their windows and their
progress.

It originated at elementary OS (https://github.com/elementary/dock) and is now
maintained by Oculus Desktop.

%prep
%autosetup

%build
%meson 
%meson_build

%install
%meson_install
%find_lang com.oculusdesktop.dock

%check
xvfb-run -a dbus-run-session -- meson test -C %{_vpath_builddir} --print-errorlogs

%files -f com.oculusdesktop.dock.lang
%license LICENSE
%{_bindir}/com.oculusdesktop.dock
%{_datadir}/glib-2.0/schemas/com.oculusdesktop.dock.gschema.xml
%{_metainfodir}/com.oculusdesktop.dock.metainfo.xml

%changelog
%autochangelog
