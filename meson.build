project(
  'com.oculusdesktop.dock',
  'vala', 'c',
  version: '27.0',
  meson_version: '>=0.58'
)

cc = meson.get_compiler('c')
vala = meson.get_compiler('vala')

gnome = import('gnome')
i18n = import('i18n')

add_global_arguments('-DGETTEXT_PACKAGE="@0@"'.format (meson.project_name()), language:'c')
add_project_arguments('-DGNOME_DESKTOP_USE_UNSTABLE_API', language: 'c')

vala_flags = []
if get_option('workspace-switcher')
    vala_flags = ['--define', 'WORKSPACE_SWITCHER']
endif

add_project_arguments(vala_flags, language: 'vala')

glib_version = '2.74'
gio_dep = dependency('gio-2.0', version: '>=@0@'.format(glib_version))
gio_unix_dep = dependency('gio-unix-2.0', version: '>=@0@'.format(glib_version))
glib_dep = dependency('glib-2.0', version: '>=@0@'.format(glib_version))
gobject_dep = dependency('gobject-2.0', version: '>=@0@'.format(glib_version))
gtk_dep = dependency('gtk4')
gtk_wayland_dep = dependency('gtk4-wayland')
granite_dep = dependency('granite-7', version: '>=7.7.0')
adw_dep = dependency('libadwaita-1')
gnome_desktop_dep = dependency('gnome-desktop-4')
m_dep = cc.find_library('m')
wl_client_dep = dependency('wayland-client')
gtk_layer_shell_dep = dependency('gtk4-layer-shell-0')

subdir('protocol')

# gtk4-layer-shell has to be linked before libwayland-client, or it can't hook into it
dependencies = [
    gtk_layer_shell_dep,
    gio_dep,
    gio_unix_dep,
    glib_dep,
    gobject_dep,
    gtk_dep,
    gtk_wayland_dep,
    granite_dep,
    adw_dep,
    gnome_desktop_dep,
    m_dep,
    wl_client_dep,
    oculus_desktop_shell_dep
]

gnome.post_install(glib_compile_schemas: true)

subdir('data')
subdir('po')
subdir('src')

# Declared here because the program's sources are in several folders under src
test_sources = []
foreach source : dock_sources
    if source.full_path().split('/')[-1] != 'Application.vala'
        test_sources += source
    endif
endforeach

test_program = executable(
    'test-dock',
    gresource, test_sources, files('tests' / 'dock-test.vala', 'tests' / 'fakes.vala'),
    dependencies: dependencies,
    build_by_default: false
)

subdir('tests')
