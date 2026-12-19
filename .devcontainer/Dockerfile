FROM node:24-bookworm-slim AS node
FROM mcr.microsoft.com/devcontainers/rust:2-bookworm

USER root
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
 && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx \
 && apt-get update \
 && apt-get install -y --no-install-recommends gh python3 \
 && rm -rf /var/lib/apt/lists/* \
 && rustup target add wasm32-unknown-unknown

USER vscode
RUN node --version && npm --version && gh --version && rustc --version \
 && test -d "$(rustc --print target-libdir --target wasm32-unknown-unknown)"
