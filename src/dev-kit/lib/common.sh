# shellcheck shell=bash
# Helpers shared by the dev-kit commands (sourced, not run)

# Messages can carry text from elsewhere (a webhook's or health URL's answer, a file name), so every
# byte outside printable ASCII is shown as ?: escape sequences, line breaks, 8-bit control
# characters and bidi overrides alike (in the C locale, whatever the locale of the container)
info() {
    local LC_ALL=C message="$*"
    printf 'dev-kit: %s\n' "${message//[^[:print:]]/?}" >&2
}

die() {
    info "$@"
    exit 1
}

# Filters text from elsewhere for the terminal like info does: every byte outside printable ASCII
# except the tab becomes ? (a letter such as ü shows as ??)
sanitize_ascii() {
    LC_ALL=C sed $'s/[^[:print:]\t]/?/g'
}

# Changes to the top directory of the git repository the command runs in
cd_repo_root() {
    local root
    root=$(git rev-parse --show-toplevel 2> /dev/null) || die "not inside a git repository"
    cd "$root" || die "cannot change to $root"
}

# Fails unless the working tree and the index are clean
require_clean_tree() {
    [[ -z "$(git status --porcelain)" ]] || die "the working tree has uncommitted changes"
}

# Fails unless the current branch is $1
require_branch() {
    local branch
    branch=$(git symbolic-ref --quiet --short HEAD) || die "not on a branch"
    [[ "$branch" == "$1" ]] || die "on branch $branch, not $1"
}

# True if $1 is a version x.y.z
is_version() {
    [[ "$1" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]
}

# True if version $1 is greater than version $2
version_gt() {
    [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)" == "$1" ]]
}
