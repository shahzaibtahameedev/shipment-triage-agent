# The backend has no build step: tsconfig.json is noEmit and imports carry
# explicit .ts extensions, so the image ships sources plus tsx. The Angular UI
# is built in its own stage and served by the API from web/dist.

# package-lock.json was produced by npm 11, which tolerates a nested
# gcp-metadata resolution under promptfoo -> mongoose -> mongodb that the
# npm 10 bundled with node:22 rejects as out of sync. Pin the same npm the
# project already uses (see web/package.json packageManager) so `npm ci`
# validates the lockfile the same way it does on a developer machine.
FROM node:22-slim AS base
RUN npm install -g npm@11.9.0

FROM base AS web
WORKDIR /usr/src/web
COPY web/package.json web/package-lock.json ./
RUN npm ci
COPY web/ ./
RUN npm run build

FROM base
WORKDIR /usr/src/app

# npm ci must keep devDependencies: tsx lives there. Do not set
# NODE_ENV=production here, or the runtime loader is left out of the image.
COPY --chown=node:node package.json package-lock.json ./
RUN npm ci

COPY --chown=node:node . .
COPY --from=web --chown=node:node /usr/src/web/dist web/dist

# logs/ is gitignored and excluded by .dockerignore, so create it owned by
# node: the named volume mounted here is seeded from this directory and
# inherits its ownership, which a read_only root filesystem depends on.
RUN mkdir -p logs && chown node:node logs

USER node

ENV API_HOST=0.0.0.0
EXPOSE 3001

# Default: the API and the MCP tool server in one container (see the script),
# run with Node's built-in type stripping instead of tsx to fit a 512 MB memory
# cap. docker-compose runs them as separate services and overrides this command.
CMD ["bash", "scripts/start-all.sh"]
