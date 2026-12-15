dep_scanner = dependency('wayland-scanner', native: true)
prog_scanner = find_program(dep_scanner.get_variable(pkgconfig: 'wayland_scanner'))

# oculus-desktop-shell-v1: tells the shell how a layer surface behaves (hide mode, blur). Downstream only.
protocol_file = files('oculus-desktop-shell-v1.xml')

oculus_desktop_shell_sources = []
oculus_desktop_shell_sources += custom_target(
	'oculus-desktop-shell-v1-client-protocol.h',
	command: [ prog_scanner, 'client-header', '@INPUT@', '@OUTPUT@' ],
	input: protocol_file,
	output: 'oculus-desktop-shell-v1-client-protocol.h',
)

output_type = 'private-code'
if dep_scanner.version().version_compare('< 1.14.91')
    output_type = 'code'
endif
oculus_desktop_shell_sources += custom_target(
	'oculus-desktop-shell-v1-protocol.c',
	command: [ prog_scanner, output_type, '@INPUT@', '@OUTPUT@' ],
	input: protocol_file,
	output: 'oculus-desktop-shell-v1-protocol.c',
)

oculus_desktop_shell_dep = declare_dependency(
    dependencies: [
        vala.find_library('oculus-desktop-shell-client', dirs: meson.current_source_dir()),
        dependency('wayland-client'),
    ],
    include_directories: include_directories('.'),
    sources: oculus_desktop_shell_sources
)
