# syntax=docker/dockerfile:1.7
# Worker image: BullMQ consumer (no HTTP). Runs the shared job handlers from @silteme/api via tsx.
ARG NODE_IMAGE=node:22.22-alpine3.23@sha256:968df39aedcea65eeb078fb336ed7191baf48f972b4479711397108be0966920

FROM ${NODE_IMAGE} AS build
ENV PNPM_HOME=/pnpm PATH=/pnpm:$PATH
RUN corepack enable
WORKDIR /src
COPY pnpm-lock.yaml pnpm-workspace.yaml package.json .npmrc* ./
COPY apps/api/package.json apps/api/
COPY apps/worker/package.json apps/worker/
RUN --mount=type=cache,id=pnpm,target=/pnpm/store pnpm install --frozen-lockfile --filter @silteme/worker...
COPY tsconfig.base.json ./
COPY apps/api apps/api
COPY apps/worker apps/worker
RUN pnpm --filter @silteme/worker deploy --prod /out

FROM ${NODE_IMAGE} AS runtime
# The runtime never installs packages: drop npm/corepack/yarn (their bundled deps carry CVEs).
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack /opt/yarn-* \
  /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack /usr/local/bin/yarn /usr/local/bin/yarnpkg
ARG APP_VERSION=dev
ENV NODE_ENV=production APP_VERSION=${APP_VERSION} OTEL_SERVICE_NAME=silteme-worker
WORKDIR /app
COPY --from=build --chown=node:node /out ./
USER node
CMD ["node", "--import", "tsx", "--import", "@silteme/api/telemetry", "src/main.ts"]
