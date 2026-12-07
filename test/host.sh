#!/usr/bin/env bash
# Tests of host/dev-kit-host against a throwaway repository, with HOME in a temp directory. Needs
# Docker; creates and removes the volume dev-kit-test-workspace, the container dev-kit-test-holder
# and the volumes of push labelled dev-kit-host.push=dev-kit-test.
# shellcheck disable=SC2016 # commands for bash -c and the container, expanded there
set -euo pipefail

script=$(cd "$(dirname "$0")/.." && pwd)/host/dev-kit-host
image="alpine/git:v2.52.0@sha256:4a0e72d49596a1f5d3701aeedafdadc5c0da4062be4657c7bdc4017387f591cc"
tmp=$(mktemp -d)
failed=0

cleanup() {
    docker rm -f -v dev-kit-test-holder > /dev/null 2>&1 || :
    docker volume rm -f dev-kit-test-workspace > /dev/null 2>&1 || :
    push_volumes | xargs -r docker volume rm -f > /dev/null 2>&1 || :
    rm -rf "$tmp"
}
cleanup_and_report() {
    cleanup
    ((failed == 0)) || echo "test/host.sh: $failed check(s) failed" >&2
}
trap cleanup_and_report EXIT
docker rm -f -v dev-kit-test-holder > /dev/null 2>&1 || :
docker volume rm -f dev-kit-test-workspace > /dev/null 2>&1 || :

push_volumes() {
    docker volume ls -q --filter label=dev-kit-host.push=dev-kit-test
}

check() {
    local name=$1
    shift
    if "$@" > "$tmp/out" 2>&1; then
        echo "ok: $name"
    else
        echo "FAILED: $name" >&2
        sed 's/^/    /' "$tmp/out" >&2
        failed=$((failed + 1))
    fi
}

# Runs a command in the volume as the devcontainer user
in_volume() {
    docker run --rm --user 1000:1000 -v dev-kit-test-workspace:/src -w /src --entrypoint sh "$image" -c "$1"
}

prepare() {
    "$script" prepare dev-kit-test "$repo" > "$tmp/prepare.log" 2>&1 || {
        cat "$tmp/prepare.log"
        return 1
    }
}

export HOME="$tmp/home"
# The host folder of the test, where dev-kit-host changes to for the name dev-kit-test
host="$HOME/.config/dev-kit/dev-kit-test"
mkdir -p "$HOME/.claude" "$host/.devcontainer"
echo "# my rules" > "$HOME/.claude/CLAUDE.md"

# The repository (bare, to push to), with a devcontainer.json holding an escape character; the host
# copies both files
src="$tmp/src"
repo="$tmp/repo.git"
mkdir -p "$src/.devcontainer"
printf 'FROM scratch AS dev\n' > "$src/Dockerfile"
printf '{ "name": "test\033[31m" }\n' > "$src/.devcontainer/devcontainer.json"
git -C "$src" init -q -b main
git -C "$src" add -A
git -C "$src" -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false commit -qm test
git clone -q --bare "$src" "$repo"
# The containers push as UID 1000, which need not be the user running the tests (on a CI runner it
# is 1001): both may write to the repository and to what the other creates in it
git -C "$repo" config core.sharedRepository 0777
chmod -R a+rwX "$repo"
cp "$src/.devcontainer/devcontainer.json" "$host/.devcontainer/devcontainer.json"
cp "$src/Dockerfile" "$host/.devcontainer/Dockerfile"
cd "$host"

first_run() {
    prepare && grep -q 'cloning' "$tmp/prepare.log" && ! grep -q 'warning' "$tmp/prepare.log" \
        && grep -q "recording the layout 'root'" "$tmp/prepare.log"
}
check "prepare clones without a warning" first_run
check "CLAUDE.md is copied" grep -qx '# my rules' "$HOME/.config/dev-kit/CLAUDE.md"
check "claude-code and etc exist" test -d "$HOME/.config/dev-kit/claude-code" -a -d etc
check "the clone belongs to UID 1000" in_volume 'test "$(stat -c %u . .git Dockerfile)" = "1000
1000
1000"'
check "the clone has no hooks" in_volume 'test -z "$(ls -A .git/hooks 2> /dev/null)"'
check "origin is the repository" in_volume "test \"\$(git remote get-url origin)\" = '$repo'"
second_run() {
    prepare && ! grep -q 'cloning' "$tmp/prepare.log"
}
check "a second prepare does not clone again" second_run
check "prepare records the repository" grep -qx "$repo" repository
moved() {
    ! "$script" prepare dev-kit-test /elsewhere > "$tmp/prepare.log" 2>&1 \
        && grep -q 'records another repository' "$tmp/prepare.log" && grep -qx "$repo" repository
}
check "prepare refuses another repository than the recorded one" moved

# push takes branches and tags from the volume to the recorded repository, whatever the volume's
# configuration says, and without its hooks
in_volume 'git -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m "pushed commit" \
    && git tag v9.9.9 && git remote set-url origin /elsewhere \
    && mkdir -p .git/hooks && printf "#!/bin/sh\necho HOOKED\n" > .git/hooks/pre-push && chmod +x .git/hooks/pre-push'
pushes() {
    "$script" push --yes dev-kit-test main v9.9.9 > "$tmp/push.log" 2>&1 || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q 'pushed commit' "$tmp/push.log" && ! grep -q HOOKED "$tmp/push.log" \
        && [[ $(git -C "$repo" log -1 --format=%s main) == "pushed commit" ]] \
        && git -C "$repo" rev-parse -q --verify refs/tags/v9.9.9 > /dev/null
}
check "push --yes pushes a branch and a tag to the recorded repository" pushes
check "push leaves no volume behind" test -z "$(push_volumes)"
asks() {
    local out
    out=$("$script" push dev-kit-test main < /dev/null 2>&1) && return 1
    [[ $out == *'needs a terminal'* ]]
}
check "push without --yes needs a terminal to ask" asks
check "push refuses a ref the volume does not have" bash -c '! "$1" push --yes dev-kit-test nothing' _ "$script"
check "push refuses an invalid ref" bash -c '! "$1" push --yes dev-kit-test ../x' _ "$script"

# push takes the refs from a bundle that git in the sandbox writes, when the host folder is a
# sandbox's. A stand-in for sbx lists the sandbox, writes the bundle from the volume (the real sbx
# is not needed), fails when told to, and checks how it is called.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/sbx" << EOF
#!/usr/bin/env bash
if [[ "\$*" == "--no-input ls -q" ]]; then
    echo dev-kit-test
    exit 0
fi
[[ "\$*" == "--no-input exec --no-progress -w /home/agent/workspace/dev-kit-test dev-kit-test git bundle create - --branches --tags" ]] || exit 9
[[ ! -f $tmp/sbx-fails ]] || { echo "sandbox gone" >&2; exit 1; }
exec docker run --rm --network none -v dev-kit-test-workspace:/src:ro -w /src --user 1000:1000 \
    -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/src \
    "$image" bundle create - --branches --tags
EOF
chmod +x "$tmp/bin/sbx"
# A host folder with both a devcontainer and a sandbox pushes from the one that exists: here the
# volume does, and the stand-in lists the sandbox as well
mkdir -p sbx
echo 'schemaVersion: "1"' > sbx/sbxenv.yaml
both_exist() {
    ! PATH="$tmp/bin:$PATH" "$script" push --yes dev-kit-test main > "$tmp/push.log" 2>&1 \
        && grep -q 'both the volume dev-kit-test-workspace and the sandbox dev-kit-test exist' "$tmp/push.log"
}
check "push refuses a folder whose volume and sandbox both exist" both_exist
# Without the sandbox listed (no sbx at all) it is the volume's
volume_wins() {
    PATH=/usr/bin:/bin "$script" push --yes dev-kit-test main > "$tmp/push.log" 2>&1 \
        && ! grep -q 'bundle' "$tmp/push.log"
}
check "push takes the volume when only it exists, though the folder has sbx/ too" volume_wins
# The sandbox alone: a folder without devcontainer files
mv .devcontainer/devcontainer.json "$tmp/devcontainer.json.away"
in_volume 'git switch -q -c sandboxed && git -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m "sandbox commit" && git switch -q main'
pushes_sbx() {
    PATH="$tmp/bin:$PATH" "$script" push --yes dev-kit-test sandboxed > "$tmp/push.log" 2>&1 || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q 'sandbox commit' "$tmp/push.log" \
        && [[ $(git -C "$repo" log -1 --format=%s sandboxed) == "sandbox commit" ]]
}
check "push from a sandbox pushes a branch from the sandbox's bundle" pushes_sbx
check "push from a sandbox leaves no volume behind" test -z "$(push_volumes)"
refuses_sbx() {
    touch "$tmp/sbx-fails"
    ! PATH="$tmp/bin:$PATH" "$script" push --yes dev-kit-test sandboxed > "$tmp/push.log" 2>&1 \
        && grep -q 'sbx: sandbox gone' "$tmp/push.log" && grep -q 'could not take a bundle' "$tmp/push.log" \
        && test -z "$(push_volumes)"
}
check "push from a sandbox fails when the sandbox gives no bundle" refuses_sbx
rm -f "$tmp/sbx-fails"
not_a_bundle() {
    ! PATH="$tmp/bin-junk:$PATH" "$script" push --yes dev-kit-test sandboxed > "$tmp/push.log" 2>&1 \
        && grep -q 'could not take a bundle' "$tmp/push.log" && test -z "$(push_volumes)"
}
mkdir -p "$tmp/bin-junk"
printf '#!/bin/sh\nprintf "gitdir: /elsewhere\\n"\n' > "$tmp/bin-junk/sbx"
chmod +x "$tmp/bin-junk/sbx"
check "push from a sandbox refuses what is not a bundle" not_a_bundle
check "push from a sandbox refuses a ref the sandbox does not have" bash -c '! PATH="$2:$PATH" "$1" push --yes dev-kit-test nothing' _ "$script" "$tmp/bin"
mv "$tmp/devcontainer.json.away" .devcontainer/devcontainer.json

# push shows every commit it brings, also those only a tag brings, and the files they change
commit='git -c user.name=test -c user.email=test@example.com commit -q'
in_volume "$commit --allow-empty -m 'on main' && git checkout -q -b side && $commit --allow-empty -m 'hidden one' \
    && echo x > Dockerfile.side && git add Dockerfile.side && $commit -m 'hidden two' \
    && git -c user.name=test -c user.email=test@example.com tag -a -m release v9.9.10 \
    && git checkout -q main && git branch -q -D side"
shows_tag() {
    "$script" push --yes dev-kit-test main v9.9.10 > "$tmp/push.log" 2>&1 || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q 'WARNING: the tag brings commits' "$tmp/push.log" && grep -q 'hidden one' "$tmp/push.log" \
        && grep -q 'hidden two' "$tmp/push.log" && grep -q '^  ! Dockerfile.side$' "$tmp/push.log" \
        && grep -q 'annotated by test: release' "$tmp/push.log" && grep -q '^  1 new commit(s):' "$tmp/push.log"
}
check "push shows the commits only a tag brings, and the files they change" shows_tag
in_volume "git checkout -q -b many && for i in \$(seq 25); do $commit --allow-empty -m \"many \$i\"; done \
    && git checkout -q main"
shows_all() {
    "$script" push --yes dev-kit-test many > "$tmp/push.log" 2>&1 || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q '^branch many (new on the remote):' "$tmp/push.log" && grep -q '^  25 new commit(s):' "$tmp/push.log" \
        && grep -Eq 'many 1 +test' "$tmp/push.log" && grep -Eq 'many 25 +test' "$tmp/push.log" \
        && ! grep -q 'on main' "$tmp/push.log"
}
check "push shows every new commit of a new branch, and none the remote has" shows_all
# A rebased branch replaces the remote one only with --force, which always asks and shows what the
# branch loses; main and the remote's default branch are never replaced, and the push fails if the remote changed after it showed it.
# Runs push --force of $1 in a pseudo-terminal, runs $2 when the push question appears, then types y.
forced() {
    local pid
    rm -f "$tmp/in"
    mkfifo "$tmp/in"
    script -qec "\"$script\" push --force dev-kit-test $1" /dev/null < "$tmp/in" > "$tmp/push.log" 2>&1 &
    pid=$!
    exec 3> "$tmp/in"
    for _ in $(seq 240); do
        grep -q 'Push this to' "$tmp/push.log" && break
        kill -0 "$pid" 2> /dev/null || break
        sleep 0.5
    done
    eval "$2"
    (
        trap '' PIPE
        printf 'y\n' >&3
    ) 2> /dev/null || :
    exec 3>&-
    wait "$pid"
}
in_volume "git checkout -q many && git reset -q --hard HEAD~2 && $commit --allow-empty -m 'many rebased' \
    && git checkout -q main"
refuses_rebased() {
    ! "$script" push --yes dev-kit-test many > "$tmp/push.log" 2>&1 \
        && grep -q 'branch many does not contain the remote branch (rebased?); to replace it, push again with --force' "$tmp/push.log" \
        && [[ $(git -C "$repo" log -1 --format=%s many) == "many 25" ]]
}
check "push refuses a rebased branch without --force" refuses_rebased
refuses_force_yes() {
    ! "$script" push --yes --force dev-kit-test many > "$tmp/push.log" 2>&1 && grep -q 'always asks' "$tmp/push.log"
}
check "push refuses --force with --yes" refuses_force_yes
lease_holds() {
    ! forced many 'git -C "$repo" update-ref refs/heads/many refs/heads/many~1' \
        && grep -q 'stale info' "$tmp/push.log" && [[ $(git -C "$repo" log -1 --format=%s many) == "many 24" ]]
}
check "push --force fails when the remote branch changed after it was shown" lease_holds
never_default() {
    git -C "$repo" symbolic-ref HEAD refs/heads/many
    ! forced many : && grep -q 'branch many does not contain the remote many (rebased?); it is never replaced' "$tmp/push.log"
}
check "push --force never replaces the remote's default branch" never_default
no_default() {
    git -C "$repo" symbolic-ref HEAD refs/heads/unborn
    ! forced many : && grep -q 'names no default branch (HEAD), so branch many is not replaced' "$tmp/push.log" \
        && [[ $(git -C "$repo" log -1 --format=%s many) == "many 24" ]]
}
check "push --force replaces nothing when the remote names no default branch" no_default
git -C "$repo" symbolic-ref HEAD refs/heads/main
replaces() {
    forced many : || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q '^branch many REPLACES the branch on the remote (--force); it loses:' "$tmp/push.log" \
        && grep -Eq '^    [0-9a-f]+ many 24 ' "$tmp/push.log" && ! grep -Eq 'many 23 ' "$tmp/push.log" \
        && grep -Eq 'many rebased' "$tmp/push.log" \
        && grep -A1 '^dev-kit-host: --force REPLACES on the remote' "$tmp/push.log" | tail -n 1 | grep -q '^  many' \
        && grep -q 'and REPLACE 1 branch(es) there? \[y/N\]' "$tmp/push.log" \
        && [[ $(git -C "$repo" log -1 --format=%s many) == "many rebased" ]]
}
check "push --force replaces a rebased branch and shows what it loses" replaces
in_volume 'git rev-parse main > .git/saved-main && git update-ref refs/heads/main main~1'
never_main() {
    ! forced main : && grep -q 'branch main does not contain the remote main (rebased?); it is never replaced' "$tmp/push.log"
}
check "push --force never replaces main" never_main
in_volume 'git update-ref refs/heads/main "$(cat .git/saved-main)" && rm .git/saved-main'
refuses() {
    local setup=$1 ref=$2 message=$3
    in_volume "$setup"
    ! "$script" push --yes dev-kit-test "$ref" > "$tmp/push.log" 2>&1 && grep -q "$message" "$tmp/push.log"
}
check "push refuses a name that is a branch and a tag" refuses 'git tag both && git branch both' both 'a branch and a tag'
check "push matches ref names exactly" refuses 'git update-ref refs/x/refs/heads/ghost HEAD' ghost 'no branch or tag ghost'
check "push refuses a tag that is no commit" refuses 'git tag tree "HEAD^{tree}"' tree 'does not point to a commit'
in_volume "git config core.fsyncMethod \"\$(printf '\302\233')31m\""
escapes_stderr() {
    "$script" push --yes dev-kit-test main > "$tmp/push.log" 2>&1 || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q fsyncMethod "$tmp/push.log" && grep -q "^  nothing new$" "$tmp/push.log" && ! grep -q $'\302\233' "$tmp/push.log"
}
check "push makes control characters on stderr visible" escapes_stderr
in_volume 'git config --unset core.fsyncMethod'
check "push leaves no volume behind after a refusal" test -z "$(push_volumes)"

# A release tag: push shows how the copies here differ from the tag's files before it asks, and
# after the push takes them over only when asked in a terminal, never with --yes, and never a file
# that cannot be read plainly
in_volume "git tag v9.9.11"
release_matches() {
    "$script" push --yes dev-kit-test main v9.9.11 > "$tmp/push.log" 2>&1 || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q 'devcontainer.json: the same as .devcontainer/devcontainer.json in v9.9.11' "$tmp/push.log" \
        && grep -q 'nothing of v9.9.11 to take over' "$tmp/push.log"
}
check "push of a release whose files match the copies says so" release_matches
cp .devcontainer/devcontainer.json "$tmp/host-before.json"
in_volume "printf '{ \"name\": \"released\" }\n' > .devcontainer/devcontainer.json \
    && git add .devcontainer/devcontainer.json && $commit -m 'change the devcontainer' && git tag v9.9.12"
release_differs_yes() {
    "$script" push --yes dev-kit-test main v9.9.12 > "$tmp/push.log" 2>&1 || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q '^+{ "name": "released" }$' "$tmp/push.log" && grep -q 'push --yes never takes them over' "$tmp/push.log" \
        && grep -q 'devcontainer.json: 1 line(s) added, 1 removed' "$tmp/push.log" \
        && [[ $(grep -n '^+{ "name": "released" }$' "$tmp/push.log" | cut -d: -f1) -lt $(grep -n 'never takes' "$tmp/push.log" | cut -d: -f1) ]] \
        && cmp -s .devcontainer/devcontainer.json "$tmp/host-before.json"
}
check "push --yes of a release shows how the copies differ but keeps them" release_differs_yes
# Runs push of main and $1 in a pseudo-terminal (script) and types $2 at once, then $3 when the
# question about the copies appears, if it does (nothing: the end of the input)
asked() {
    local pid
    rm -f "$tmp/in"
    mkfifo "$tmp/in"
    script -qec "\"$script\" push dev-kit-test main $1" /dev/null < "$tmp/in" > "$tmp/push.log" 2>&1 &
    pid=$!
    exec 3> "$tmp/in"
    printf '%s' "$2" >&3
    for _ in $(seq 240); do
        grep -q 'Take them over' "$tmp/push.log" && break
        kill -0 "$pid" 2> /dev/null || break
        sleep 0.5
    done
    # push may have ended without the question
    (
        trap '' PIPE
        printf '%s' "$3" >&3
    ) 2> /dev/null || :
    exec 3>&-
    wait "$pid"
}
release_declined() {
    asked v9.9.12 $'y\n' $'n\n' || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q 'the copies here stay as they are' "$tmp/push.log" && cmp -s .devcontainer/devcontainer.json "$tmp/host-before.json"
}
check "push of a release keeps the copies when you decline" release_declined
release_typed_ahead() {
    asked v9.9.12 $'y\ny\n' '' || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q 'the copies here stay as they are' "$tmp/push.log" && cmp -s .devcontainer/devcontainer.json "$tmp/host-before.json"
}
check "push of a release does not take an answer typed ahead" release_typed_ahead
release_taken_over() {
    asked v9.9.12 $'y\n' $'y\n' || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q 'took .devcontainer/devcontainer.json of v9.9.12 over' "$tmp/push.log" \
        && [[ $(cat .devcontainer/devcontainer.json) == '{ "name": "released" }' ]] \
        && cmp -s .devcontainer/Dockerfile "$src/Dockerfile"
}
check "push of a release takes the tag's files over when you agree" release_taken_over
# Not offered: a link, a file with a NUL (diff would call it binary), a change too long to read
refused_release() {
    local tag=$1 setup=$2 message=$3
    in_volume "$setup && git add Dockerfile && $commit -m '$tag' && git tag $tag"
    asked "$tag" $'y\n' $'y\n' || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q "$message" "$tmp/push.log" && grep -q "nothing of $tag to take over" "$tmp/push.log" \
        && cmp -s .devcontainer/Dockerfile "$src/Dockerfile"
}
check "push of a release takes over no symbolic link" \
    refused_release v9.9.13 'ln -sf /etc/passwd Dockerfile' 'Dockerfile in v9.9.13 is no regular file'
check "push of a release takes over no file with control characters" \
    refused_release v9.9.14 'rm -f Dockerfile && printf "# \000\nFROM scratch AS dev\nLABEL hidden=1\n" > Dockerfile' 'holds control characters'
check "push of a release takes over no change too long to read" \
    refused_release v9.9.15 'echo "FROM scratch AS dev" > Dockerfile && i=0 && while [ $i -lt 300 ]; do echo "# $i"; i=$((i + 1)); done >> Dockerfile' 'more than can be read'
in_volume "git checkout -q v9.9.12 -- Dockerfile && $commit -m 'back' && git tag v9.9.2 v9.9.11 && git branch v8.0.0"
check "push compares the highest release tag" \
    bash -c '"$1" push --yes dev-kit-test v9.9.15 v9.9.2 2>&1 | grep -q "files of v9.9.15 that the host keeps"' _ "$script"
check "push compares no branch named like a release" \
    bash -c 'out=$("$1" push --yes dev-kit-test v8.0.0 2>&1) && [[ $out != *"keeps copies of"* ]]' _ "$script"
check "push leaves no volume behind after a release" test -z "$(push_volumes)"
cp "$tmp/host-before.json" .devcontainer/devcontainer.json
# Without a release tag, a push of main is compared too (a change to the devcontainer alone needs
# no release); other branches are not
main_compared() {
    "$script" push --yes dev-kit-test main > "$tmp/push.log" 2>&1 || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q 'the files of main that the host keeps copies of' "$tmp/push.log" \
        && grep -q '^+{ "name": "released" }$' "$tmp/push.log" && grep -q 'push --yes never takes them over' "$tmp/push.log"
}
check "push of main shows how the copies differ" main_compared
check "push of another branch compares nothing" \
    bash -c 'out=$("$1" push --yes dev-kit-test many 2>&1) && [[ $out != *"keeps copies of"* ]]' _ "$script"
# The host folder of a sandbox keeps a copy of everything under sbx/: push offers a changed file and
# a new one, never one whose name it cannot show plainly, and removes nothing
in_volume "mkdir -p sbx/myapp && printf 'schemaVersion: \"1\"\nname: myapp\n' > sbx/sbxenv.yaml \
    && printf 'kind: mixin\n' > sbx/myapp/myapp.yaml && printf 'x\n' > sbx/.hidden \
    && git add sbx && $commit -m 'add the sandbox' && git tag v9.9.20"
echo 'kept: yes' > sbx/only-here.yaml
sbx_taken_over() {
    asked v9.9.20 $'y\n' $'y\n' || {
        cat "$tmp/push.log"
        return 1
    }
    grep -q 'sbx/sbxenv.yaml: 1 line(s) added, 0 removed' "$tmp/push.log" \
        && grep -q 'sbx/myapp/myapp.yaml: new, 1 line(s)' "$tmp/push.log" \
        && grep -q 'name cannot be shown plainly; it is not taken over: sbx/.hidden' "$tmp/push.log" \
        && grep -q 'sbx/only-here.yaml: only here, not in v9.9.20' "$tmp/push.log" \
        && grep -q 'recreate the sandbox' "$tmp/push.log" \
        && [[ $(cat sbx/myapp/myapp.yaml) == 'kind: mixin' ]] && grep -qx 'name: myapp' sbx/sbxenv.yaml \
        && [[ ! -e sbx/.hidden && -f sbx/only-here.yaml ]]
}
check "push of a release takes the sandbox's files over, also new ones" sbx_taken_over
cp "$tmp/host-before.json" .devcontainer/devcontainer.json
rm -r sbx/myapp sbx/only-here.yaml
# main without a release again, for the tests of deploy
in_volume "$commit --allow-empty -m 'after the sandbox'"
"$script" push --yes dev-kit-test main > /dev/null 2>&1

# push offers to deploy what it pushed: --yes names the command instead (the question itself needs
# a terminal). A release tag asks, a branch does not, --fork asks for the branch the stack follows
printf 'DEPLOY_WEBHOOK_URL=http://127.0.0.1:9/webhook\nDEPLOY_WEBHOOK_SECRET=s3cret\n' > etc/deploy.env
in_volume "git switch -q -c offer && $commit --allow-empty -m 'for the deploy offer' && git tag v9.9.50 && git switch -q main"
offers() {
    "$script" push --yes dev-kit-test v9.9.50 > "$tmp/push.log" 2>&1 \
        && grep -qx 'dev-kit-host: push --yes never deploys: dev-kit-host deploy dev-kit-test' "$tmp/push.log"
}
check "push of a release names the deploy command with --yes" offers
no_offer() {
    in_volume "git branch no-offer" \
        && "$script" push --yes dev-kit-test no-offer > "$tmp/push.log" 2>&1 \
        && ! grep -q 'never deploys' "$tmp/push.log"
}
check "push of a branch does not offer to deploy" no_offer
fork_offers() {
    "$script" push --yes --fork dev-kit-test main > "$tmp/push.log" 2>&1 \
        && grep -qx 'dev-kit-host: push --yes never deploys: dev-kit-host deploy --fork dev-kit-test' "$tmp/push.log"
}
check "push --fork of main names deploy --fork with --yes" fork_offers
rm etc/deploy.env
no_offer_without_settings() {
    "$script" push --yes dev-kit-test v9.9.50 > "$tmp/push.log" 2>&1 && ! grep -q 'never deploys' "$tmp/push.log"
}
check "push offers no deploy without ./etc/deploy.env" no_offer_without_settings

# The repository's files change: prepare warns, diff and show escape them
in_volume 'printf "{ \"runArgs\": [\"--privileged\"] }\n" > .devcontainer/devcontainer.json && echo "LABEL x=y" >> Dockerfile'
warns() {
    prepare
    grep -q "devcontainer.json differs" "$tmp/prepare.log" && grep -q "Dockerfile differs" "$tmp/prepare.log"
}
check "prepare warns about both changed files" warns
diff_shows() {
    local out
    out=$("$script" diff dev-kit-test) && return 1
    [[ $out == *'+{ "runArgs": ["--privileged"] }'* && $out == *'+LABEL x=y'* ]] \
        && [[ $out == *'^['* && $out != *$'\033'* ]]
}
check "diff shows both changes with control characters visible" diff_shows
in_volume 'printf "# \000\nLABEL hidden=1\n\tRUN true\n" > Dockerfile'
diff_shows_binary() {
    local out
    out=$("$script" diff dev-kit-test) && return 1
    [[ $out == *'+# ^@'* && $out == *'+LABEL hidden=1'* && $out == *'+^IRUN true'* && $out != *'Binary'* ]]
}
check "diff shows what a file with a NUL holds, and tabs" diff_shows_binary
in_volume 'printf "FROM scratch AS dev\nLABEL x=y\n" > Dockerfile'
in_volume 'printf "\033]0;title\007{}\n" > .devcontainer/devcontainer.json'
show_escapes() {
    [[ $("$script" show dev-kit-test devcontainer.json) == '^[]0;title^G{}' ]]
}
check "show makes control characters visible" show_escapes

# A fork keeps its own files next to upstream's: .devcontainer/Dockerfile, and both files in
# .devcontainer/fork/ when upstream has a devcontainer of its own. prepare records the layout in
# ./layout and refuses when the repository changes it; diff and show use the recorded one, so what
# the volume holds cannot change which files they compare
check "prepare records the layout" grep -qx root layout
in_volume 'printf "FROM scratch AS dev\nRUN true\n" > .devcontainer/Dockerfile'
layout_refused() {
    ! prepare && grep -q "now in the layout 'devcontainer', but ./layout records 'root'" "$tmp/prepare.log"
}
check "prepare refuses a layout the repository changed to" layout_refused
recorded_layout_used() {
    local out
    out=$("$script" diff dev-kit-test) && return 1
    [[ $out == *'+++ repository: Dockerfile'* && $out == *'+LABEL x=y'* && $out != *'RUN true'* ]]
}
check "diff compares the recorded layout, whatever the volume holds now" recorded_layout_used
rm layout
fork_dockerfile() {
    local out
    prepare && grep -qx devcontainer layout \
        && grep -q "repository's .devcontainer/Dockerfile differs" "$tmp/prepare.log" || return 1
    out=$("$script" diff dev-kit-test) && return 1
    [[ $out == *'+++ repository: .devcontainer/Dockerfile'* && $out == *'+RUN true'* && $out != *'LABEL x=y'* ]] \
        && [[ $out == *'+++ repository: .devcontainer/devcontainer.json'* ]] \
        && [[ $("$script" show dev-kit-test Dockerfile 2> "$tmp/shown.err") == $'FROM scratch AS dev\nRUN true' ]] \
        && grep -q 'showing .devcontainer/Dockerfile' "$tmp/shown.err"
}
check "with the layout devcontainer the fork's own Dockerfile is compared" fork_dockerfile
in_volume 'mkdir .devcontainer/fork && printf "{ \"name\": \"fork\" }\n" > .devcontainer/fork/devcontainer.json'
fork_directory() {
    local out
    ! prepare && grep -q "now in the layout 'fork', but ./layout records 'devcontainer'" "$tmp/prepare.log" || return 1
    echo fork > layout
    out=$("$script" diff dev-kit-test) && return 1
    [[ $out == *'+++ repository: .devcontainer/fork/devcontainer.json'* && $out == *'+++ repository: .devcontainer/fork/Dockerfile'* ]] \
        && [[ $("$script" show dev-kit-test devcontainer.json 2> /dev/null) == '{ "name": "fork" }' ]] \
        && ! "$script" show dev-kit-test Dockerfile 2> "$tmp/shown.err" \
        && grep -q 'cannot read .devcontainer/fork/Dockerfile' "$tmp/shown.err"
}
check "with the layout fork both files are taken from .devcontainer/fork/" fork_directory
in_volume 'rm -rf .devcontainer/fork .devcontainer/Dockerfile'
rm layout

# What the volume holds cannot make the reading container hang or grow
in_volume 'ln -sf /dev/zero .devcontainer/devcontainer.json && head -c 3000000 /dev/zero | tr "\0" x > Dockerfile'
limits() {
    local size
    ! timeout 60 "$script" show dev-kit-test devcontainer.json > "$tmp/shown" 2> /dev/null || return 1
    [[ ! -s $tmp/shown ]] || return 1
    size=$(timeout 60 "$script" show dev-kit-test Dockerfile | wc -c)
    ((size == 1048576))
}
check "show reads no devices and at most 1 MiB" limits

# No clone while a container uses the volume (it could put hooks into the clone)
in_volume 'rm -rf .git'
docker run -d --name dev-kit-test-holder -v dev-kit-test-workspace:/src --entrypoint sleep "$image" 60 > /dev/null
refuses_clone() {
    ! prepare && grep -q 'a container uses it' "$tmp/prepare.log"
}
check "prepare does not clone while a container uses the volume" refuses_clone
docker rm -f -v dev-kit-test-holder > /dev/null
refuses_leftovers() {
    ! prepare && grep -q 'has files but no repository' "$tmp/prepare.log" && ! grep -q 'cloning' "$tmp/prepare.log"
}
check "prepare does not clone into a volume with files" refuses_leftovers

# show --raw passes the file on unchanged, for saving it
in_volume 'rm -f .devcontainer/devcontainer.json && printf "{ \"name\": \"caf\303\251\" }\n" > .devcontainer/devcontainer.json'
raw() {
    "$script" show --raw dev-kit-test devcontainer.json > "$tmp/raw" && [[ $(cat "$tmp/raw") == '{ "name": "café" }' ]]
}
check "show --raw passes the file on unchanged" raw

# deploy runs the dev-kit command in PATH on the host with ./etc/deploy.env, on the refs of the
# recorded repository (here its main without a release, then with one). A stand-in for curl
# records how it is called and fails like a closed port, so a deploy that gets as far as the
# webhook fails there. A global hooksPath and template with a reference-transaction hook show
# whether any hook runs (HOME is the test's own).
mkdir -p "$tmp/bin-deploy" "$tmp/hooks" "$tmp/template/hooks"
ln -s "$(cd "$(dirname "$script")/.." && pwd)/src/dev-kit/bin/dev-kit" "$tmp/bin-deploy/dev-kit"
printf '#!/bin/sh\n{ printf "%%s\\n" "$@"; env; } >> "%s/curl.log"\nexit 7\n' "$tmp" > "$tmp/bin-deploy/curl"
printf '#!/bin/sh\ntouch "%s/hooked"\n' "$tmp" > "$tmp/hooks/reference-transaction"
cp "$tmp/hooks/reference-transaction" "$tmp/template/hooks/"
chmod +x "$tmp/bin-deploy/curl" "$tmp/hooks/reference-transaction" "$tmp/template/hooks/reference-transaction"
git config --global core.hooksPath "$tmp/hooks"
git config --global init.templateDir "$tmp/template"
printf 'DEPLOY_WEBHOOK_URL=http://127.0.0.1:9/webhook\nDEPLOY_WEBHOOK_SECRET=s3cret\nDEPLOY_TIMEOUT=5\n' > etc/deploy.env
chmod 600 etc/deploy.env
deploy() {
    PATH="$tmp/bin-deploy:$PATH" "$script" deploy "$@" > "$tmp/deploy.log" 2>&1
}
unreleased() {
    ! deploy dev-kit-test && grep -q 'is not a release' "$tmp/deploy.log"
}
check "deploy refuses main without a release" unreleased
forks() {
    ! deploy --fork dev-kit-test \
        && grep -q "deploying origin/main at $(git -C "$repo" rev-parse --short=7 main)" "$tmp/deploy.log" \
        && grep -q 'webhook call failed' "$tmp/deploy.log"
}
check "deploy --fork calls the webhook for a commit without a release" forks
git -c core.hooksPath=/dev/null -C "$repo" tag v9.9.40 main
deploys() {
    ! deploy dev-kit-test \
        && grep -q "deploying 9.9.40 (origin/main at $(git -C "$repo" rev-parse --short=7 main))" "$tmp/deploy.log" \
        && grep -q 'webhook call failed' "$tmp/deploy.log"
}
check "deploy checks the release on the repository and calls the webhook" deploys
check "deploy hands the secret to curl neither as an argument nor in the environment" \
    bash -c 'grep -q "^http://127.0.0.1:9/webhook$" "$1" && ! grep -q s3cret "$1"' _ "$tmp/curl.log"
check "deploy runs no hook" test ! -e "$tmp/hooked"
git config --global --unset core.hooksPath
git config --global --unset init.templateDir
no_command() {
    ! PATH=/usr/bin:/bin "$script" deploy dev-kit-test > "$tmp/deploy.log" 2>&1 \
        && grep -q 'needs the dev-kit command in PATH' "$tmp/deploy.log"
}
check "deploy needs the dev-kit command in PATH" no_command
rm etc/deploy.env
no_settings() {
    ! deploy dev-kit-test && grep -q 'no ./etc/deploy.env' "$tmp/deploy.log"
}
check "deploy refuses without ./etc/deploy.env" no_settings

# sbx-setup sets a sandbox up from its host folder: network, Claude Code's managed files, deploy key
# and git identity, then the clone. A stand-in for sbx records its calls and what it gets on stdin.
setup_dir=$HOME/.config/dev-kit/dev-kit-setup
setup_repo=git@example.com:me/dev-kit-setup.git
mkdir -p "$tmp/bin-setup" "$setup_dir/sbx" "$setup_dir/etc" "$HOME/.ssh" "$HOME/.config/dev-kit/claude-code"
cat > "$tmp/bin-setup/sbx" << EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$tmp/sbx.log"
if [[ "\$*" == *"exec -i -u root"* ]]; then
    cat > "$tmp/sbx-root.tar"
    printf '%s\n' "\${@: -2}" > "$tmp/sbx-identity"
fi
EOF
chmod +x "$tmp/bin-setup/sbx"
echo 'schemaVersion: "1"' > "$setup_dir/sbx/sbxenv.yaml"
echo 'DEPLOY_WEBHOOK_SECRET=s3cret' > "$setup_dir/etc/deploy.env"
echo 'example.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl' > "$HOME/.ssh/known_hosts"
printf '{ "mcpServers": { "notes": { "type": "http", "url": "https://mcp.example.com/mcp" } } }\n' \
    > "$HOME/.config/dev-kit/claude-code/managed-mcp.json"
echo '{}' > "$HOME/.config/dev-kit/claude-code/managed-settings.json"
git config --global user.name "Setup Test"
git config --global user.email setup@example.com
setup() {
    rm -f "$tmp/sbx.log"
    (cd / && PATH="$tmp/bin-setup:$PATH" "$script" sbx-setup "$@") > "$tmp/setup.log" 2>&1
}
first_setup() {
    ! setup --private dev-kit-setup "$setup_repo" && grep -q 'created etc/deploy-key' "$tmp/setup.log" \
        && grep -q 'add the deploy key shown above' "$tmp/setup.log" && ! grep -q 'exec dev-kit-setup' "$tmp/sbx.log" \
        && grep -qx "$setup_repo" "$setup_dir/repository"
}
check "sbx-setup creates a deploy key and stops before the clone" first_setup
cat "$tmp/sbx.log" > "$tmp/sbx-first.log"
check "sbx-setup allows Claude Code, the repository's server and the MCP servers" grep -qx \
    -- '--no-input policy allow network --sandbox dev-kit-setup api.anthropic.com:443,platform.claude.com:443,claude.ai:443,downloads.claude.ai:443,example.com:22,mcp.example.com:443' \
    "$tmp/sbx-first.log"
check "sbx-setup allows the VS Code server's download, GET only" grep -q \
    -- '--no-input policy allow network --sandbox dev-kit-setup --method GET,HEAD --path /commit:\*/server-linux-x64/stable update.code.visualstudio.com:443' \
    "$tmp/sbx-first.log"
check "sbx-setup denies the claude.ai connectors" grep -qx -- '--no-input policy deny network --sandbox dev-kit-setup mcp-proxy.anthropic.com:443' "$tmp/sbx-first.log"
setup_files() {
    [[ $(tar -tf "$tmp/sbx-root.tar" | grep -v '/$' | sort | tr '\n' ' ') == "claude-code/CLAUDE.md claude-code/managed-mcp.json claude-code/managed-settings.json dev-kit/deploy-key dev-kit/known_hosts " ]] \
        && tar -xOf "$tmp/sbx-root.tar" claude-code/CLAUDE.md | grep -qx '# my rules' \
        && tar -xOf "$tmp/sbx-root.tar" claude-code/CLAUDE.md | grep -q 'dev-kit-host push dev-kit-setup' \
        && tar -xOf "$tmp/sbx-root.tar" dev-kit/deploy-key | cmp -s - "$setup_dir/etc/deploy-key" \
        && [[ $(cat "$tmp/sbx-identity") == $'Setup Test\nsetup@example.com' ]]
}
check "sbx-setup hands the sandbox CLAUDE.md, managed files, deploy key and identity, not deploy.env" setup_files
second_setup() {
    setup --private dev-kit-setup "$setup_repo" || {
        cat "$tmp/setup.log"
        return 1
    }
    grep -q "^--no-input exec dev-kit-setup sh -c .* sh /home/agent/workspace/dev-kit-setup $setup_repo" "$tmp/sbx.log" \
        && grep -qx -- '--no-input run -d --name dev-kit-setup' "$tmp/sbx.log" \
        && [[ $(tail -n 1 "$tmp/sbx.log") == '--no-input run -d --name dev-kit-setup' ]]
}
check "sbx-setup clones and makes the sandbox detached once the key exists" second_setup
setup_refuses() {
    local message=$1
    shift
    ! setup "$@" && grep -q "$message" "$tmp/setup.log" && ! grep -q 'exec' "$tmp/sbx.log" 2> /dev/null
}
check "sbx-setup refuses another repository than the recorded one" \
    setup_refuses 'records another repository' dev-kit-setup git@example.com:me/other.git
check "sbx-setup refuses a path on the host" setup_refuses 'not a path on the host' dev-kit-setup /srv/repo.git
mkdir -p "$HOME/.config/dev-kit/dev-kit-nosbx"
check "sbx-setup refuses a host folder without sbx/sbxenv.yaml" \
    setup_refuses 'no sbx/sbxenv.yaml' dev-kit-nosbx git@example.com:me/x.git
# Only plain host names reach the policy; a URL from managed-mcp.json is never shown (it may hold a
# token), only the server's name
injected() {
    printf '{ "mcpServers": { "notes": { "url": "%s" } } }\n' "$1" > "$HOME/.config/dev-kit/claude-code/managed-mcp.json"
    ! setup --private dev-kit-setup "$setup_repo" && grep -q "MCP server 'notes'" "$tmp/setup.log" \
        && ! grep -q 'evil' "$tmp/sbx.log" "$tmp/setup.log"
}
check "sbx-setup allows only plain host names" injected 'https://mcp.example.com,evil.example.com/mcp'
before_question_mark() {
    printf '{ "mcpServers": { "notes": { "url": "https://mcp.example.com?@evil.example.com/" } } }\n' \
        > "$HOME/.config/dev-kit/claude-code/managed-mcp.json"
    setup --private dev-kit-setup "$setup_repo" && grep -q 'example.com:22,mcp.example.com:443$' "$tmp/sbx.log" \
        && ! grep -q 'evil' "$tmp/sbx.log" "$tmp/setup.log"
}
check "sbx-setup takes the host before a ? as curl does" before_question_mark
check "sbx-setup refuses git's remote helpers" setup_refuses 'cannot tell the server' dev-kit-setup 'ext::sh -c evil'
check "sbx-setup refuses a repository on another server than recorded" \
    setup_refuses 'records another repository' dev-kit-setup 'https://example.com/me/dev-kit-setup.git'
# A public repository is read over https, without a deploy key: an ssh URL (the one push uses)
# becomes the https URL of the same server, the policy allows 443 and not 22, and the sandbox gets
# no key
public_dir=$HOME/.config/dev-kit/dev-kit-public
mkdir -p "$public_dir/sbx"
echo 'schemaVersion: "1"' > "$public_dir/sbx/sbxenv.yaml"
public_setup() {
    setup dev-kit-public git@example.com:me/dev-kit-public.git || {
        cat "$tmp/setup.log"
        return 1
    }
    [[ ! -e $public_dir/etc/deploy-key ]] \
        && grep -qx -- '--no-input policy allow network --sandbox dev-kit-public api.anthropic.com:443,platform.claude.com:443,claude.ai:443,downloads.claude.ai:443,example.com:443,mcp.example.com:443' "$tmp/sbx.log" \
        && grep -q "^--no-input exec dev-kit-public sh -c .* sh /home/agent/workspace/dev-kit-public https://example.com/me/dev-kit-public.git" "$tmp/sbx.log" \
        && [[ $(tar -tf "$tmp/sbx-root.tar" | grep -v '/$' | sort | tr '\n' ' ') == "claude-code/CLAUDE.md claude-code/managed-mcp.json claude-code/managed-settings.json " ]] \
        && tar -xOf "$tmp/sbx-root.tar" claude-code/CLAUDE.md | grep -q 'over https without credentials' \
        && grep -qx 'git@example.com:me/dev-kit-public.git' "$public_dir/repository"
}
check "sbx-setup reads a public repository over https, with no deploy key" public_setup
mkdir -p "$HOME/.config/dev-kit/dev-kit-private/sbx"
echo 'schemaVersion: "1"' > "$HOME/.config/dev-kit/dev-kit-private/sbx/sbxenv.yaml"
check "sbx-setup --private needs an ssh URL" \
    setup_refuses 'needs an ssh URL' --private dev-kit-private https://example.com/me/dev-kit-private.git
rm "$HOME/.config/dev-kit/claude-code/managed-mcp.json"
git config --global --unset user.name
git config --global --unset user.email

# Refusals
check "diff and show of an unknown name create no volume" bash -c '! "$1" diff dev-kit-nothing && ! docker volume inspect dev-kit-nothing-workspace > /dev/null 2>&1' _ "$script"
check "an invalid name is refused" bash -c '! "$1" prepare "Bad Name" /x' _ "$script"
check "a taken name is refused" bash -c '! "$1" prepare claude-code /x' _ "$script"
check "it works in the host folder, wherever it is called from" bash -c 'cd / && "$1" show dev-kit-test devcontainer.json > /dev/null' _ "$script"
check "without a host folder it refuses" bash -c '"$1" diff dev-kit-nothing 2>&1 | grep -q "no host folder"' _ "$script"

((failed == 0))
