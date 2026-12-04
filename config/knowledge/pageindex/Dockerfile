# PageIndex document-processing image (W01-D).
# Installs the open-source PageIndex SDK (VectifyAI/PageIndex, MIT) from a pinned upstream commit
# and the `forge-pageindex` wrapper. Runs as an unprivileged uid (set by Compose `user:`), with no
# shell entrypoint magic, no Docker CLI and no package manager use at run time.
ARG PYTHON_IMAGE=python:3.12.8-slim-bookworm@sha256:2199a62885a12290dc9c5be3ca0681d367576ab7bf037da120e564723292a2f0

# Fetch the pinned commit. BuildKit resolves `#<commit>` against the git object id, so the content
# is fixed by the sha (v0.8.4). No git binary is needed in any image layer.
FROM ${PYTHON_IMAGE} AS pageindex-source
ADD https://github.com/VectifyAI/PageIndex.git#aa5d8350c2f57ca3491ad453805f7b8025f9bf33 /src

FROM ${PYTHON_IMAGE}
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    HOME=/tmp \
    LITELLM_LOCAL_MODEL_COST_MAP=True \
    LITELLM_LOG=ERROR

RUN --mount=type=bind,from=pageindex-source,source=/src,target=/src,rw \
    pip install /src

# Explicit 0755 directories: COPY --chmod would otherwise apply the file mode to implicit parents.
RUN install -d -m 0755 /projects /data
COPY --chmod=0755 forge-pageindex /usr/local/bin/forge-pageindex

WORKDIR /data
ENTRYPOINT ["/usr/local/bin/forge-pageindex"]
CMD ["idle"]
