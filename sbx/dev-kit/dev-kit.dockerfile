# syntax=docker/dockerfile:1
# Content of the dev-kit mixin for Docker Sandboxes (dev-kit.yaml): just and the dev-kit command of
# a dev-kit release, in /usr/local. Only /out of the build stage lands in the sandbox. The release
# is cloned by its tag and checked against its commit; just is checked against its checksum.
FROM alpine/git:v2.52.0@sha256:4a0e72d49596a1f5d3701aeedafdadc5c0da4062be4657c7bdc4017387f591cc AS build
ARG TARGETARCH
ARG DEV_KIT_VERSION=1.1.0
ARG DEV_KIT_COMMIT=9661b3886a71679d69252ae802c3001ac6135714
ARG JUST_VERSION=1.59.0
RUN git clone --quiet --depth 1 --branch "v$DEV_KIT_VERSION" https://github.com/KebapBoy/dev-kit.git /dev-kit \
    && test "$(git -C /dev-kit rev-parse HEAD)" = "$DEV_KIT_COMMIT" \
    && mkdir -p /out/usr/local/bin /out/usr/local/lib/dev-kit \
    && cp /dev-kit/src/dev-kit/lib/*.sh /out/usr/local/lib/dev-kit/ \
    && echo "$DEV_KIT_VERSION" > /out/usr/local/lib/dev-kit/VERSION \
    && install -m 0755 /dev-kit/src/dev-kit/bin/dev-kit /out/usr/local/bin/dev-kit
# Checksums of the just release (from its SHA256SUMS), the same as in src/dev-kit/install.sh
RUN case "$TARGETARCH" in \
        amd64) arch=x86_64 sum=409044617b6f06517c1035e55ca38c8c856ff8b650e41bc2aa1ef82d5903a23e ;; \
        arm64) arch=aarch64 sum=23871b1702bfd550fb5f901778fd4290ecf2ee034a45a889fbe96d89b188086d ;; \
        *) echo "unsupported architecture $TARGETARCH" >&2 && exit 1 ;; \
    esac \
    && name="just-$JUST_VERSION-$arch-unknown-linux-musl.tar.gz" \
    && wget -q -O "/tmp/$name" "https://github.com/casey/just/releases/download/$JUST_VERSION/$name" \
    && echo "$sum  /tmp/$name" | sha256sum -c - > /dev/null \
    && tar -xzf "/tmp/$name" -C /out/usr/local/bin just \
    && chmod 0755 /out/usr/local/bin/just

FROM scratch
COPY --from=build /out /
