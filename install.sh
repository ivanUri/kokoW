#!/bin/sh
# Builds the kokow command from source and installs it for the current user.
#   KOKOW_HOME    install directory (default: ~/.kokow)
#   KOKOW_SOURCE  use this checkout instead of cloning
set -eu

fail() { echo "kokow install: $*" >&2; exit 1; }

command -v zig >/dev/null 2>&1 || fail "Zig 0.17.1 is required: https://ziglang.org/download/"
version=$(zig version)
[ "$version" = "0.17.1" ] || echo "warning: KokoW is built and tested with Zig 0.17.1, found $version" >&2

dest=${KOKOW_HOME:-"$HOME/.kokow"}
source=${KOKOW_SOURCE:-}
if [ -z "$source" ]; then
  command -v git >/dev/null 2>&1 || fail "Git is required."
  temporary=$(mktemp -d)
  trap 'rm -rf "$temporary"' EXIT
  git clone --quiet --depth 1 https://github.com/ivanUri/kokoW "$temporary"
  source=$temporary
fi

(cd "$source" && zig build cli -Doptimize=ReleaseSafe --prefix "$dest")

echo "Installed kokow to $dest/bin"
case ":$PATH:" in
  *":$dest/bin:"*) ;;
  *) echo "Add it to your PATH: export PATH=\"$dest/bin:\$PATH\"" ;;
esac
