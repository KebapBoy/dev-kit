#!/bin/sh
# Installs Sysbox on the runner for the GitHub workflows, so the feature tests can start the
# scenarios with "docker": true under the runtime sysbox-runc. The package restarts Docker, which
# is fine on a fresh runner without containers.
set -eu

version=0.7.1
# From the release page https://github.com/nestybox/sysbox/releases/tag/v0.7.1, section "Checksums"
sum=9d6d5484f980d0a17f86c492c1262015c2afb66280bdb97215b79fde6a0261c5
deb="sysbox-ce_$version.linux_amd64.deb"
tmp=$(mktemp -d)
curl -fsSL -o "$tmp/$deb" "https://github.com/nestybox/sysbox/releases/download/v$version/$deb"
echo "$sum  $tmp/$deb" | sha256sum -c -
chmod 0755 "$tmp"
chmod 0644 "$tmp/$deb"
sudo apt-get update -q
sudo apt-get install -y -q "$tmp/$deb"
rm -rf "$tmp"
docker info --format '{{json .Runtimes}}' | grep -q sysbox-runc
# The runtime is registered before the daemons are up: a container started right away can fail with
# "failed to get sysbox-fs mountpoint". Wait for both services and the socket of sysbox-fs.
for _ in $(seq 1 30); do
    if sudo systemctl is-active --quiet sysbox-mgr sysbox-fs && [ -S /run/sysbox/sysfs.sock ]; then
        exit 0
    fi
    sleep 1
done
echo "install-sysbox: sysbox-mgr and sysbox-fs are not running after 30 seconds" >&2
sudo systemctl status --no-pager sysbox-mgr sysbox-fs >&2 || true
exit 1
