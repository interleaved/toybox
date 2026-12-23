#!@BASH@/bin/sh
# dtlv wrapper for the datalevin package.  It runs serv on the jar, and every
# other command on the native binary through the glibc loader.  A missing or
# unrunnable native binary, or DATALEVIN_USE_JVM, routes to the jar.  The package
# install phase fills the @...@ tokens with store paths.  See docs/adr/0019.
set -eu
JAR="@JAR@"
NATIVE="@NATIVE@"

run_jar() {
  exec "@JDK@/bin/java" \
    --add-opens=java.base/java.nio=ALL-UNNAMED \
    --add-opens=java.base/sun.nio.ch=ALL-UNNAMED \
    -jar "$JAR" "$@"
}

run_native() {
  exec "@GLIBC@/lib/@LOADER@" \
    --library-path "@LIBPATH@" \
    --argv0 dtlv "$NATIVE" "$@"
}

# The x86_64 native image needs x86-64-v3 (AVX2).  On a host that lacks it, fall
# back to the jar.  aarch64 needs no such guard.
native_ok() {
  case "$(uname -m)" in
    x86_64) grep -qw avx2 /proc/cpuinfo 2>/dev/null ;;
    *) : ;;
  esac
}

if [ -n "${DATALEVIN_USE_JVM:-}" ]; then run_jar "$@"; fi
if [ "${1:-}" = serv ]; then run_jar "$@"; fi
if [ -x "$NATIVE" ] && native_ok; then run_native "$@"; fi
run_jar "$@"
