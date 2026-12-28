# syntax=docker/dockerfile:1

# one stage for each architecture, docker picks one by TARGETARCH (amd64 | arm64)
FROM scratch AS gitz-amd64
ADD --checksum=sha256:ae44bb6eb74911a3beed3eb6f2894b050c869753e35497196b4cc2fa84415d2f --chmod=755 \
    https://github.com/stopsopaorg/gitz/releases/download/v0.3.1/gitz-linux-x64 \
    /gitz

FROM scratch AS gitz-arm64
ADD --checksum=sha256:c79c517eac7405956c52cd0c3b9f833f8a763182af4ffd3a6ae2745a1d5b89e7 --chmod=755 \
    https://github.com/stopsopaorg/gitz/releases/download/v0.3.1/gitz-linux-arm64 \
    /gitz

FROM gitz-${TARGETARCH} AS gitz

FROM debian:13.2-slim

# git:            the tool of this image; gitz starts it for everything it does
# openssh-client: ssh-agent, ssh-add, and ssh for git over ssh
# curl:           "gitz init" in a repository without gitz.sh downloads its template
RUN apt-get update \
 && apt-get install -y --no-install-recommends git openssh-client ca-certificates curl \
 && rm -rf /var/lib/apt/lists/*

COPY --from=gitz /gitz /usr/local/bin/gitz
COPY entrypoint.sh /entrypoint.sh

# the mounted repository belongs to the user of the host, not to the one of the container
# a host met for the first time is accepted (see "Known hosts" in DOCKER_GIT.md)
RUN git config --system --add safe.directory "*" \
 && printf 'StrictHostKeyChecking accept-new\nLogLevel ERROR\n' > /etc/ssh/ssh_config.d/gitz-git.conf

# GITZ_KEYS_DIR: every private key mounted here is loaded into the ssh-agent
# GITZ_SSH_KEY:  the one of them gitz encrypts and decrypts with
ENV GITZ_KEYS_DIR="/keys" \
    GITZ_SSH_KEY="/keys/gitz"

WORKDIR /work

ENTRYPOINT ["/bin/bash", "/entrypoint.sh"]
CMD ["git", "status"]
