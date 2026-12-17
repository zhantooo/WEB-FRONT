# syntax=docker/dockerfile:1.7
# API image: compiled JS only, prod deps only, non-root, read-only-rootfs friendly.
ARG NODE_IMAGE=node:22.22-alpine3.23@sha256:968df39aedcea65eeb078fb336ed7191baf48f972b4479711397108be0966920

FROM ${NODE_IMAGE} AS build
ENV PNPM_HOME=/pnpm PATH=/pnpm:$PATH
RUN corepack enable
WORKDIR /src
COPY pnpm-lock.yaml pnpm-workspace.yaml package.json .npmrc* ./
COPY apps/api/package.json apps/api/
RUN --mount=type=cache,id=pnpm,target=/pnpm/store pnpm install --frozen-lockfile --filter @silteme/api...
COPY tsconfig.base.json ./
COPY apps/api apps/api
RUN pnpm --filter @silteme/api build \
 && pnpm --filter @silteme/api deploy --prod /out \
 && rm -rf /out/src /out/test /out/Dockerfile /out/tsconfig*.json /out/vitest.config.ts

FROM ${NODE_IMAGE} AS runtime
# The runtime never installs packages: drop npm/corepack/yarn (their bundled deps carry CVEs).
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack /opt/yarn-* \
  /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack /usr/local/bin/yarn /usr/local/bin/yarnpkg
ARG APP_VERSION=dev
ENV NODE_ENV=production PORT=4000 APP_VERSION=${APP_VERSION} OTEL_SERVICE_NAME=silteme-api
WORKDIR /app
COPY --from=build --chown=node:node /out ./
USER node
EXPOSE 4000
# Probes are defined in Kubernetes (/healthz, /readyz); no curl in the image.
CMD ["node", "--enable-source-maps", "--import", "./dist/telemetry.js", "dist/server.js"]
