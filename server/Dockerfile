# The NavFit image: one image for both the app and the worker containers (compose.yaml picks the
# command). Build it with `docker compose build`. Nothing secret is copied in: tokens are mounted at run
# time. Pin NODE_IMAGE to a digest of your own if you want byte-for-byte rebuilds.
ARG NODE_IMAGE=node:24-bookworm-slim

FROM ${NODE_IMAGE} AS build
WORKDIR /src
COPY package.json package-lock.json ./
COPY packages/core/package.json packages/core/
COPY packages/service/package.json packages/service/
RUN npm ci --no-audit --no-fund
COPY tsconfig.json vitest.config.ts ./
COPY scripts ./scripts
COPY packages ./packages
RUN npm run build

FROM ${NODE_IMAGE}
# Claude Code for the worker, at a fixed version (the worker's command line is tested against it). The app never runs it.
ARG CLAUDE_CODE_VERSION=2.1.332
RUN npm install -g "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" --no-audit --no-fund && npm cache clean --force
ENV NODE_ENV=production \
    TZ=UTC \
    NAVFIT_DATA=/data \
    NAVFIT_SECRETS=/secrets \
    NAVFIT_BACKUPS=/backups \
    NAVFIT_PROMPTS=/app/prompts
WORKDIR /app
COPY --from=build /src/packages/service/dist ./dist
COPY --from=build /src/packages/service/prompts ./prompts
# The node image's own non-root user is 1000:1000.
USER 1000:1000
EXPOSE 8080 8091
CMD ["node", "dist/service.mjs"]
