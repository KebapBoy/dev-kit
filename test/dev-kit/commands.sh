# shellcheck shell=bash
# Tests of the dev-kit commands, sourced by test.sh after dev-container-features-test-lib. Each test
# works in a throwaway repository and never needs the network.

# A new repository on main with a CHANGELOG.md that has an entry under [Unreleased] and compare
# links; $1 is the remote it pushes to (a bare repository), if any
new_repo() {
    local dir
    dir=$(mktemp -d)
    git -C "$dir" init --quiet --initial-branch=main
    git -C "$dir" config user.name "Test"
    git -C "$dir" config user.email "test@example.com"
    git -C "$dir" config commit.gpgsign false
    git -C "$dir" config tag.gpgsign false
    cat > "$dir/CHANGELOG.md" << 'EOF'
# Changelog

## [Unreleased]

### Added

- Something new

## [0.1.0] - 2026-01-01

### Added

- The first version

[Unreleased]: https://example.com/myapp/compare/v0.1.0...HEAD
[0.1.0]: https://example.com/myapp/releases/tag/v0.1.0
EOF
    printf '%s\n' "$dir"
}

commit_all() {
    git -C "$1" add -A
    git -C "$1" commit --quiet -m "chore: test"
}

test_release_version_file() {
    local dir
    dir=$(new_repo)
    echo 0.1.0 > "$dir/VERSION"
    commit_all "$dir"
    (cd "$dir" && dev-kit release 0.2.0 -m "Something new" --no-check) || return 1
    [[ "$(cat "$dir/VERSION")" == 0.2.0 ]] \
        && grep -q "^## \[0.2.0\] - $(date +%F)$" "$dir/CHANGELOG.md" \
        && grep -q '^## \[Unreleased\]$' "$dir/CHANGELOG.md" \
        && grep -qF '[Unreleased]: https://example.com/myapp/compare/v0.2.0...HEAD' "$dir/CHANGELOG.md" \
        && grep -qF '[0.2.0]: https://example.com/myapp/compare/v0.1.0...v0.2.0' "$dir/CHANGELOG.md" \
        && [[ "$(git -C "$dir" log -1 --format=%s)" == "chore: release 0.2.0" ]] \
        && [[ "$(git -C "$dir" log -1 --format=%b | head -n 1)" == "Something new" ]] \
        && [[ "$(git -C "$dir" rev-parse 'v0.2.0^{commit}')" == "$(git -C "$dir" rev-parse HEAD)" ]] \
        && [[ -z "$(git -C "$dir" status --porcelain)" ]]
}

test_release_pyproject() {
    local dir
    dir=$(new_repo)
    printf '[project]\nname = "myapp"\nversion = "0.1.0"\n\n[tool.other]\nversion = "9.9.9"\n' > "$dir/pyproject.toml"
    commit_all "$dir"
    (cd "$dir" && dev-kit release 1.0.0 -m "First stable" --no-check) || return 1
    grep -q '^version = "1.0.0"$' "$dir/pyproject.toml" && grep -q '^version = "9.9.9"$' "$dir/pyproject.toml"
}

test_release_version_go() {
    local dir
    dir=$(new_repo)
    mkdir -p "$dir/internal/version"
    printf 'package version\n\n// Version of the app\nconst Version = "0.1.0"\n\nconst GoVersion = "1.0"\n' > "$dir/internal/version/version.go"
    commit_all "$dir"
    (cd "$dir" && dev-kit release 0.1.1 -m "A fix" --no-check) || return 1
    grep -q '^const Version = "0.1.1"$' "$dir/internal/version/version.go" \
        && grep -q '^const GoVersion = "1.0"$' "$dir/internal/version/version.go"
}

# A VERSION in the top directory wins over a version.go elsewhere (e.g. in an example)
test_release_top_level_wins() {
    local dir
    dir=$(new_repo)
    echo 0.1.0 > "$dir/VERSION"
    mkdir -p "$dir/examples/go"
    printf 'package version\n\nconst Version = "0.1.0"\n' > "$dir/examples/go/version.go"
    commit_all "$dir"
    (cd "$dir" && dev-kit release 0.2.0 -m "Something new" --no-check) || return 1
    [[ "$(cat "$dir/VERSION")" == 0.2.0 ]] && grep -q '"0.1.0"' "$dir/examples/go/version.go"
}

# A pyproject.toml with CRLF line ends and a comment after the table header is read and written
# without losing its line ends
test_release_pyproject_crlf() {
    local dir
    dir=$(new_repo)
    printf '[project]  # the app\r\nname = "myapp"\r\nversion = "0.1.0"\r\n\r\n[tool.other]\r\nversion = "9.9.9"\r\n' > "$dir/pyproject.toml"
    commit_all "$dir"
    (cd "$dir" && dev-kit release 0.2.0 -m "Something new" --no-check) || return 1
    grep -q $'^version = "0.2.0"\r$' "$dir/pyproject.toml" && grep -q $'^version = "9.9.9"\r$' "$dir/pyproject.toml"
}

# A [project] table or version inside a multi-line string is text, not the version source
test_release_pyproject_multiline_string() {
    local dir
    dir=$(new_repo)
    cat > "$dir/pyproject.toml" << 'EOF'
[tool.x]
doc = """
[project]
version = "0.0.1"
"""
other = '''
[project]
'''

[project]
name = "myapp"
version = "2.0.0"
EOF
    commit_all "$dir"
    (cd "$dir" && dev-kit release 2.1.0 -m "Something new" --no-check) || return 1
    grep -q '^version = "0.0.1"$' "$dir/pyproject.toml" && grep -q '^version = "2.1.0"$' "$dir/pyproject.toml"
}

# npm version runs none of the repository's scripts (preversion, version); needs node and npm,
# which the feature does not install, so it passes without them
test_release_npm_no_scripts() {
    command -v npm > /dev/null || return 0
    local dir
    dir=$(new_repo)
    printf '{\n    "name": "myapp",\n    "version": "0.1.0",\n    "scripts": {\n        "preversion": "touch ran",\n        "version": "touch ran"\n    }\n}\n' > "$dir/package.json"
    commit_all "$dir"
    (cd "$dir" && dev-kit release 0.2.0 -m "Something new" --no-check) || return 1
    [[ ! -e "$dir/ran" ]] && grep -q '"version": "0.2.0"' "$dir/package.json"
}

# A package.json node cannot read stops the release instead of being skipped as no source; needs
# node, which the feature does not install, so it passes without it
test_release_broken_package_json() {
    command -v node > /dev/null || return 0
    local dir out
    dir=$(new_repo)
    echo 0.1.0 > "$dir/VERSION"
    printf '{ "name": "myapp", }\n' > "$dir/package.json"
    commit_all "$dir"
    out=$(cd "$dir" && dev-kit release 0.2.0 -m "Something new" --no-check 2>&1) && return 1
    [[ "$out" == *"package.json cannot be read"* && -z "$(git -C "$dir" tag)" ]] || return 1
    # A byte order mark is no reason to stop (node's require and npm accept it)
    dir=$(new_repo)
    printf '\357\273\277{ "name": "myapp", "version": "0.1.0" }\n' > "$dir/package.json"
    commit_all "$dir"
    (cd "$dir" && dev-kit release 0.2.0 -m "Something new" --no-check) || return 1
    # npm writes a package.json of one line back without spaces
    grep -q '"version": *"0.2.0"' "$dir/package.json"
}

# Messages show control characters (escape sequences, line breaks) of text from elsewhere as ?
test_messages_control_characters() {
    local out
    # shellcheck disable=SC2016 # expanded by lib_run
    out=$(lib_run release 'info "$1"' "$(printf 'a\033[31mb\nc\td')" 2>&1) || return 1
    [[ "$out" == "dev-kit: a?[31mb?c?d" ]] || return 1
    # shellcheck disable=SC2016 # expanded by lib_run
    out=$(lib_run release 'die "$1"' "$(printf 'x\033]0;title\007y')" 2>&1) && return 1
    [[ "$out" == "dev-kit: x?]0;title?y" ]] || return 1
    # 8-bit controls (CSI as U+009B) and bidi overrides (U+202E) too, in any locale
    # shellcheck disable=SC2016 # expanded by lib_run
    out=$(LC_ALL=C.UTF-8 lib_run release 'info "$1"' "$(printf 'a\302\2332Kb\342\200\256c')" 2>&1) || return 1
    [[ "$out" == "dev-kit: a??2Kb???c" ]]
}

# A package.json or pyproject.toml with only development tools (no version) is no second source
test_release_tools_manifest_no_source() {
    local dir
    dir=$(new_repo)
    echo 0.1.0 > "$dir/VERSION"
    printf '{\n    "name": "myapp",\n    "private": true,\n    "devDependencies": {\n        "prettier": "3.0.0"\n    }\n}\n' > "$dir/package.json"
    printf '[project]\nname = "tools"\n\n[tool.other]\nversion = "9.9.9"\n' > "$dir/pyproject.toml"
    commit_all "$dir"
    (cd "$dir" && dev-kit release 0.2.0 -m "Something new" --no-check) || return 1
    [[ "$(cat "$dir/VERSION")" == 0.2.0 ]] && ! grep -q '0.2.0' "$dir/package.json" "$dir/pyproject.toml"
}

# Each of these must fail and leave the repository as it was
test_release_refuses() {
    local dir head nojust out
    dir=$(new_repo)
    echo 0.1.0 > "$dir/VERSION"
    commit_all "$dir"
    head=$(git -C "$dir" rev-parse HEAD)
    cd "$dir" || return 1
    ! dev-kit release 0.1.0 -m "Same version" --no-check || return 1
    ! dev-kit release 0.2 -m "Not x.y.z" --no-check || return 1
    ! dev-kit release 0.2.0 --no-check || return 1
    echo change >> VERSION
    ! dev-kit release 0.2.0 -m "Dirty tree" --no-check || return 1
    git checkout --quiet VERSION
    git checkout --quiet -b feature
    ! dev-kit release 0.2.0 -m "Not on main" --no-check || return 1
    git checkout --quiet main
    # A justfile, but no just in PATH: stop instead of releasing unchecked
    printf 'check:\n    true\n' > justfile
    git add justfile
    git commit --quiet -m "chore: add justfile"
    head=$(git rev-parse HEAD)
    nojust=$(mktemp -d)
    ln -s "$(command -v dev-kit)" "$nojust/dev-kit"
    out=$(PATH="$nojust:/usr/bin:/bin" dev-kit release 0.2.0 -m "No just" 2>&1) && return 1
    [[ "$out" == *"just is not installed"* ]] || return 1
    sed -i '/^- Something new$/d' CHANGELOG.md
    git commit --quiet -am "chore: empty unreleased"
    head=$(git rev-parse HEAD)
    ! dev-kit release 0.2.0 -m "Nothing to release" --no-check || return 1
    printf '{ "name": "myapp", "version": "1.0.0" }\n' > package.json
    git add package.json
    git commit --quiet -m "chore: second source"
    head=$(git rev-parse HEAD)
    ! dev-kit release 0.2.0 -m "Two sources" --no-check || return 1
    cd - > /dev/null || return 1
    [[ "$(git -C "$dir" rev-parse HEAD)" == "$head" && -z "$(git -C "$dir" tag)" ]]
}

test_release_push() {
    local dir remote
    remote=$(mktemp -d)
    git init --quiet --bare "$remote"
    dir=$(new_repo)
    git -C "$dir" remote add origin "$remote"
    echo 0.1.0 > "$dir/VERSION"
    commit_all "$dir"
    cd "$dir" || return 1
    ! dev-kit release --push || return 1
    dev-kit release 0.2.0 -m "Something new" --no-check || return 1
    dev-kit release --push || return 1
    cd - > /dev/null || return 1
    [[ "$(git -C "$remote" rev-parse main)" == "$(git -C "$dir" rev-parse HEAD)" ]] \
        && git -C "$remote" rev-parse --quiet --verify refs/tags/v0.2.0 > /dev/null
}

# Runs bash code with a command file loaded: lib_run <command> <code> [<argument>...]; the code
# sees the arguments as $1, $2, ...
lib_run() {
    local command=$1 code=$2
    shift 2
    bash -c "set -euo pipefail; source /usr/local/lib/dev-kit/common.sh; source /usr/local/lib/dev-kit/$command.sh; $code" \
        _ "$@"
}

# The HMAC of deploy matches openssl's, also for a key longer than a block and for key bytes that
# turn into zero bytes
test_deploy_hmac() {
    local key ours theirs
    for key in s3cret 6666 "$(printf 'k%.0s' {1..80})"; do
        # shellcheck disable=SC2016 # expanded by lib_run
        ours=$(printf '%s' '{"a":1}' | lib_run deploy 'deploy_hmac_sha256 "$1"' "$key")
        theirs=$(printf '%s' '{"a":1}' | openssl dgst -sha256 -hmac "$key" -r | cut -c1-64)
        [[ ${#ours} -eq 64 && "$ours" == "$theirs" ]] || return 1
    done
}

# The settings file is data: quotes are stripped, nothing in it runs, the secret is required
test_deploy_config() {
    local dir
    dir=$(mktemp -d)
    {
        echo '# comment'
        echo 'DEPLOY_WEBHOOK_URL=https://dockhand.example.com/api/git/stacks/1/webhook'
        echo "DEPLOY_WEBHOOK_SECRET=\"\$(touch $dir/ran)\""
        echo "DEPLOY_TIMEOUT='30'"
        echo 'OTHER=1'
    } > "$dir/deploy.env"
    # shellcheck disable=SC2016 # expanded by lib_run
    lib_run deploy 'deploy_load_config "$1" && printf "%s|%s" "$DEPLOY_WEBHOOK_SECRET" "$DEPLOY_TIMEOUT"' \
        "$dir/deploy.env" > "$dir/out" 2> /dev/null || return 1
    [[ "$(cat "$dir/out")" == "\$(touch $dir/ran)|30" && ! -e "$dir/ran" ]] || return 1
    echo 'DEPLOY_WEBHOOK_URL=https://dockhand.example.com/x' > "$dir/deploy.env"
    # shellcheck disable=SC2016 # expanded by lib_run
    ! lib_run deploy 'deploy_load_config "$1"' "$dir/deploy.env" 2> /dev/null || return 1
    # A broken line is reported by its number, never with its content
    printf 'DEPLOY_WEBHOOK_URL=https://dockhand.example.com/x\nDEPLOY_WEBHOOK_SECRET: hidden-value\n' > "$dir/deploy.env"
    # shellcheck disable=SC2016 # expanded by lib_run
    ! lib_run deploy 'deploy_load_config "$1"' "$dir/deploy.env" 2> "$dir/err" || return 1
    grep -q 'line 2' "$dir/err" && ! grep -q hidden-value "$dir/err"
}

# deploy refuses an origin/main without a release tag, before it calls the webhook
test_deploy_refuses_unreleased() {
    local dir remote
    remote=$(mktemp -d)
    git init --quiet --bare "$remote"
    dir=$(new_repo)
    git -C "$dir" remote add origin "$remote"
    commit_all "$dir"
    git -C "$dir" push --quiet origin main
    printf 'DEPLOY_WEBHOOK_URL=https://192.0.2.1/webhook\nDEPLOY_WEBHOOK_SECRET=x\n' > "$dir.env"
    (cd "$dir" && ! dev-kit deploy --config "$dir.env" 2> "$dir.err") && grep -q 'is not a release' "$dir.err" || return 1
    # A release tag that is only local is not a release either
    git -C "$dir" tag -a v1.0.0 -m v1.0.0
    (cd "$dir" && ! dev-kit deploy --config "$dir.env" 2> "$dir.err") && grep -q 'is not a release' "$dir.err"
}

# The release tag deploy picks: the highest v<x.y.z> at the commit, annotated (peeled) or not;
# other tags there do not hide it
# shellcheck disable=SC2016 # expanded by lib_run's bash
test_deploy_release_tag() {
    local c=1111111111111111111111111111111111111111 o=2222222222222222222222222222222222222222
    [[ $(printf '%s\trefs/tags/%s\n' "$c" v1.2.3 "$c" v1.10.0 "$c" v1.2.3.4 "$c" vz "$c" v01.0.0 \
        "$o" v9.0.0 "$o" v2.0.0 "$c" 'v2.0.0^{}' \
        | lib_run deploy 'deploy_release_tag "$1"' "$c") == v2.0.0 ]] || return 1
    [[ -z $(printf '%s\trefs/tags/v1.0.0\n' "$o" | lib_run deploy 'deploy_release_tag "$1"' "$c") ]]
}

# DEPLOY_BRANCH: only plain branch names; deploy reads that branch from origin and names it in the
# webhook's ref
test_deploy_branch() {
    local dir remote bad
    dir=$(mktemp -d)
    for bad in -x 'a..b' 'a b' 'a"b' 'a\b' 'a.lock' 'a/' '/a' 'a//b' 'a@{1}' 'a~1' 'a:b'; do
        printf 'DEPLOY_WEBHOOK_URL=https://dockhand.example.com/x\nDEPLOY_WEBHOOK_SECRET=x\nDEPLOY_BRANCH=%s\n' "$bad" > "$dir/deploy.env"
        # shellcheck disable=SC2016 # expanded by lib_run
        ! lib_run deploy 'deploy_load_config "$1"' "$dir/deploy.env" 2> "$dir/err" || return 1
        grep -q 'DEPLOY_BRANCH is not a plain branch name' "$dir/err" || return 1
    done
    # shellcheck disable=SC2016 # expanded by lib_run
    RESOLVE_DIR=$dir lib_run deploy '
        curl() {
            local previous=""
            for arg in "$@"; do
                [[ "$previous" != --data-binary ]] || printf "%s" "$arg" > "$RESOLVE_DIR/body"
                previous=$arg
            done
            printf "{\"success\":true}\n200"
        }
        DEPLOY_WEBHOOK_URL=https://dockhand.example.com/webhook DEPLOY_WEBHOOK_SECRET=x DEPLOY_TIMEOUT=2
        DEPLOY_RESOLVE_ARGS=()
        printf "DEPLOY_WEBHOOK_URL=%s\nDEPLOY_WEBHOOK_SECRET=x\nDEPLOY_BRANCH=release/2.x\n" "$DEPLOY_WEBHOOK_URL" > "$RESOLVE_DIR/deploy.env"
        deploy_load_config "$RESOLVE_DIR/deploy.env"
        deploy_call_webhook 0123456 ""' > /dev/null 2>&1 || return 1
    [[ "$(cat "$dir/body")" == '{"ref":"refs/heads/release/2.x","after":"0123456","sender":"dev-kit"}' ]] || return 1
    # A repository that has only master on origin: deploy looks at origin/master, not main
    remote=$(mktemp -d)
    git init --quiet --bare "$remote"
    dir=$(new_repo)
    git -C "$dir" remote add origin "$remote"
    commit_all "$dir"
    git -C "$dir" push --quiet origin main:master
    printf 'DEPLOY_WEBHOOK_URL=https://192.0.2.1/webhook\nDEPLOY_WEBHOOK_SECRET=x\nDEPLOY_BRANCH=master\n' > "$dir.env"
    (cd "$dir" && ! dev-kit deploy --config "$dir.env" 2> "$dir.err") && grep -q 'origin/master (.*) is not a release' "$dir.err"
}

# A proxy's timeout (504, 524) is no failure if the health URL can tell: deploy then waits for the
# version; without a health URL or a version it fails and points to Dockhand. Other errors fail.
# curl is a stub: the webhook answers $WEBHOOK_STATUS, the health URL reports 1.2.0.
deploy_webhook() {
    # shellcheck disable=SC2016 # expanded by lib_run
    lib_run deploy '
        curl() {
            if [[ "${*: -1}" == "$DEPLOY_WEBHOOK_URL" ]]; then
                printf "error code: %s\n%s" "$WEBHOOK_STATUS" "$WEBHOOK_STATUS"
            else
                printf "{\"version\":\"1.2.0\"}"
            fi
        }
        sleep() { :; }
        DEPLOY_WEBHOOK_URL=https://dockhand.example.com/webhook DEPLOY_WEBHOOK_SECRET=x
        DEPLOY_HEALTH_URL=$1 DEPLOY_TIMEOUT=2
        deploy_call_webhook 0123456 "$2"
        [[ -z "$DEPLOY_HEALTH_URL" ]] || deploy_wait_healthy "$2"' "$@"
}

test_deploy_proxy_timeout() {
    local err
    err=$(mktemp)
    WEBHOOK_STATUS=524 deploy_webhook https://myapp.example.com/healthz 1.2.0 2> "$err" \
        && grep -q 'Dockhand most likely keeps deploying' "$err" && grep -q 'healthy, version 1.2.0' "$err" \
        && WEBHOOK_STATUS=504 deploy_webhook https://myapp.example.com/healthz 1.2.0 2> /dev/null || return 1
    # The deploy never reports the version: fails after DEPLOY_TIMEOUT and points to Dockhand
    ! WEBHOOK_STATUS=524 deploy_webhook https://myapp.example.com/healthz 1.3.0 2> "$err" \
        && grep -q 'check the deploy in Dockhand' "$err" || return 1
    ! WEBHOOK_STATUS=524 deploy_webhook "" 1.2.0 2> "$err" && grep -q 'check the stack in Dockhand' "$err" || return 1
    ! WEBHOOK_STATUS=524 deploy_webhook https://myapp.example.com/healthz "" 2> "$err" \
        && grep -q 'check the stack in Dockhand' "$err" || return 1
    ! WEBHOOK_STATUS=502 deploy_webhook https://myapp.example.com/healthz 1.2.0 2> "$err" \
        && grep -q 'webhook answered 502' "$err"
}

# DEPLOY_RESOLVE: the entries are validated (the settings are data), and both curl calls get them
# as --resolve while the URL stays the last argument. curl is a stub that records its arguments in
# the directory $RESOLVE_DIR.
test_deploy_resolve() {
    local dir out bad
    dir=$(mktemp -d)
    # A matching entry gives no warning; one for another host or port does
    printf 'DEPLOY_WEBHOOK_URL=https://dockhand.example.com/x\nDEPLOY_WEBHOOK_SECRET=x\nDEPLOY_RESOLVE=dockhand.example.com:443:192.0.2.10\n' > "$dir/deploy.env"
    # shellcheck disable=SC2016 # expanded by lib_run
    lib_run deploy 'deploy_load_config "$1"' "$dir/deploy.env" 2> "$dir/err" || return 1
    ! grep -q 'no DEPLOY_RESOLVE entry matches' "$dir/err" || return 1
    printf 'DEPLOY_WEBHOOK_URL=https://dockhand.example.com:8443/x\nDEPLOY_WEBHOOK_SECRET=x\nDEPLOY_RESOLVE=dockhand.example.com:443:192.0.2.10\n' > "$dir/deploy.env"
    # shellcheck disable=SC2016 # expanded by lib_run
    lib_run deploy 'deploy_load_config "$1"' "$dir/deploy.env" 2> "$dir/err" || return 1
    grep -q 'no DEPLOY_RESOLVE entry matches' "$dir/err" || return 1
    printf 'DEPLOY_WEBHOOK_URL=https://dockhand.example.com/x\nDEPLOY_WEBHOOK_SECRET=x\nDEPLOY_RESOLVE=dockhand.example.com:443:192.0.2.10, myapp.example.com:443:2001:db8::1\n' > "$dir/deploy.env"
    # shellcheck disable=SC2016 # expanded by lib_run
    out=$(lib_run deploy 'deploy_load_config "$1" && printf "%s\n" "${DEPLOY_RESOLVE_ARGS[@]}"' "$dir/deploy.env" 2> /dev/null) || return 1
    [[ $out == $'--resolve\ndockhand.example.com:443:192.0.2.10\n--resolve\nmyapp.example.com:443:2001:db8::1' ]] || return 1
    for bad in 'dockhand.example.com:192.0.2.10' 'dockhand.example.com:443:192.0.2.10;touch' '-x:443:192.0.2.10' \
        'a:0:192.0.2.10' 'a:65536:192.0.2.10' 'a:443:192.0.2.1 0' 'a:443:192.0.2' 'a:443:xyz' \
        'dockhand.example.com:443:192.0.2.10,,a:443:192.0.2.11' 'dockhand.example.com:443:192.0.2.10,a:0:192.0.2.11'; do
        printf 'DEPLOY_WEBHOOK_URL=https://dockhand.example.com/x\nDEPLOY_WEBHOOK_SECRET=x\nDEPLOY_RESOLVE=%s\n' "$bad" > "$dir/deploy.env"
        # shellcheck disable=SC2016 # expanded by lib_run
        ! lib_run deploy 'deploy_load_config "$1"' "$dir/deploy.env" 2> "$dir/err" || return 1
        grep -q 'DEPLOY_RESOLVE entries look like' "$dir/err" && ! grep -qF -- "$bad" "$dir/err" || return 1
    done
    # shellcheck disable=SC2016 # expanded by lib_run
    RESOLVE_DIR=$dir lib_run deploy '
        curl() {
            if [[ "${*: -1}" == "$DEPLOY_WEBHOOK_URL" ]]; then
                printf "%s\n" "$@" > "$RESOLVE_DIR/webhook.args"
                printf "{\"success\":true}\n200"
            else
                printf "%s\n" "$@" > "$RESOLVE_DIR/health.args"
                printf "{\"version\":\"1.2.0\"}"
            fi
        }
        sleep() { :; }
        DEPLOY_WEBHOOK_URL=https://dockhand.example.com/webhook DEPLOY_WEBHOOK_SECRET=x
        DEPLOY_HEALTH_URL=https://dockhand.example.com/healthz DEPLOY_TIMEOUT=2
        DEPLOY_RESOLVE_ARGS=(--resolve dockhand.example.com:443:192.0.2.10)
        deploy_call_webhook 0123456 ""
        deploy_wait_healthy ""' > /dev/null 2>&1 || return 1
    grep -qx -- '--resolve' "$dir/webhook.args" && grep -qx 'dockhand.example.com:443:192.0.2.10' "$dir/webhook.args" \
        && [[ $(tail -n 1 "$dir/webhook.args") == https://dockhand.example.com/webhook ]] \
        && grep -qx -- '--resolve' "$dir/health.args" && grep -qx 'dockhand.example.com:443:192.0.2.10' "$dir/health.args" \
        && [[ $(grep -c -x -- '--resolve' "$dir/webhook.args") == 1 ]] \
        && [[ $(tail -n 1 "$dir/health.args") == https://dockhand.example.com/healthz ]]
}

# An upstream repository with a release v1.0.0 and a fork of it with a commit of its own
new_fork() {
    local upstream fork
    upstream=$(new_repo)
    printf 'line 1\nline 2\n' > "$upstream/app.txt"
    commit_all "$upstream"
    git -C "$upstream" tag v1.0.0
    fork=$(mktemp -d)
    git clone --quiet "$upstream" "$fork"
    git -C "$fork" remote rename origin upstream
    git -C "$fork" config user.name "Test"
    git -C "$fork" config user.email "test@example.com"
    git -C "$fork" config commit.gpgsign false
    echo "fork" > "$fork/fork.txt"
    commit_all "$fork"
    printf '%s %s\n' "$upstream" "$fork"
}

test_fork_sync() {
    local upstream fork out
    read -r upstream fork <<< "$(new_fork)"
    cd "$fork" || return 1
    out=$(dev-kit fork-sync 2> /dev/null) || return 1
    grep -q '^result: up-to-date$' <<< "$out" || return 1

    # upstream releases v1.1.0 with a change the fork does not touch
    echo "new" > "$upstream/new.txt"
    commit_all "$upstream"
    git -C "$upstream" tag v1.1.0
    out=$(dev-kit fork-sync 2> /dev/null) || return 1
    grep -q '^  v1.1.0$' <<< "$out" && grep -q '^result: clean$' <<< "$out" \
        && grep -q 'last merged release: *v1.0.0' <<< "$out" || return 1

    # both change the same line
    sed -i 's/line 1/upstream/' "$upstream/app.txt"
    commit_all "$upstream"
    sed -i 's/line 1/fork/' app.txt
    git commit --quiet -am "chore: fork change"
    out=$(dev-kit fork-sync 2> /dev/null) || return 1
    grep -q '^  app.txt$' <<< "$out" && grep -q '^result: conflicts$' <<< "$out" || return 1
    # --to the release before the conflict merges cleanly
    out=$(dev-kit fork-sync --to v1.1.0 2> /dev/null) || return 1
    grep -q '^result: clean$' <<< "$out" || return 1
    # upstream tags stay out of the fork's own tags
    [[ -z "$(git tag --list v1.1.0)" ]] || return 1
    # control characters from upstream never reach the terminal
    git -C "$upstream" commit --quiet --allow-empty -m "$(printf 'evil \033]52;c;eA==\a subject')"
    out=$(dev-kit fork-sync 2> /dev/null) || return 1
    grep -q 'evil .*subject' <<< "$out" && ! grep -q $'\033' <<< "$out" || return 1
    # nor do 8-bit controls (CSI as U+009B) or bidi overrides (U+202E)
    git -C "$upstream" commit --quiet --allow-empty -m "$(printf 'c1 \302\2332K \342\200\256 end')"
    out=$(dev-kit fork-sync 2> /dev/null) || return 1
    grep -q 'c1 ??2K ??? end' <<< "$out" && ! LC_ALL=C grep -q $'[\x80-\xff]' <<< "$out" || return 1
    # nothing was merged
    [[ -z "$(git status --porcelain)" ]] && ! git merge-base --is-ancestor refs/upstream-tags/v1.1.0 HEAD
    local status=$?
    cd - > /dev/null || return 1
    return $status
}

test_fork_sync_needs_upstream() {
    local dir
    dir=$(new_repo)
    commit_all "$dir"
    (cd "$dir" && ! dev-kit fork-sync 2> /dev/null)
}

test_job_wait() {
    local name="test-$$-wait" out
    dev-kit job start "$name" 'echo first; sleep 3; echo last; exit 3' > /dev/null || return 1
    # wait returns after --max while the job runs, with exit code 0
    out=$(dev-kit job wait "$name" --max 1) || return 1
    grep -q "^RUNNING $name " <<< "$out" && grep -q '^first$' <<< "$out" || return 1
    # and with the job's exit code once it is done
    out=$(dev-kit job wait "$name" --max 30)
    [[ $? -eq 3 ]] && grep -q "^DONE $name exit=3 " <<< "$out" && grep -q '^last$' <<< "$out"
}

test_job_stop() {
    local name="test-$$-stop" log pid out
    log=$(dev-kit job start "$name" 'sleep 300 & sleep 300') || return 1
    # a second job of the same name is refused while the first runs
    dev-kit job start "$name" true > /dev/null 2>&1 && return 1
    # start prints "started <name>, log: <dir>/<name>.log"; the pid is in <dir>/<name>.pid
    log=${log##*log: }
    pid=$(cat "${log%.log}.pid") || return 1
    dev-kit job stop "$name" > /dev/null || return 1
    sleep 1
    # nothing of the job's process group is left
    ! kill -0 -- "-$pid" 2> /dev/null || return 1
    out=$(dev-kit job wait "$name" --max 5) && return 1
    grep -q "^DONE $name exit=stopped " <<< "$out"
}

test_job_stale_pid() {
    local name="test-$$-stale" log pid other out
    log=$(dev-kit job start "$name" 'sleep 300') || return 1
    log=${log##*log: }
    pid=$(cat "${log%.log}.pid") || return 1
    # the job dies without an exit code, and its pid file now names an unrelated process group
    kill -KILL -- "-$pid"
    # shellcheck disable=SC2016 # expanded by the inner shell
    setsid sh -c 'echo $$ > "$1"; exec sleep 300' sh "${log%.log}.pid" < /dev/null > /dev/null 2>&1 &
    sleep 0.5
    other=$(cat "${log%.log}.pid") || return 1
    out=$(dev-kit job wait "$name" --max 5) && return 1
    grep -q "^DONE $name exit=gone " <<< "$out" || return 1
    dev-kit job stop "$name" > /dev/null 2>&1
    # the unrelated process survives
    kill -0 "$other" 2> /dev/null || return 1
    kill "$other"
}

test_job_control_characters() {
    local name="test-$$-ctl" out
    dev-kit job start "$name" "printf 'a\\033]0;title\\007b\\n\\302\\2332Kc \\342\\234\\205\\n'" > /dev/null || return 1
    out=$(dev-kit job wait "$name" --max 10) || return 1
    grep -q '^a\]0;titleb$' <<< "$out" && ! grep -q $'\033' <<< "$out" \
        && grep -qx $'?2Kc \xe2\x9c\x85' <<< "$out" && ! grep -q $'\xc2\x9b' <<< "$out"
}

test_job_refuses() {
    ! dev-kit job start 'Bad/name' true 2> /dev/null \
        && ! dev-kit job wait "test-$$-missing" 2> /dev/null \
        && ! dev-kit job wait "test-$$-missing" --max x 2> /dev/null
}

test_statusline() {
    local out
    out=$(printf '%s' '{"model":{"display_name":"Sonnet"},"context_window":{"used_percentage":12.4},"rate_limits":{"five_hour":{"used_percentage":33.6},"seven_day":{"used_percentage":8}}}' \
        | dev-kit statusline) || return 1
    [[ "$out" == "Sonnet | ctx: 12% | 5h used: 34% | 7d used: 8%" ]] || return 1
    # what the session does not have is left out
    out=$(printf '%s' '{"model":{"display_name":"Sonnet"},"context_window":{"used_percentage":"x"}}' | dev-kit statusline) || return 1
    [[ "$out" == "Sonnet" ]] || return 1
    # no JSON is no error and no output
    out=$(printf 'not json' | dev-kit statusline) || return 1
    [[ -z "$out" ]] || return 1
    # control characters of the model's name never reach the terminal
    out=$(printf '%s' '{"model":{"display_name":"a\u001b[31mb"}}' | dev-kit statusline) || return 1
    [[ "$out" == 'a?[31mb' ]] && ! dev-kit statusline --bad 2> /dev/null
}

check "release: VERSION, changelog, commit and tag" test_release_version_file
check "release: pyproject.toml without uv" test_release_pyproject
check "release: pyproject.toml with CRLF and a comment after [project]" test_release_pyproject_crlf
check "release: pyproject.toml with [project] in a multi-line string" test_release_pyproject_multiline_string
check "release: npm version runs no scripts of the repository" test_release_npm_no_scripts
check "release: a package.json node cannot read stops the release, one with a BOM does not" test_release_broken_package_json
check "messages show control characters as ?" test_messages_control_characters
check "release: version.go" test_release_version_go
check "release: a top-level source wins over version.go" test_release_top_level_wins
check "release: a package.json or pyproject.toml without a version is no source" test_release_tools_manifest_no_source
check "release: refuses what it must not release" test_release_refuses
check "release: --push pushes main and the tag" test_release_push
check "deploy: HMAC-SHA256 like openssl" test_deploy_hmac
check "deploy: the settings are data, not code" test_deploy_config
check "deploy: refuses an unreleased origin/main" test_deploy_refuses_unreleased
check "deploy: picks the highest release tag at the commit" test_deploy_release_tag
check "deploy: DEPLOY_RESOLVE is validated and reaches both curl calls" test_deploy_resolve
check "deploy: DEPLOY_BRANCH is validated, read from origin and sent as the ref" test_deploy_branch
check "deploy: a proxy timeout waits for the version or points to Dockhand" test_deploy_proxy_timeout
check "fork-sync: releases, commits, clean and conflicting merges" test_fork_sync
check "fork-sync: needs a remote upstream" test_fork_sync_needs_upstream
check "job: wait returns while running and with the exit code when done" test_job_wait
check "job: stop ends the whole process group" test_job_stop
check "job: refuses bad names and unknown jobs" test_job_refuses
check "job: a stale pid file never stops an unrelated process" test_job_stale_pid
check "job: no control characters from the log reach the terminal" test_job_control_characters
check "statusline: model, context and rate limits from the session JSON" test_statusline
