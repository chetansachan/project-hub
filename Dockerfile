# syntax=docker/dockerfile:1.7
#
# One-container hub for the free Render tier: a single web service serves every
# project behind path prefixes. nginx owns the public port and forwards to the
# apps running inside this image.

FROM alpine:3.20 AS src
RUN apk add --no-cache git
RUN git clone --depth 1 https://github.com/chetansachan/Booking-System /src/booking

FROM golang:1.23-alpine AS ws-build
RUN apk add --no-cache git
RUN git clone --depth 1 https://github.com/chetansachan/WebSocket /src/ws
WORKDIR /src/ws
RUN CGO_ENABLED=0 go build -o /out/wsapi ./cmd/api

FROM golang:1.26 AS multiroom-build
RUN git clone --depth 1 https://github.com/chetansachan/Multi-Room-ChatApp /src/multiroom
WORKDIR /src/multiroom
# Static binary: the runtime stage is Alpine, so a cgo-linked glibc build
# would fail to start there.
RUN CGO_ENABLED=0 go build -o /out/multiroom .

FROM golang:1.26 AS whiteboard-build
RUN git clone --depth 1 https://github.com/chetansachan/Real-time-Whiteboard-App /src/whiteboard
WORKDIR /src/whiteboard/backend
RUN CGO_ENABLED=0 go build -o /out/whiteboard ./cmd

FROM node:22-alpine AS booking-build
WORKDIR /app
COPY --from=src /src/booking/backend/package.json /src/booking/backend/package-lock.json ./
RUN npm ci
COPY --from=src /src/booking/backend/tsconfig.json /src/booking/backend/tsconfig.build.json ./
COPY --from=src /src/booking/backend/apps ./apps
COPY --from=src /src/booking/backend/libs ./libs
RUN npm run build

FROM node:22-alpine AS runtime
RUN apk add --no-cache bash rabbitmq-server su-exec nginx
WORKDIR /app
ENV NODE_ENV=production

COPY --from=booking-build /app/package.json /app/package-lock.json ./
RUN npm ci --omit=dev
COPY --from=booking-build /app/dist ./dist
COPY --from=src /src/booking/backend/apps/booking/sql ./sql
COPY --from=src /src/booking/backend/docker/bootstrap-db.js ./docker/bootstrap-db.js
COPY --from=src /src/booking/backend/docker/rabbitmq-free.conf /etc/rabbitmq/rabbitmq.conf
COPY --from=ws-build /out/wsapi ./apps-bin/wsapi
COPY --from=multiroom-build /out/multiroom ./apps-bin/multiroom/app
COPY --from=multiroom-build /src/multiroom/index.html ./apps-bin/multiroom/index.html
COPY --from=whiteboard-build /out/whiteboard ./apps-bin/whiteboard/app
# The backend opens "file://migrations" relative to its working directory.
COPY --from=whiteboard-build /src/whiteboard/backend/migrations ./apps-bin/whiteboard/migrations
COPY docker/bootstrap-whiteboard.js ./docker/bootstrap-whiteboard.js
COPY docker/nginx.conf.template ./docker/nginx.conf.template
COPY docker/hub-entrypoint.sh ./docker/hub-entrypoint.sh
RUN sed -i 's/\r$//' ./docker/hub-entrypoint.sh ./docker/bootstrap-db.js ./docker/bootstrap-whiteboard.js \
 && chmod +x ./docker/hub-entrypoint.sh \
 && mkdir -p /var/log/nginx /run/nginx

EXPOSE 10000
CMD ["bash", "docker/hub-entrypoint.sh"]