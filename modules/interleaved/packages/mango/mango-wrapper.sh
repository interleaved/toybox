#!@BASH@/bin/sh
# mango wrapper for the mango package.  It exports the store-pointing variables,
# MANGO_JAVA for the Java host and MANGO_HOST_DIR for the jars, then runs the
# binary through the glibc loader.  It leaves MANGO_DATA, MANGO_LISTEN, and
# MANGO_WEBVIEW at upstream defaults, for the service.  The package install phase
# fills the @...@ tokens with store paths.  See docs/adr/0019.
set -eu
export MANGO_JAVA="@JDK@/bin/java"
export MANGO_HOST_DIR="@HOSTDIR@"
exec "@GLIBC@/lib/@LOADER@" \
  --library-path "@LIBPATH@" \
  --argv0 mango "@BINARY@" "$@"
