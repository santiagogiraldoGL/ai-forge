# Knowledge module (W01-D)

Compose module: `infra/compose/compose.knowledge.yaml`. Services:

| Service | Image | Role |
|---|---|---|
| `obsidian` | `lscr.io/linuxserver/obsidian:v1.15.1-ls156` (digest `sha256:de893836...77803`) | Obsidian in the browser (Selkies GUI, 3000/3001) on the `ai-forge-vault` volume, plus the MCP access path |
| `pageindex` | built from `config/knowledge/pageindex/Dockerfile` (`ai-forge/pageindex:0.8.4`) | PageIndex document processing; `/projects` read-only |

No ports are published and no Docker socket is mounted. Both services sit on `app`; `obsidian` is also on `edge` (its Traefik route is declared but disabled, only for the GUI on port 3000).

## Vault MCP access path

The Obsidian plugin **Local REST API with MCP** (`obsidian-local-rest-api` 5.6.0, coddingtonbear) serves MCP at
`https://obsidian:27124/mcp/` on the `app` network, with `Authorization: Bearer <obsidian_api_key>`.
The TLS certificate is self-signed (SAN `obsidian`), so clients need `-k` or must trust the plugin CA. Never route 27124 through Traefik.

`config/knowledge/obsidian/init/10-forge-obsidian.sh` runs on every container start and:

1. installs the plugin from the pinned release and **verifies sha256 of main.js, manifest.json and styles.css; on any mismatch it removes the plugin files and fails** (the API never starts, so the healthcheck stays unhealthy). No binaries are committed;
2. enables it in `/vault/.obsidian/community-plugins.json` and seeds its `data.json` (API key from the secret, HTTPS 27124, plain HTTP off, `bindingHost` 0.0.0.0, SAN `obsidian`);
3. registers `/vault` as the vault Obsidian opens;
4. on the first start of a fresh `/config`, disables Restricted mode (below).

**Network access needed once:** the first start downloads three files over HTTPS from
`github.com/coddingtonbear/obsidian-local-rest-api/releases/download/5.6.0/`. After that the files live in the vault and no network is needed. For air-gapped hosts, mount a directory with the three release files at `/opt/forge-plugin-cache` (compose override); they are still checksum-verified.

### Restricted mode (community plugins)

Obsidian stores the Restricted-mode choice **outside the vault**, in its Chromium localStorage (`enable-plugin-<vault id>`), so a seeded `community-plugins.json` alone does not load the plugin (a trust dialog appears instead). `seed-local-storage.py` writes a minimal localStorage LevelDB with that flag set, before Obsidian starts, on the first start only (marker `/config/.forge-community-plugins-enabled`; `Local Storage/leveldb` of a fresh profile is replaced). It was verified headlessly with the pinned image. If a future Obsidian version changes the storage format, the fallback is a one-time click on "Turn on community plugins" in the GUI; the plugin files and settings are already in place.

### Vault exclusivity

**No other service may mount the `ai-forge-vault` volume.** The plugin `data.json` inside the vault holds the API key and TLS private key. Other services use the MCP endpoint only. `tests/smoke/knowledge/test-isolation.sh` checks this.

## PageIndex

Pinned to VectifyAI/PageIndex v0.8.4 (MIT), commit `aa5d8350c2f57ca3491ad453805f7b8025f9bf33`, on `python:3.12.8-slim-bookworm` (digest pinned). Transitive Python dependencies use upstream version ranges and float at build time; pin the resulting image digest for reproducibility.

### Supported local source formats

- **Text-based PDF only** through the local SDK (`submit_document`). Scanned or image-heavy PDFs need PageIndex Cloud and are out of scope.
- Upstream's CLI `run_pageindex.py` also accepts `.md`/`.markdown`; the `forge-pageindex` wrapper deliberately accepts `.pdf` only (checked by extension and `%PDF-` header).
- Native source code files are not supported (see `docs/contracts/platform.md`); source lookup uses Git/filesystem tools.
- Indexing calls an LLM provider and needs a key: OpenAI, Anthropic or OpenRouter (`PAGEINDEX_LLM_PROVIDER`). Without a key the container stays healthy and `list` works; `index` exits 3 with a clear message.

### Usage

```bash
docker compose ... exec pageindex forge-pageindex index docs/manual.pdf   # path relative to /projects
docker compose ... exec pageindex forge-pageindex list
docker compose ... exec pageindex forge-pageindex healthcheck
```

The wrapper rejects absolute paths, `..`, symlinks leaving `/projects`, non-PDF names and files without a PDF header (exit 4). Index data lives in `$FORGE_DATA_DIR/knowledge/pageindex/index`.

## Required environment variables

| Variable | Required | Default | Purpose |
|---|---|---|---|
| `FORGE_DATA_DIR` | yes | none | Absolute host path. Uses `$FORGE_DATA_DIR/knowledge/obsidian-config` and `$FORGE_DATA_DIR/knowledge/pageindex` |
| `OBSIDIAN_PUID` / `OBSIDIAN_PGID` | no | `1000` / `1000` | User the Obsidian container runs as; the init chowns `/config` and `/vault` to it |
| `OBSIDIAN_TZ` | no | `Etc/UTC` | Timezone |
| `OBSIDIAN_MEMORY_LIMIT` / `OBSIDIAN_CPUS` | no | `2g` / `2.0` | Limits |
| `PAGEINDEX_UID` / `PAGEINDEX_GID` | no | `1000` / `1000` | PageIndex user; must own `$FORGE_DATA_DIR/knowledge/pageindex` |
| `PAGEINDEX_LLM_PROVIDER` | no | `openai` | `openai`, `anthropic` or `openrouter` |
| `PAGEINDEX_INDEX_MODEL` | no | SDK default | LiteLLM model name, e.g. `anthropic/<model>` |
| `PAGEINDEX_MEMORY_LIMIT` / `PAGEINDEX_CPUS` | no | `1g` / `1.0` | Limits |

Secrets (files under `.runtime/secrets/knowledge/`, never in `.env`): `obsidian_api_key` (generated, random), `pageindex_llm_api_key` (empty until you provide it).

## Bootstrap

```bash
FORGE_DATA_DIR=/abs/path config/knowledge/scripts/generate-secrets.sh   # idempotent; optional PAGEINDEX_LLM_API_KEY
```

Weak credentials are intentional: this is a throwaway local exercise stack and every service is published on `127.0.0.1` only, which is the only reason they are safe. Do not reuse this setup on a reachable host. API tokens and internal service secrets stay random. The Obsidian web UI has no login of its own: the image enables Selkies Basic Auth only when `CUSTOM_USER` / `PASSWORD` (`FILE__PASSWORD`) is set, so the compose service sets none of them (and `SELKIES_ENABLE_BASIC_AUTH=false` explicitly). Authelia (forge-admins) on `vault.forge.localhost` is the only gate, which is acceptable only because port 3000 is never published (internal Docker networks only); the REST/MCP port 27124 stays unrouted behind its bearer API key. `scripts/seed.sh services` recreates an existing obsidian container once if it still carries the old login env, and is a no-op afterwards. An old `obsidian_gui_password` file is no longer used or created; it can be deleted.

Other secrets are generated with `openssl rand -hex 24` (not `tr </dev/urandom | head`, which breaks under `pipefail` on macOS). The directory is mode 0700; files are 0644 so the unprivileged PageIndex user and the init of the Obsidian container can read bind-mounted secrets on Linux hosts.

## Validation

```bash
FORGE_DATA_DIR=/tmp/fd GRAFANA_ADMIN_PASSWORD=x DOCKHAND_ENCRYPTION_KEY=x docker compose \
  -f infra/compose/compose.yaml -f infra/compose/compose.identity.yaml -f infra/compose/compose.scm.yaml \
  -f infra/compose/compose.agents.yaml -f infra/compose/compose.observability.yaml \
  -f infra/compose/compose.management.yaml -f infra/compose/compose.knowledge.yaml config --quiet
tests/smoke/knowledge/run-all.sh      # needs the module running and healthy
```
