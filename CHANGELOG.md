# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.4.1] - 2026-12-20

### Changed

- Experimental: the kit for Docker Sandboxes (`sbx/dev-kit/`) brings the `dev-kit` command of the 1.4.0 release instead of 1.2.0, so a sandbox has `dev-kit statusline` for the status line set in the managed settings.

## [1.4.0] - 2026-12-20

### Added

- `dev-kit statusline`: a status line for Claude Code with the model, the context window and the usage of the 5-hour and 7-day limits, the same in every devcontainer, Docker Sandbox and on the host. Set it with `"statusLine": {"type": "command", "command": "dev-kit statusline"}` in the managed settings (`~/.config/dev-kit/claude-code/managed-settings.json`, now part of the example); a Docker Sandbox, whose own status line prints nothing in the terminal, needs the Docker Sandboxes kit of this release for the command.

### Fixed

- Experimental: the README's example `sbxenv.yaml` gives the kit's git source as `git+https://github.com/KebapBoy/dev-kit.git#ref=v1.3.0&dir=sbx/dev-kit`. sbx 0.55 reads `ref` and `dir` only from the fragment: with the former `?ref=v1.2.0#dir=sbx/dev-kit` it takes `?ref=…` for part of the URL, and creating the sandbox fails at cloning the kit (`… info/refs not valid: is this a git repository?`). Sandboxes that already exist keep working; change the line in the host's copy (`~/.config/dev-kit/<repository>/sbx/sbxenv.yaml`) and in the repository's `sbx/` before you create one again.

## [1.3.0] - 2026-12-07

### Changed

- Experimental: the kit for Docker Sandboxes (`sbx/dev-kit/`) brings the `dev-kit` command of the 1.2.0 release instead of 1.1.0, so a sandbox has `release`, `job` and the `deploy` that reads only the refs of `origin`.
- Experimental: `dev-kit-host sbx-setup` no longer gives every sandbox a deploy key. The sandbox reads the repository over https without credentials, which is all a public repository needs: an ssh URL (the one `push` uses) is turned into the https URL of the same server, the policy allows the server's port 443 and not 22, and no key is created or installed. For a private repository add `--private`: it works as before (read-only deploy key and host keys in `/etc/dev-kit`, ssh to port 22) and needs an ssh URL. A sandbox that has the key and the rule from an earlier run keeps them until you remove them (`sbx policy rm network`, and `rm /etc/dev-kit/deploy-key` in the sandbox as root).

## [1.2.0] - 2026-12-07

### Added

- Experimental: a kit for [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) (`sbx/dev-kit/`), which runs Claude Code in a microVM with a network policy instead of a devcontainer. It brings `just` and the `dev-kit` command of the 1.1.0 release and lets git sign commits and tags through your SSH agent. The README ("Docker Sandboxes") shows a project's `sbxenv.yaml`, which loads the kit from a dev-kit release, and what the host needs.
- Experimental: `dev-kit-host sbx-setup myapp <repository>`, which a sandbox's `sbxenv.yaml` runs on the host after the sandbox is created, does for a Docker Sandbox what `prepare` does for a devcontainer, so that a repository's `sbxenv.yaml` holds nothing of your host: it allows Claude Code's hosts, the repository's server, your MCP servers and the VS Code server's download and denies the claude.ai connectors; installs your `CLAUDE.md` (with a note that the sandbox cannot push), the managed settings and MCP servers in `/etc/claude-code`; installs the read-only deploy key, with which git in the sandbox fetches, also from a private repository; sets git's identity from yours; clones the repository; and makes the sandbox detached, so that Claude Code keeps working without a connection.
- Experimental: `dev-kit-host push myapp main` pushes from the Docker Sandbox `myapp` when the host folder has `sbx/sbxenv.yaml` and no devcontainer files (a folder with both pushes from the one that exists and refuses if both do). git in the sandbox writes the branches and tags as a bundle; the host takes them over, shows and pushes them as from a volume. `push` also marks changes to `sbx/` and `sbxenv.yaml` as changes to how the code is run, and when it pushes a release or `main` it compares the repository's `sbx/` with the host folder's copy and offers to take changed and new files over, as with the devcontainer files.
- `dev-kit-host push` asks at the end whether to deploy, when it pushed a release tag (`v<x.y.z>`; `--fork`: the branch the stack follows) and `etc/deploy.env` exists in the host folder, so a release takes one command. `--yes` never deploys: it names the command instead.
- Experimental: `dev-kit-host deploy myapp` (`--fork` for a fork) deploys from the host with the host folder's `etc/deploy.env` (of a devcontainer or a sandbox), so a Docker Sandbox needs no webhook secret. It runs the `dev-kit` command in `PATH` in an empty repository whose only remote is the recorded repository; nothing of the repository lands on the host.

### Changed

- `dev-kit-host` works in the host folder `~/.config/dev-kit/<name>` of the name it is given, from wherever it is called, instead of in the current directory: `push`, `diff`, `show`, `deploy` and `prepare` read `repository`, the copies and `etc/` only from there, so a checkout that holds files of the same names cannot stand in for the host folder. Calls from the host folder, such as the devcontainers' `initializeCommand`, work as before.
- `dev-kit deploy` reads only the refs of `origin` (`git ls-remote`) instead of fetching the branch and every tag: it needs to know only what the branch and the release tags point to. A release tag that is only local is reported as "is not a release". Of several release tags at the commit it takes the highest `v<x.y.z>`, and other tags there (such as `v1.2.3.4`) no longer make it refuse.

### Fixed

- Run and Debug (F5) of the Python/uv example starts the app in a freshly built devcontainer. The Python extension of VS Code looks for the interpreter `/home/dev/.venv/bin/python` only once, when VS Code starts, and the environment came into being only later with `just install`, so the debugger found no Python, a second F5 failed the same way, and Pylance and the test view found no interpreter until a reload of the window. The stage `dev` of the `Dockerfile` now creates the empty environment (`RUN uv venv /home/dev/.venv` after `USER dev`), which `just install` fills as before. Repositories that follow the example: add that line to the `Dockerfile` (also to the host's copy in `~/.config/dev-kit/<repository>/.devcontainer/`) and rebuild the devcontainer.

## [1.1.0] - 2026-11-30

### Added

- The feature installs `jq`, so Claude Code and scripts in the devcontainer can read JSON such as `package-lock.json` or an API response without a tool of the project's own.
- `DEPLOY_BRANCH` in `deploy.env`: `dev-kit deploy` deploys a stack that follows another branch than `main`, such as a fork whose upstream calls it `master`. It fetches and checks that branch on `origin` and names it in the webhook's `ref`. Only plain branch names are accepted.
- `DEPLOY_RESOLVE` in `deploy.env` (`host:port:address`, several separated by commas): `dev-kit deploy` sends the webhook and health calls to that address like `curl --resolve`, keeping URL and certificate check. It avoids a CDN such as Cloudflare, which gives up after 100 seconds, when Dockhand is also reachable directly in your network.
- `dev-kit-host diff`, `show` and the warning of `prepare` work for forks, whose upstream keeps the `Dockerfile` in the root: a fork keeps its own as `.devcontainer/Dockerfile`, or both files in `.devcontainer/fork/` when upstream has a devcontainer of its own. `prepare` records which of the three layouts a repository has in the file `layout` of the host folder and refuses to go on when the repository changes it (delete `layout` after reading what changed), so code in the container cannot hide a change from `diff`. Repositories of your own are unaffected.
- `dev-kit-host push` keeps the host's copies of `devcontainer.json` and `Dockerfile` in step with the repository: when it pushes a release tag (`v<x.y.z>`), or else `main` (or `master`), it shows how the copies differ from the repository's files there before it asks to push, and afterwards asks whether to take them over (then rebuild the devcontainer). It never takes them over without asking: `--yes` only shows the difference, an answer typed ahead does not count, and a symbolic link, a file over 1 MiB, a file with control characters or a difference of more than 200 lines is not offered.
- `dev-kit-host push --force` replaces a branch you rebased, for example a feature branch kept on top of a fork's upstream. It shows the commits the branch loses on the remote, names the branches it replaces again right before the question, always asks, and replaces them with `--force-with-lease` on what it showed, so a push someone made in between is not lost. `main`, `master`, the repository's default branch and tags are never replaced, and nothing is replaced when the repository names no default branch. Without `--force`, a branch that does not contain the remote one is now refused before the question instead of failing in the push.
- `dev-kit-host push` of a release tag (`v<x.y.z>`) takes the other release tags of the volume along that the repository does not have yet, so an earlier release tag you did not push does not stay behind. They are shown like any pushed tag; tags the repository has already are left alone.

### Changed

- The Prettier configuration of the Node/SvelteKit example uses double quotes and trailing commas wherever they are allowed (`singleQuote: false`, `trailingComma: "all"`), and its files are formatted that way.
- The examples no longer install the dependencies and start the app when the devcontainer starts (`postStartCommand` and `.devcontainer/serve.sh` are gone; `postCreateCommand` only copies `.env.example` to `.env`). Instead `.vscode/launch.json` starts the app from the working tree with the debugger of the stack (Run and Debug, F5): the dev server in a JavaScript Debug Terminal, debugpy, Delve (now in the Go stage `dev`) or Xdebug (now in the PHP stage `dev`, loaded only for the debug session). Its task `install` runs the new recipe `just install` first, which `check`, `fmt` and `serve` also run, so a fresh devcontainer installs the dependencies when they are first needed. Ports the examples do not list, such as a debugger's, are no longer forwarded automatically, and Xdebug's client listens only on `127.0.0.1`.
- `dev-kit-host show` names the file it reads on stderr and fails when the repository has no such regular file, instead of printing nothing.

### Fixed

- `dev-kit-host` works with a repository on a local path that belongs to a user whose UID is not 1000: git in its containers (UID 1000) refused such a repository as of "dubious ownership". A push to it still needs write access for UID 1000: give it to a group that UID 1000 is in (`core.sharedRepository group`) or with an ACL for UID 1000, never to everyone, since whoever can write a repository can plant hooks that run when you use it. Such a repository is mounted writable only for the push itself, and a path with a comma, quote or line break is refused.
- The Python/uv example's image no longer carries the OCI labels of the uv base image (uv's description, license, revision and build date): it sets each of them itself.
- `dev-kit release` sets the version in `package.json` with `npm version --ignore-scripts`, so the repository's `preversion` and `version` scripts no longer run.
- `dev-kit release` stops when node cannot read `package.json` instead of skipping it as no version source, and finds the `[project]` table of a `pyproject.toml` with CRLF line ends or a comment after the header (keeping the line ends when it sets the version), but not one inside a multi-line string.
- The messages of `dev-kit` show every character outside printable ASCII, such as an escape sequence, a line break, an 8-bit control character or a bidi override in a webhook's or health URL's answer, as `?`, so such an answer cannot change the terminal or fake a line of its own.
- `dev-kit fork-sync` lets only printable ASCII through: an upstream commit subject or tag name with an 8-bit control character (such as CSI, U+009B) could move the cursor and overwrite the report, for example hide `result: conflicts` behind a fake `result: clean`. Other characters, umlauts too, are shown as `?`. `dev-kit job wait` shows these 8-bit control characters as `?` as well and keeps other UTF-8 text.
- `dev-kit-host diff` shows what a repository's file holds even when it contains a NUL byte: before, diff called such a file binary and showed none of its content, so a change to the `Dockerfile` or `devcontainer.json` could go unread. Tabs are now shown as `^I`, so they cannot push text to where it looks like another line.

## [1.0.2] - 2026-11-24

### Changed

- Publishing no longer waits for approval in the GitHub environment `release`: pushing the release tag, which only the owner does from the host, is the approval. The checks still run on the tag first.
- The checks no longer run on every push to `main`, only on pull requests, on release tags and when started by hand.
- The GitHub release links to the published package.

### Fixed

- The Node/SvelteKit example answers `/healthz` with `Response.json` instead of the `json` helper of SvelteKit, which is deprecated in SvelteKit 3.
- `dev-kit deploy` no longer fails when a proxy in front of Dockhand gives up waiting for the webhook (504, or 524 from Cloudflare after 100 seconds) while Dockhand keeps deploying: it says so and waits until `DEPLOY_HEALTH_URL` reports the release. Without a health URL, and for `--fork`, it cannot tell whether the deploy succeeds and fails asking you to check the stack in Dockhand.
- `dev-kit release` no longer counts a `package.json` or `pyproject.toml` without a version as a version source, so a PHP or Go app whose `package.json` only holds development tools (Prettier, ESLint) next to `VERSION` can be released instead of failing with "more than one version source".

## [1.0.1] - 2026-11-22

### Changed

- Publishing runs the checks on the release tag first, and after publishing creates a GitHub release with the changelog section of the version.

### Fixed

- `dev-kit release` stops when the repository has a `justfile` but `just` is not installed, instead of releasing without running `just check`.

## [1.0.0] - 2026-11-22

### Added

- Devcontainer feature `ghcr.io/kebapboy/dev-kit/dev-kit`: Claude Code (native installer, channel `stable` or `latest`) with the VS Code extension, git, ssh-keygen for signed commits, just, curl, openssl and ripgrep, on Debian- and Alpine-based images. All devcontainers with the feature share one Claude Code configuration in the volume `dev-kit-claude`, so you sign in and set up MCP servers once.
- `dev-kit release <x.y.z> -m <summary>` turns `[Unreleased]` in the changelog into a release: it checks the repository (clean tree on `main`, a greater version, entries to release, `just check`), sets the version in `VERSION`, `package.json`, `pyproject.toml` or `version.go`, commits `chore: release x.y.z` and tags `v<x.y.z>`, signed if git has a key. `dev-kit release --push` pushes the release commit and its tag together.
- `dev-kit deploy` deploys the release on `origin/main` through the signed webhook of the repository's Dockhand git stack and waits until the app reports the new version; `--fork` deploys `main` of a fork without a release. Its settings come from `~/.config/dev-kit/<repository>/etc/deploy.env` on the host, mounted read-only into the devcontainer, so the container needs no Dockhand token.
- `dev-kit fork-sync` fetches `upstream` of a fork and shows the upstream releases and commits it does not have yet, and whether merging them (or a given release with `--to`) would conflict, without touching the working tree.
- `dev-kit job` runs a long command (build, test suite) in the background with its output in a log file, and `dev-kit job wait` waits for it in steps of at most 240 seconds and returns at once when it is done, with its exit code and the end of the log. An AI agent that waits this way calls a tool before its prompt cache expires, so a long build no longer costs a new write of the whole conversation. `stop` ends the command with everything it started, `list` shows all jobs. The example managed settings set the lifetime of the prompt cache for every devcontainer.
- Examples for new repositories in Node/SvelteKit, Python/uv, Go and PHP: Dockerfile with the stages `base`, `build`, `dev` and `app`, a demo and a Dockhand installation as compose files, a devcontainer with the feature, a `justfile` (`check`, `fmt`, `serve`, `demo`, `release`, `deploy`), editor and linter settings, and a `/healthz` that reports the version.
- Managed Claude Code settings from the host: repositories mount `~/.config/dev-kit/claude-code/` read-only at `/etc/claude-code`, so the MCP servers of every devcontainer (`managed-mcp.json`) and policies such as `allowManagedHooksOnly` (`managed-settings.json`) stay on the host, and code in a devcontainer cannot add hooks or MCP servers for all the others.
- Option `docker` of the feature: Docker Engine, CLI, Buildx and Compose in the devcontainer, with `dockerd` started with the container and the remote user in the group `docker`. It needs the runtime `sysbox-runc` (Sysbox on the host), which runs Docker inside without a privileged container. The examples use it for `just demo` instead of the privileged feature `docker-in-docker`.
- Publishing waits for approval in the GitHub environment `release`, so a pushed release tag alone publishes nothing.
- `host/dev-kit-host` keeps the host apart from the code, which root in a devcontainer can write: the code lives in the Docker volume `<repository>-workspace`, and the devcontainer is built from copies of the repository's `devcontainer.json` and `Dockerfile` in `~/.config/dev-kit/<repository>/` on the host, which no container mounts. Run from `initializeCommand`, it copies your `CLAUDE.md`, clones the repository into the volume (never while a container uses it), reads the volume only in throwaway containers without privileges, warns when the repository's files differ from the host's copies (`diff`, `show`), and pushes branches and tags from the volume after showing every new commit and the files it changes, and asking (`push`), so the devcontainer itself can sign commits but not push; it fetches with a read-only deploy key that `prepare` creates. The examples use it.
