#!@BASH@
# claude wrapper for the claude-code package.  It sets the runtime environment,
# following the nixpkgs package, and runs the binary through the glibc loader.
# DISABLE_AUTOUPDATER stops the binary overwriting the read-only store.
# DISABLE_INSTALLATION_CHECKS skips the installer's own checks.
# USE_BUILTIN_RIPGREP=0 sends the tool to Guix ripgrep on PATH.
# CLAUDE_CODE_CERT_STORE defaults to the system trust store, and a caller can
# override it.  The wrapper prepends its own tools to PATH and keeps the caller's
# PATH, so the user's own git still resolves.  The package install phase fills the
# @...@ tokens with store paths.  See docs/adr/0019.
export DISABLE_AUTOUPDATER=1
export DISABLE_INSTALLATION_CHECKS=1
export USE_BUILTIN_RIPGREP=0
export CLAUDE_CODE_CERT_STORE="${CLAUDE_CODE_CERT_STORE:-system}"
export PATH="@PATH@${PATH:+:}$PATH"
export LD_LIBRARY_PATH="@LDPATH@${LD_LIBRARY_PATH:+:}$LD_LIBRARY_PATH"
exec "@LOADER@" --library-path "@GLIBC@/lib" --argv0 claude "@REAL@" "$@"
