# Agent runtime images (W01-C). One build recipe, two targets:
#   --target opencode  -> OpenCode headless server (opencode serve)
#   --target claude    -> Claude Code behind the forge run API (server.mjs)
# Runs as an unprivileged user; no Docker CLI/socket, no sudo, no package manager at run time.
ARG NODE_IMAGE=node:22.12.0-bookworm-slim

FROM ${NODE_IMAGE} AS base
RUN apt-get update \
    && apt-get install -y --no-install-recommends git ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 agent \
    && useradd --uid 10001 --gid 10001 --create-home --home-dir /home/agent --shell /usr/sbin/nologin agent \
    && mkdir -p /workspaces /projects \
    && chown agent:agent /workspaces
ENV NPM_CONFIG_UPDATE_NOTIFIER=false \
    NPM_CONFIG_FUND=false \
    NPM_CONFIG_AUDIT=false \
    GIT_TERMINAL_PROMPT=0
WORKDIR /workspaces
# Explicit 0755 directory: COPY --chmod would otherwise apply the file mode to implicit parents.
RUN install -d -m 0755 /usr/local/lib/forge /opt/forge
COPY --chmod=0755 entrypoint-common.sh /usr/local/lib/forge/entrypoint-common.sh

FROM base AS opencode
ARG OPENCODE_VERSION=1.19.6
RUN npm install --global opencode-ai@${OPENCODE_VERSION} && npm cache clean --force
COPY --chmod=0755 entrypoint-opencode.sh /usr/local/bin/entrypoint
COPY --chmod=0644 healthcheck-opencode.mjs /usr/local/bin/healthcheck.mjs
USER 10001:10001
ENTRYPOINT ["/usr/local/bin/entrypoint"]

FROM base AS claude
ARG CLAUDE_CODE_VERSION=2.1.337
RUN npm install --global @anthropic-ai/claude-code@${CLAUDE_CODE_VERSION} && npm cache clean --force
COPY --chmod=0755 entrypoint-claude.sh /usr/local/bin/entrypoint
COPY --chmod=0644 claude-api-server.mjs /opt/forge/claude-api-server.mjs
COPY --chmod=0644 healthcheck-claude.mjs /usr/local/bin/healthcheck.mjs
USER 10001:10001
ENTRYPOINT ["/usr/local/bin/entrypoint"]
