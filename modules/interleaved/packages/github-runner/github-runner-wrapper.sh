#!@BASH@
# Dispatcher for the github-runner package.  It is installed once and reached
# through two names on PATH, github-runner-config and github-runner-run.  The
# bracketed names below are patched to store paths when the package builds.
set -eu

# The immutable runner layout in the store.
layout="@LAYOUT@"

# The runner preflight calls ldd and ldconfig, which ship in glibc.
export PATH="@GLIBC@/bin:@GLIBC@/sbin${PATH:+:$PATH}"

# GITHUB_RUNNER_INSTANCE namespaces the directories, so one account runs several
# runners side by side.  It only shapes the XDG default.  An explicit RUNNER_ROOT,
# RUNNER_WORKDIR, RUNNER_TOOL_CACHE, or RUNNER_TEMP still wins.
instance="${GITHUB_RUNNER_INSTANCE:-}"
subdir="${instance:+${instance}-}github-runner"

# Resolve the writable runner root, the workspace, the tool cache, and temp from
# their own env vars, falling back to the XDG base directories.
root="${RUNNER_ROOT:-${XDG_STATE_HOME:-$HOME/.local/state}/${subdir}}"
work="${RUNNER_WORKDIR:-${XDG_DATA_HOME:-$HOME/.local/share}/${subdir}/work}"
tools="${RUNNER_TOOL_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/${subdir}/tools}"
temp="${RUNNER_TEMP:-${XDG_CACHE_HOME:-$HOME/.cache}/${subdir}/temp}"
mkdir -p "$root" "$work" "$tools" "$temp"

# The runner resolves its own root from the real path of its binaries and writes
# its state there.  So the binaries must be real files in the root, not store
# symlinks, or the runner writes into the read-only store and fails.  Only
# externals stays a symlink to Guix node.  The copy repeats only when the
# installed layout moved.
stamp="$root/.github-runner-layout"
if [ "$(cat "$stamp" 2>/dev/null || true)" != "$layout" ]; then
  chmod -R u+w "$root/bin" 2>/dev/null || true
  rm -rf "$root/bin" "$root/externals" "$root"/*.sh "$root"/*.template
  cp -a "$layout/bin" "$root/bin"
  cp -a "$layout"/*.sh "$layout"/*.template "$root/"
  chmod -R u+w "$root/bin" "$root"/*.sh "$root"/*.template
  ln -sfn "$layout/externals" "$root/externals"
  printf '%s' "$layout" > "$stamp"
fi

export RUNNER_TOOL_CACHE="$tools" RUNNER_TEMP="$temp"
cd "$root"

# Branch on the name the dispatcher was reached through.
case "${0##*/}" in
  *-config)
    # The config preflight greps ldconfig output over LD_LIBRARY_PATH for libicu.
    # Point it at icu, so the patched runtime passes the check.  The run path
    # needs none of this, because the RPATH already resolves the libraries.
    export LD_LIBRARY_PATH="@ICU@/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    # Default --work and --disableupdate unless the caller supplies them.
    # --disableupdate is required, because a self-update cannot overwrite the
    # read-only store.
    case " $* " in *" --work "*) : ;; *) set -- "$@" --work "$work" ;; esac
    case " $* " in *" --disableupdate "*) : ;; *) set -- "$@" --disableupdate ;; esac
    exec ./config.sh "$@"
    ;;
  *)
    exec ./run.sh "$@"
    ;;
esac
