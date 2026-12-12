#!/usr/bin/env bash
#
# Smoke test for the logrotate image.
#
# Usage: tests/smoke.sh [image]        (default image: logrotate:test)
#
# Build the image first:  docker build -t logrotate:test .
# The test takes a little over a minute, because it waits for cron to start a job.

# Single-quoted scripts below are meant to be expanded by the shell inside the container.
# shellcheck disable=SC2016

set -euo pipefail

# Git Bash on Windows: do not rewrite container paths such as /logs
export MSYS_NO_PATHCONV=1

IMAGE="${1:-logrotate:test}"
PREFIX="lr-smoke-$$"

# The hardening options recommended in the README
HARDENING=(
    --read-only
    --tmpfs /run/logrotate
    --cap-drop ALL
    --cap-add CHOWN
    --cap-add DAC_OVERRIDE
    --cap-add FOWNER
    --cap-add SETGID
    --cap-add SETUID
    --security-opt no-new-privileges
)

failures=0

pass() { echo "  ok    $*"; }
fail() {
    echo "  FAIL  $*"
    failures=$((failures + 1))
}

# check DESCRIPTION COMMAND...  - passes if the command succeeds
check() {
    local description="$1"
    shift
    if "$@" > /dev/null 2>&1; then pass "${description}"; else fail "${description}"; fi
}

cleanup() {
    local containers volumes
    containers=$(docker ps -aq --filter "name=${PREFIX}")
    # shellcheck disable=SC2086
    [ -z "${containers}" ] || docker rm -f ${containers} > /dev/null 2>&1 || true
    volumes=$(docker volume ls -q --filter "name=${PREFIX}")
    # shellcheck disable=SC2086
    [ -z "${volumes}" ] || docker volume rm ${volumes} > /dev/null 2>&1 || true
}
trap cleanup EXIT

# new_volume NAME DIR_MODE - volume with a large and a small log owned by UID/GID 1000
new_volume() {
    docker volume create "$1" > /dev/null
    docker run --rm -v "$1:/logs" --entrypoint sh "${IMAGE}" -c "
        chown 1000:1000 /logs && chmod $2 /logs && cd /logs &&
        head -c 5000 /dev/zero | tr '\0' 'a' > big.log &&
        echo small > small.log &&
        chown 1000:1000 big.log small.log && chmod 640 big.log small.log"
}

in_container() { docker exec "$1" sh -c "$2"; }
force_rotation() {
    docker exec "$1" /usr/sbin/logrotate -s /run/logrotate/logrotate.status -f /run/logrotate/logrotate.conf
}

# --- cron (started first, checked last, because cron needs up to a minute) --------
docker run -d --name "${PREFIX}-cron" "${HARDENING[@]}" "${IMAGE}" sh -c '
    mkdir -p /run/logrotate/crontabs &&
    echo "* * * * * echo CRON_JOB_RAN" > /run/logrotate/crontabs/root &&
    exec crond -f -d 8 -c /run/logrotate/crontabs' > /dev/null

# --- invalid configuration is rejected ---------------------------------------------
echo "Invalid configuration is rejected"

# expect_reject DESCRIPTION DOCKER_ARGS...
expect_reject() {
    local description="$1" output status=0
    shift
    output=$(timeout 30 docker run --rm --name "${PREFIX}-reject" "$@" "${IMAGE}" 2>&1) || status=$?
    docker rm -f "${PREFIX}-reject" > /dev/null 2>&1 || true
    if [ "${status}" -eq 1 ] && grep -q '^ERROR:' <<< "${output}" && ! grep -q 'BEGIN CONFIGURATION' <<< "${output}"; then
        pass "${description}"
    else
        fail "${description} (exit ${status})"
    fi
}

expect_reject "directive injected through MAX_BACKUPS" \
    -e MAX_BACKUPS="$(printf '5\n    postrotate\n        touch /pwned\n    endscript')"
expect_reject "second block injected through LOGS_PATH" \
    -e LOGS_PATH="$(printf '/logs/*.log {\n}\n/etc/passwd')"
expect_reject "relative LOGS_PATH" -e LOGS_PATH="logs/*.log"
expect_reject "LOGS_PATH with shell characters" -e LOGS_PATH='/logs/$(id).log'
expect_reject "MAX_SIZE with unknown unit" -e MAX_SIZE=10X
expect_reject "MAX_AGE that is not a number" -e MAX_AGE=7d
expect_reject "SU_USER that does not exist" -e SU_USER=nosuchuser -e SU_GROUP=root
expect_reject "SU_USER with whitespace" -e SU_USER="root root" -e SU_GROUP=root
expect_reject "numeric SU_USER on a read-only root filesystem" \
    --read-only --tmpfs /run/logrotate -e SU_USER=1000 -e SU_GROUP=1000

# --- rotation in a hardened container ----------------------------------------------
echo "Rotation in a hardened container (read-only, minimal capabilities)"
c="${PREFIX}-main"
new_volume "${PREFIX}-main" 755
docker run -d --name "${c}" "${HARDENING[@]}" -v "${PREFIX}-main:/logs" \
    -e MAX_SIZE=1K -e MAX_BACKUPS=2 -e TRIGGER_INTERVAL=bogus "${IMAGE}" > /dev/null
sleep 3

check "container is running" test "$(docker inspect -f '{{.State.Running}}' "${c}")" = true
check "invalid TRIGGER_INTERVAL falls back to daily in the configuration" \
    in_container "${c}" 'grep -qx "    daily" /run/logrotate/logrotate.conf'
check "MAX_SIZE 1K is written as 1k" in_container "${c}" 'grep -qx "    size 1k" /run/logrotate/logrotate.conf'
check "log above MAX_SIZE is rotated at startup" in_container "${c}" 'ls /logs/big.log-* '
check "log below MAX_SIZE is not rotated at startup" in_container "${c}" '! ls /logs/small.log-*'
check "rotated file keeps owner and mode" \
    in_container "${c}" 'for f in /logs/big.log-*; do [ "$(stat -c "%u:%g %a" "$f")" = "1000:1000 640" ] || exit 1; done'

docker restart "${c}" > /dev/null
sleep 3
check "restart does not rotate again" in_container "${c}" '! ls /logs/small.log-* && [ "$(ls /logs/big.log-* | wc -l)" -eq 1 ]'

check "forced rotation succeeds" force_rotation "${c}"
check "forced rotation rotates the small log" in_container "${c}" 'ls /logs/small.log-*'
for _ in 1 2 3; do
    sleep 1
    in_container "${c}" 'echo more >> /logs/big.log' > /dev/null 2>&1 || true
    force_rotation "${c}" > /dev/null 2>&1 || true
done
check "MAX_BACKUPS limits the number of rotated files" in_container "${c}" '[ "$(ls /logs/big.log-* | wc -l)" -eq 2 ]'
check "older rotated files are compressed" in_container "${c}" 'ls /logs/big.log-*.gz'

start=$(date +%s)
docker stop "${c}" > /dev/null
duration=$(($(date +%s) - start))
check "docker stop finishes quickly (${duration}s)" test "${duration}" -lt 5
check "container reports termination by signal (status 143)" test "$(docker inspect -f '{{.State.ExitCode}}' "${c}")" = 143

# --- su directive --------------------------------------------------------------------
echo "World-writable log directory and the su directive"
new_volume "${PREFIX}-su" 777

c="${PREFIX}-nosu"
docker run -d --name "${c}" -v "${PREFIX}-su:/logs" "${IMAGE}" > /dev/null
sleep 3
check "without su: logrotate refuses the directory" \
    sh -c "docker logs '${c}' 2>&1 | grep -q 'insecure permissions'"
check "without su: container keeps running" test "$(docker inspect -f '{{.State.Running}}' "${c}")" = true
docker rm -f "${c}" > /dev/null

c="${PREFIX}-su"
docker run -d --name "${c}" --cap-drop ALL --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER \
    --cap-add SETGID --cap-add SETUID -v "${PREFIX}-su:/logs" -e SU_USER=1000 -e SU_GROUP=1000 "${IMAGE}" > /dev/null
sleep 3
check "with numeric su: forced rotation succeeds" force_rotation "${c}"
check "with numeric su: rotated file belongs to the log owner" \
    in_container "${c}" 'for f in /logs/big.log-*; do [ "$(stat -c "%u:%g" "$f")" = "1000:1000" ] || exit 1; done'
docker rm -f "${c}" > /dev/null

# --- cron ------------------------------------------------------------------------------
echo "Cron starts jobs with the recommended capabilities"
cron_ok=1
for _ in $(seq 1 70); do
    if docker logs "${PREFIX}-cron" 2>&1 | grep -q '^CRON_JOB_RAN'; then
        cron_ok=0
        break
    fi
    sleep 1
done
check "cron job ran and its output reached the container log" test "${cron_ok}" -eq 0

echo
if [ "${failures}" -gt 0 ]; then
    echo "${failures} check(s) failed."
    exit 1
fi
echo "All checks passed."
