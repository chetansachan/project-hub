#!/bin/bash
set -uo pipefail

# One container, many apps. nginx owns the public port and routes by path;
# the booking platform keeps the root prefix, every other project gets /p/<slug>/.
# Render's free tier allows a single web service, so everything shares this image.

PUBLIC_PORT="${PORT:-10000}"
GATEWAY_PORT=10001

echo "hub: public=${PUBLIC_PORT} gateway=${GATEWAY_PORT}"

export HOME=/var/lib/rabbitmq
export RABBITMQ_MNESIA_DIR=/var/lib/rabbitmq/mnesia
export RABBITMQ_LOG_BASE=/var/lib/rabbitmq/log
export RABBITMQ_LOGS=/var/log/rabbitmq/rabbit.log
export RABBITMQ_SASL_LOGS=/var/log/rabbitmq/sasl.log

mkdir -p "${RABBITMQ_MNESIA_DIR}" "${RABBITMQ_LOG_BASE}" /var/log/nginx /tmp/nginx
chown -R rabbitmq:rabbitmq /var/lib/rabbitmq || echo "hub: chown failed"

echo "hub: starting rabbitmq"
su-exec rabbitmq rabbitmq-server &
RABBIT_PID=$!

READY=0
for i in $(seq 1 120); do
  if timeout 5 rabbitmq-diagnostics -q ping >/dev/null 2>&1; then
    echo "hub: rabbitmq ready after ${i}s"
    READY=1
    break
  fi
  if ! kill -0 "${RABBIT_PID}" 2>/dev/null; then
    echo "hub: rabbitmq exited during startup" >&2
    tail -n 40 "${RABBITMQ_LOGS}" 2>/dev/null || true
    exit 1
  fi
  if [ "$((i % 20))" -eq 0 ]; then
    echo "hub: rabbitmq still starting after ${i}s"
    tail -n 15 "${RABBITMQ_LOGS}" 2>/dev/null || true
  fi
  sleep 1
done

if [ "${READY}" -ne 1 ]; then
  echo "hub: rabbitmq did not become ready" >&2
  exit 1
fi

# `rabbitmq-diagnostics ping` answers as soon as the Erlang node is up, which is
# before the AMQP listener accepts connections. Wait for the socket itself, or
# the apps start against a closed port and the container exits.
AMQP=0
for i in $(seq 1 180); do
  if (echo > /dev/tcp/127.0.0.1/5672) >/dev/null 2>&1; then
    echo "hub: amqp listening after ${i}s"
    AMQP=1
    break
  fi
  if ! kill -0 "${RABBIT_PID}" 2>/dev/null; then
    echo "hub: rabbitmq exited while waiting for amqp" >&2
    tail -n 40 "${RABBITMQ_LOGS}" 2>/dev/null || true
    exit 1
  fi
  sleep 1
done

if [ "${AMQP}" -ne 1 ]; then
  echo "hub: amqp never accepted connections" >&2
  tail -n 40 "${RABBITMQ_LOGS}" 2>/dev/null || true
  exit 1
fi

echo "hub: provisioning database"
node docker/bootstrap-db.js || exit 1

echo "hub: starting booking services"
node dist/apps/auth/src/main.js &
AUTH_PID=$!
node dist/apps/booking/src/main.js &
BOOKING_PID=$!
node dist/apps/notification/src/main.js &
NOTIFICATION_PID=$!
PORT="${GATEWAY_PORT}" node dist/apps/gateway/src/main.js &
GATEWAY_PID=$!

echo "hub: starting nginx on ${PUBLIC_PORT}"
sed "s/__PORT__/${PUBLIC_PORT}/" docker/nginx.conf.template > /tmp/nginx.conf
nginx -c /tmp/nginx.conf -g 'daemon off;' &
NGINX_PID=$!

shutdown() {
  echo "hub: shutting down"
  kill "${NGINX_PID}" "${GATEWAY_PID}" "${BOOKING_PID}" "${AUTH_PID}" "${NOTIFICATION_PID}" 2>/dev/null || true
  wait "${NGINX_PID}" "${GATEWAY_PID}" "${BOOKING_PID}" "${AUTH_PID}" "${NOTIFICATION_PID}" 2>/dev/null || true
  kill "${RABBIT_PID}" 2>/dev/null || true
  exit 0
}
trap shutdown TERM INT

wait -n
STATUS=$?
echo "hub: a service exited with status ${STATUS}" >&2
shutdown