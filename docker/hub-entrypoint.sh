#!/bin/bash
set -uo pipefail

# Single-container deployment for the booking platform. Render's free tier does
# not offer RabbitMQ or private services, so the broker and every NestJS app run
# side by side in this image. Process supervision is deliberately minimal: if
# any app dies the container exits and Render restarts it.
export HOME=/var/lib/rabbitmq
export RABBITMQ_MNESIA_DIR=/var/lib/rabbitmq/mnesia
export RABBITMQ_LOG_BASE=/var/lib/rabbitmq/log
export RABBITMQ_LOGS=/var/log/rabbitmq/rabbit.log
export RABBITMQ_SASL_LOGS=/var/log/rabbitmq/sasl.log

echo "boot: uid=$(id -u) host=$(hostname) cpus=$(nproc)"
mkdir -p "${RABBITMQ_MNESIA_DIR}" "${RABBITMQ_LOG_BASE}"
chown -R rabbitmq:rabbitmq /var/lib/rabbitmq || echo "boot: chown failed"

echo "starting rabbitmq"
su-exec rabbitmq rabbitmq-server &
RABBIT_PID=$!
sleep 8
echo "--- rabbitmq processes ---"
ps -o pid,ppid,user,args 2>/dev/null | grep -E "beam|epmd|rabbit" | grep -v grep || true
echo "--- epmd names ---"
epmd -names 2>&1 || true

READY=0
for i in $(seq 1 120); do
  if timeout 5 rabbitmq-diagnostics -q ping >/dev/null 2>&1; then
    echo "rabbitmq ready after ${i}s"
    READY=1
    break
  fi
  if ! kill -0 "${RABBIT_PID}" 2>/dev/null; then
    echo "rabbitmq exited during startup" >&2
    break
  fi
  if [ "$((i % 20))" -eq 0 ]; then
    echo "rabbitmq still starting after ${i}s"
    tail -n 15 "${RABBITMQ_LOGS}" 2>/dev/null || true
  fi
  sleep 1
done

if [ "${READY}" -ne 1 ]; then
  echo "rabbitmq did not become ready" >&2
  tail -n 60 "${RABBITMQ_LOGS}" 2>/dev/null || true
  exit 1
fi

echo "provisioning database"
node docker/bootstrap-db.js || exit 1

echo "starting services"
node dist/apps/auth/src/main.js &
AUTH_PID=$!
node dist/apps/booking/src/main.js &
BOOKING_PID=$!
node dist/apps/notification/src/main.js &
NOTIFICATION_PID=$!
GATEWAY_PORT="${GATEWAY_PORT:-10001}"
PORT="${GATEWAY_PORT}" node dist/apps/gateway/src/main.js &
GATEWAY_PID=$!

PUBLIC_PORT="${PORT:-10000}"
echo "starting nginx on ${PUBLIC_PORT}"
sed "s/__PORT__/${PUBLIC_PORT}/" docker/nginx.conf.template > /tmp/nginx.conf
nginx -c /tmp/nginx.conf -g 'daemon off;' &
NGINX_PID=$!

shutdown() {
  echo "shutting down"
  kill "${NGINX_PID}" 2>/dev/null || true
  kill "${GATEWAY_PID}" "${BOOKING_PID}" "${AUTH_PID}" "${NOTIFICATION_PID}" 2>/dev/null || true
  wait "${GATEWAY_PID}" "${BOOKING_PID}" "${AUTH_PID}" "${NOTIFICATION_PID}" 2>/dev/null || true
  kill "${RABBIT_PID}" 2>/dev/null || true
  exit 0
}
trap shutdown TERM INT

wait -n
STATUS=$?
echo "a service exited with status ${STATUS}" >&2
shutdown