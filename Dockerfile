# syntax=docker/dockerfile:1.27
ARG NUSQLITE3_DIR="/usr/local/lib/nusqlite3"
ARG NUSQLITE3_PATH="${NUSQLITE3_DIR}/libnusqlite3.so"

FROM --platform=$BUILDPLATFORM node:24-alpine AS prepare
ARG AUDIOBOOKSHELF_VERSION
RUN set -ex && apk add git jq curl
RUN set -ex && \
    git clone -b ${AUDIOBOOKSHELF_VERSION} https://github.com/advplyr/audiobookshelf.git /prepare

FROM --platform=$BUILDPLATFORM node:24-alpine AS fetch-client
WORKDIR /fetch
COPY --from=prepare /prepare/package.json /fetch/package.json
COPY --from=prepare /prepare/scripts/fetch-client-react-runtime.js /fetch/scripts/fetch-client-react-runtime.js
RUN set -ex && node scripts/fetch-client-react-runtime.js --out /out/client-react

FROM --platform=$BUILDPLATFORM node:24-alpine AS compile-server

WORKDIR /server
COPY --from=prepare /prepare/index.js /prepare/package* /prepare/tsconfig.server.json /server/
COPY --from=prepare /prepare/server /server/server
RUN npm ci --include=dev --ignore-scripts && npm run build:server

FROM node:24-alpine AS build-server

ARG NUSQLITE3_DIR
ARG TARGETPLATFORM

ENV NODE_ENV=production

RUN apk add --no-cache --update \
    curl \
    make \
    python3 \
    g++ \
    unzip

WORKDIR /server
COPY --from=prepare /prepare/index.js /server
COPY --from=prepare /prepare/package* /server
COPY --from=prepare /prepare/server /server/server
COPY --from=compile-server /server/dist-server /server/dist-server

RUN case "$TARGETPLATFORM" in \
    "linux/amd64") \
    curl -L -o /tmp/library.zip "https://github.com/mikiher/nunicode-sqlite/releases/download/v1.2/libnusqlite3-linux-musl-x64.zip" ;; \
    "linux/arm64") \
    curl -L -o /tmp/library.zip "https://github.com/mikiher/nunicode-sqlite/releases/download/v1.2/libnusqlite3-linux-musl-arm64.zip" ;; \
    *) echo "Unsupported platform: $TARGETPLATFORM" && exit 1 ;; \
    esac && \
    unzip /tmp/library.zip -d $NUSQLITE3_DIR && \
    rm /tmp/library.zip

RUN npm ci --omit=dev

FROM node:24-alpine

ARG NUSQLITE3_DIR
ARG NUSQLITE3_PATH

RUN set -ex && \
    apk add --no-cache --update \
    curl \
    tzdata \
    ffmpeg \
    bash \
    jq \
    shadow \
    su-exec \
    unzip \
    dumb-init && \
    usermod --shell /bin/bash node && \
    rm -rf /var/cache/apk/*

WORKDIR /app

COPY --from=fetch-client /out/client-react /app/client-react
RUN chmod -R a+rwX /app/client-react/.next
COPY --from=build-server /server /app
COPY --from=build-server ${NUSQLITE3_PATH} ${NUSQLITE3_PATH}

ENV PORT=80 \
    CONFIG_PATH="/config" \
    METADATA_PATH="/metadata" \
    SOURCE="docker" \
    REACT_CLIENT_PATH="/app/client-react" \
    NUSQLITE3_DIR=${NUSQLITE3_DIR} \
    NUSQLITE3_PATH=${NUSQLITE3_PATH} \
    NODE_ENV=production

COPY --chmod=755 entrypoint.sh /entrypoint.sh

ENTRYPOINT [ "/entrypoint.sh" ]

CMD ["node", "dist-server/index.js"]

EXPOSE 80
