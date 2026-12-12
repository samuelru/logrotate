#!/bin/sh
#
# Copyright (c) 2025 Samuel Runggaldier
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.

set -eu

# All generated files live in one directory, so the root filesystem can be
# mounted read-only (mount a tmpfs at this path in that case).
RUN_DIR="/run/logrotate"
CONFIG_FILE="${RUN_DIR}/logrotate.conf"
STATE_FILE="${RUN_DIR}/logrotate.status"
CRON_DIR="${RUN_DIR}/crontabs"

warn() {
    echo "WARNING: $*" >&2
}

die() {
    echo "ERROR: $*" >&2
    exit 1
}

# Strip one pair of surrounding quotes from a string
strip_quotes() {
    value="$1"
    # Remove leading and trailing double quotes
    value="${value#\"}"
    value="${value%\"}"
    # Remove leading and trailing single quotes
    value="${value#\'}"
    value="${value%\'}"
    printf '%s' "$value"
}

# True if $1 is a non-negative integer of at most 9 digits
is_uint() {
    case "$1" in
        '' | *[!0-9]* | ??????????*) return 1 ;;
    esac
    return 0
}

# logrotate only accepts users and groups that exist in /etc/passwd and
# /etc/group, also when they are given as numeric IDs. The owner of the log
# files usually exists only in the container that writes them, so numeric IDs
# that are unknown here get an entry of their own.
register_su_identity() {
    if is_uint "${SU_GROUP}"; then
        if ! grep -q "^[^:]*:[^:]*:${SU_GROUP}:" /etc/group; then
            echo "logowner:x:${SU_GROUP}:" >> /etc/group ||
                die "Cannot register GID ${SU_GROUP}: /etc/group is not writable (read-only root filesystem?)."
        fi
        su_gid="${SU_GROUP}"
    else
        su_gid=$(awk -F: -v name="${SU_GROUP}" '$1 == name { print $3; exit }' /etc/group)
        [ -n "${su_gid}" ] ||
            die "SU_GROUP '${SU_GROUP}' does not exist inside the container. Use the numeric GID instead."
    fi

    if is_uint "${SU_USER}"; then
        if ! grep -q "^[^:]*:[^:]*:${SU_USER}:" /etc/passwd; then
            echo "logowner:x:${SU_USER}:${su_gid}::/:/sbin/nologin" >> /etc/passwd ||
                die "Cannot register UID ${SU_USER}: /etc/passwd is not writable (read-only root filesystem?)."
        fi
    elif ! id -u "${SU_USER}" > /dev/null 2>&1; then
        die "SU_USER '${SU_USER}' does not exist inside the container. Use the numeric UID instead."
    fi
}

# Every value below ends up in the logrotate configuration, which logrotate
# reads as root and which may contain scripts (postrotate etc.). Values are
# therefore checked against strict allow-lists before the file is written.
validate_config() {
    # LOGS_PATH: one or more absolute glob patterns separated by whitespace.
    # The value is rebuilt from its validated parts, so line breaks cannot
    # reach the configuration file.
    logs_path=""
    set -f
    # shellcheck disable=SC2086
    set -- ${LOGS_PATH}
    set +f
    [ "$#" -gt 0 ] || die "LOGS_PATH must not be empty."
    for pattern in "$@"; do
        case "${pattern}" in
            /*) ;;
            *) die "LOGS_PATH entry '${pattern}' must be an absolute path." ;;
        esac
        case "${pattern}" in
            *[!]A-Za-z0-9_./*?@+:,=[-]*)
                die "LOGS_PATH entry '${pattern}' contains unsupported characters (allowed: letters, digits and _ . / * ? [ ] @ + : , = -)."
                ;;
        esac
        logs_path="${logs_path:+${logs_path} }${pattern}"
    done
    LOGS_PATH="${logs_path}"

    case "${TRIGGER_INTERVAL}" in
        hourly | daily | weekly | monthly | yearly) ;;
        *)
            warn "Invalid TRIGGER_INTERVAL. Using daily as default."
            TRIGGER_INTERVAL="daily"
            ;;
    esac

    # MAX_SIZE: NONE or a number with an optional unit. The unit is normalised
    # to the spelling logrotate expects (k, M, G).
    case "${MAX_SIZE}" in
        NONE | '')
            MAX_SIZE="NONE"
            ;;
        *)
            size_number="${MAX_SIZE%[kKmMgG]}"
            size_unit="${MAX_SIZE#"${size_number}"}"
            if ! is_uint "${size_number}" || [ "${size_number}" -eq 0 ]; then
                die "MAX_SIZE must be NONE or a positive number with an optional unit k, M or G (e.g. 100M)."
            fi
            case "${size_unit}" in
                K) size_unit="k" ;;
                m) size_unit="M" ;;
                g) size_unit="G" ;;
            esac
            MAX_SIZE="${size_number}${size_unit}"
            ;;
    esac

    is_uint "${MAX_BACKUPS}" || die "MAX_BACKUPS must be a non-negative integer."

    case "${MAX_AGE}" in
        NONE | '')
            MAX_AGE="NONE"
            ;;
        *)
            is_uint "${MAX_AGE}" || die "MAX_AGE must be NONE or a number of days."
            ;;
    esac

    case "${DELAYCOMPRESS}" in
        true | TRUE | True) DELAYCOMPRESS="true" ;;
        false | FALSE | False | '') DELAYCOMPRESS="false" ;;
        *)
            warn "Invalid DELAYCOMPRESS. Using false."
            DELAYCOMPRESS="false"
            ;;
    esac

    # SU_USER / SU_GROUP: both or none; names or numeric IDs.
    if [ -n "${SU_USER}" ] && [ -n "${SU_GROUP}" ]; then
        for name in "${SU_USER}" "${SU_GROUP}"; do
            case "${name}" in
                -* | *[!A-Za-z0-9_.-]*)
                    die "SU_USER and SU_GROUP may only contain letters, digits and _ . -"
                    ;;
            esac
        done
        register_su_identity
    elif [ -n "${SU_USER}${SU_GROUP}" ]; then
        warn "SU_USER and SU_GROUP must both be set. Ignoring the 'su' directive."
        SU_USER=""
        SU_GROUP=""
    fi

    if [ ! -e "/usr/share/zoneinfo/${TZ}" ]; then
        warn "Unknown timezone in TZ. Times will be in UTC."
    fi
}

# Function to generate logrotate configuration
generate_logrotate_config() {
    echo "Generating logrotate configuration..."

    {
        echo "${LOGS_PATH} {"
        # When logs reside in a directory that is writable by a group or by
        # everyone (e.g. a bind mount on Docker Desktop), logrotate refuses to
        # rotate unless 'su user group' tells it which identity to use.
        # Prefer the owner of the log files over root.
        if [ -n "${SU_USER}" ]; then
            echo "    su ${SU_USER} ${SU_GROUP}"
        fi
        echo "    ${TRIGGER_INTERVAL}"
        echo "    rotate ${MAX_BACKUPS}"
        echo "    dateext"
        echo "    dateformat -%Y%m%d-%H%M%S"
        echo "    compress"

        # Add delaycompress option if enabled
        if [ "${DELAYCOMPRESS}" = "true" ]; then
            echo "    delaycompress"
        fi

        echo "    missingok"
        echo "    notifempty"
        echo "    copytruncate"

        # Add size condition if specified
        if [ "${MAX_SIZE}" != "NONE" ]; then
            echo "    size ${MAX_SIZE}"
        fi

        # Add max age for rotated files if specified (in days)
        if [ "${MAX_AGE}" != "NONE" ]; then
            echo "    maxage ${MAX_AGE}"
        fi

        echo "}"
    } > "${CONFIG_FILE}"

    echo "Logrotate configuration generated."
    echo "Configuration:"
    echo "--- BEGIN CONFIGURATION ---"
    cat "${CONFIG_FILE}"
    echo "--- END CONFIGURATION ---"
}

# Function to setup cron job
setup_cron() {
    echo "Setting up cron job for logrotate..."

    logrotate_cmd="/usr/sbin/logrotate -s ${STATE_FILE}"

    # TRIGGER_INTERVAL has been validated before
    case "${TRIGGER_INTERVAL}" in
        hourly) schedule="0 * * * *" ;;
        weekly) schedule="0 0 * * 0" ;;
        monthly) schedule="0 0 1 * *" ;;
        yearly) schedule="0 0 1 1 *" ;;
        *) schedule="0 0 * * *" ;;
    esac

    {
        echo "${schedule} ${logrotate_cmd} -f ${CONFIG_FILE}"
        # Additional job to rotate by size if MAX_SIZE is specified (check every 15 minutes)
        if [ "${MAX_SIZE}" != "NONE" ]; then
            echo "*/15 * * * * ${logrotate_cmd} ${CONFIG_FILE}"
        fi
    } > "${CRON_DIR}/root"

    echo "Cron job set up."
    echo "Cron configuration:"
    cat "${CRON_DIR}/root"
}

# Stop cron and let a rotation that is in progress finish, so that no log is
# left half copied or half compressed. Docker's stop timeout is the upper bound.
shutdown() {
    echo "Stopping logrotate container..."
    kill "${crond_pid}" 2> /dev/null || true
    while pidof logrotate > /dev/null 2>&1; do
        sleep 1
    done
    # 128 + SIGTERM, the conventional status for a process ended by a signal.
    # It must not be 0: Docker brings a container with the restart policy
    # "on-failure" back after a daemon restart or reboot only if it ended
    # with a non-zero status.
    exit 143
}

# Main function
main() {
    echo "Starting logrotate container..."

    # Strip quotes from environment variables
    LOGS_PATH=$(strip_quotes "${LOGS_PATH:-/logs/*.log}")
    TRIGGER_INTERVAL=$(strip_quotes "${TRIGGER_INTERVAL:-daily}")
    MAX_SIZE=$(strip_quotes "${MAX_SIZE:-NONE}")
    MAX_AGE=$(strip_quotes "${MAX_AGE:-NONE}")
    MAX_BACKUPS=$(strip_quotes "${MAX_BACKUPS:-365}")
    TZ=$(strip_quotes "${TZ:-UTC}")
    DELAYCOMPRESS=$(strip_quotes "${DELAYCOMPRESS:-false}")
    SU_USER=$(strip_quotes "${SU_USER:-}")
    SU_GROUP=$(strip_quotes "${SU_GROUP:-}")
    export TZ

    validate_config

    echo "Environment variables (after processing):"
    echo "LOGS_PATH: ${LOGS_PATH}"
    echo "TRIGGER_INTERVAL: ${TRIGGER_INTERVAL}"
    echo "MAX_SIZE: ${MAX_SIZE}"
    echo "MAX_AGE: ${MAX_AGE}"
    echo "MAX_BACKUPS: ${MAX_BACKUPS}"
    echo "TZ: ${TZ}"
    echo "DELAYCOMPRESS: ${DELAYCOMPRESS}"
    echo "SU_USER: ${SU_USER}"
    echo "SU_GROUP: ${SU_GROUP}"

    if ! mkdir -p "${CRON_DIR}" 2> /dev/null || ! [ -w "${RUN_DIR}" ]; then
        die "${RUN_DIR} is not writable. With a read-only root filesystem, mount a tmpfs at ${RUN_DIR}."
    fi

    # Generate logrotate configuration
    generate_logrotate_config

    # Setup cron job
    setup_cron

    # Run logrotate once at startup. Not forced: a restarting container must
    # not rotate (and eventually push out) backups on every start. Errors for
    # single files are reported but do not stop the container, so the
    # remaining logs keep being rotated.
    echo "Running logrotate at startup..."
    if ! /usr/sbin/logrotate -s "${STATE_FILE}" "${CONFIG_FILE}"; then
        warn "logrotate reported errors at startup (see above). Continuing; cron will retry."
    fi

    # BusyBox crond ignores SIGTERM when it runs as PID 1, which makes
    # 'docker stop' wait for its timeout and then kill the container. The shell
    # therefore stays PID 1 and forwards the stop signal.
    echo "Starting cron daemon..."
    crond -f -d 8 -c "${CRON_DIR}" &
    crond_pid=$!
    trap shutdown TERM INT

    crond_status=0
    wait "${crond_pid}" || crond_status=$?
    die "Cron daemon exited unexpectedly (status ${crond_status})."
}

# Check if the command is "run"
if [ "${1:-run}" = "run" ]; then
    main
else
    # Execute the command passed as arguments
    exec "$@"
fi
