# The dock's own schema, plus stand-ins for the desktop's that it reads
configure_file(input: meson.project_source_root() / 'data' / 'dock.gschema.xml', output: 'dock.gschema.xml', copy: true)
configure_file(input: 'fixtures' / 'desktop.gschema.xml', output: 'desktop.gschema.xml', copy: true)

test_schemas = custom_target(
    'test-schemas',
    output: 'gschemas.compiled',
    command: [find_program('glib-compile-schemas'), '--strict', '--targetdir=@OUTDIR@', meson.current_build_dir()],
    build_by_default: true
)

test(
    'dock',
    test_program,
    env: [
        'GSETTINGS_BACKEND=memory',
        'GSETTINGS_SCHEMA_DIR=' + meson.current_build_dir(),
    ],
    depends: test_schemas,
    protocol: 'tap',
    timeout: 120
)
