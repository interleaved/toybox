#!@BASH@
# engram wrapper for the engram package.  It adds the native library path that
# datalevin's LMDB extraction needs at runtime, then runs the uberjar on the JVM.
# ENGRAM_JAVA_OPTS passes extra JVM options.  The package install phase fills the
# @...@ tokens with store paths.  See docs/adr/0019.
export LD_LIBRARY_PATH="@LDPATH@${LD_LIBRARY_PATH:+:}$LD_LIBRARY_PATH"
exec "@JAVA@" \
  --add-opens=java.base/java.nio=ALL-UNNAMED \
  --add-opens=java.base/sun.nio.ch=ALL-UNNAMED \
  $ENGRAM_JAVA_OPTS \
  -jar "@JAR@" "$@"
