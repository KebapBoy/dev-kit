#!/usr/bin/env bash
# Runs the tests of the commands (test/dev-kit/commands.sh) once, without building the feature: in
# the throwaway container of just test-commands, which has node and npm, so the tests of
# package.json run as well. Installs the commands from the working tree the way the feature does.
set -uo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
mkdir -p /usr/local/lib/dev-kit
cp "$root"/src/dev-kit/lib/*.sh /usr/local/lib/dev-kit/
cp "$root/VERSION" /usr/local/lib/dev-kit/VERSION
install -m 0755 "$root/src/dev-kit/bin/dev-kit" /usr/local/bin/dev-kit

failed=0
# Like check of dev-container-features-test-lib, but each test in a subshell of its own
check() {
    local name=$1 out line
    shift
    if out=$("$@" 2>&1); then
        echo "ok: $name"
    else
        echo "FAILED: $name"
        while IFS= read -r line; do printf '    %s\n' "$line"; done <<< "$out"
        failed=$((failed + 1))
    fi
}

# shellcheck source=test/dev-kit/commands.sh
source "$root/test/dev-kit/commands.sh"

if ((failed > 0)); then
    echo "test/commands.sh: $failed check(s) failed" >&2
    exit 1
fi
