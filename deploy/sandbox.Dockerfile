# What a sandbox holds: tools for the model and the script that runs a command.
# Build from the repository root: docker build -f deploy/sandbox.Dockerfile .
FROM debian:13-slim
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
      ca-certificates curl diffutils file git jq less patch procps python3 python3-venv ripgrep unzip zip \
      nodejs npm \
      chromium chromium-driver python3-selenium fonts-liberation \
      poppler-utils python3-docx python3-openpyxl python3-pil python3-xlsxwriter python3-typing-extensions \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --uid 10001 --home-dir /sandbox --no-create-home --shell /bin/bash agent \
    && install -d -o agent -g agent /sandbox
# Debian has no python-pptx. Its dependencies come from apt above.
# A build behind a mirror passes --build-arg PIP_INDEX_URL.
ARG PIP_INDEX_URL
RUN python3 -m venv /tmp/pip \
    && echo 'python-pptx==1.0.2 --hash=sha256:160838e0b8565a8b1f67947675886e9fea18aa5e795db7ae531606d68e785cba' \
      >/tmp/requirements.txt \
    && /tmp/pip/bin/pip install --no-cache-dir --no-deps --require-hashes --only-binary :all: \
      --target /usr/local/lib/python3.13/dist-packages -r /tmp/requirements.txt \
    && rm -rf /tmp/pip /tmp/requirements.txt
# The language servers that check an edit of a file.
# A build behind a mirror passes --build-arg NPM_CONFIG_REGISTRY.
ARG NPM_CONFIG_REGISTRY
COPY deploy/sandbox/lsp/package.json deploy/sandbox/lsp/package-lock.json /usr/local/lib/kumonren-lsp/
RUN cd /usr/local/lib/kumonren-lsp \
    && npm ci --ignore-scripts --no-audit --no-fund --cache /tmp/npm \
    && rm -rf /tmp/npm \
    && chmod -R a+rX . \
    && ln -s "$PWD/node_modules/.bin/pyright-langserver" \
      "$PWD/node_modules/.bin/typescript-language-server" /usr/local/bin/
COPY deploy/sandbox/run-command.sh /usr/local/bin/run-command.sh
COPY docs/guide/browser.md /usr/local/share/kumonren/browser.md
COPY docs/guide/documents.md /usr/local/share/kumonren/documents.md
COPY LICENSE NOTICE /licenses/
# OpenShell keeps the files of /sandbox and refuses an image that runs as root.
USER 10001:10001
WORKDIR /sandbox
ENV HOME=/sandbox
