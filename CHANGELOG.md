# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.0.0] - 2026-12-12

This release hardens the image. An existing setup keeps working without changes in most cases; see [Upgrading from 1.x](#upgrading-from-1x) for the exceptions.

### Security

- Environment variables are validated against strict allow-lists before they are written to the logrotate configuration. Previously a line break in a value such as `MAX_BACKUPS` could add arbitrary directives, including scripts that logrotate runs as root.
- The container can run with a read-only root filesystem and with all capabilities dropped except `CHOWN`, `DAC_OVERRIDE`, `FOWNER`, `SETGID` and `SETUID`. The example `docker-compose.yml` uses these options.
- `SU_USER` and `SU_GROUP` accept the numeric UID and GID of the log owner, so that logrotate no longer has to act on a shared volume as root. The documentation no longer recommends `root`.
- The example `docker-compose.yml` no longer contains Traefik with an unauthenticated API on a published port and access to the Docker socket.
- The image no longer contains `bash`, `coreutils`, `findutils` and `grep`. Base packages are upgraded during the build.
- The build workflow pins all actions to a commit, has read-only permissions, scans the image for known vulnerabilities before publishing and attaches an SBOM and build provenance. Monthly rebuilds no longer reuse cached layers, so they pick up package updates.

### Added

- `MAX_AGE` removes rotated logs that are older than the given number of days (default `365`).
- Smoke test in `tests/smoke.sh`, which also runs in the build workflow.
- `SECURITY.md`, Dependabot configuration, `.dockerignore` and `.gitattributes`.
- The build workflow can be started by hand and also runs for version tags without the `v` prefix.

### Changed

- **Breaking:** Starting or restarting the container no longer forces a rotation. Only logs that have reached `MAX_SIZE` are rotated at startup. Previously every start rotated all non-empty logs, so a container in a restart loop could push the real backups out of the `MAX_BACKUPS` window.
- **Breaking:** `LOGS_PATH` must consist of absolute path patterns that contain only letters, digits and `_ . / * ? [ ] @ + : , = -`. Paths with spaces or other characters are rejected.
- **Breaking:** The generated files moved from `/etc/logrotate.d/docker-logs` and `/etc/crontabs/root` to `/run/logrotate/`.
- **Breaking:** The entrypoint is a POSIX shell script; `bash` is not part of the image any more.
- A value that is not allowed stops the container with a message that names the variable, instead of producing a configuration that logrotate rejects.
- If logrotate cannot rotate a file at startup, the error is logged and the container keeps running, so the remaining logs are still rotated.
- `MAX_SIZE` accepts the units in upper and lower case (`1K`, `1k`, `10m`, `10M`).
- `DELAYCOMPRESS` accepts `TRUE` and `True` as well as `true`.

### Fixed

- An invalid `TRIGGER_INTERVAL` now falls back to `daily` as documented. Previously the invalid value was still written to the configuration and logrotate refused to run.
- `docker stop` ends the container immediately. Previously the stop signal was ignored and Docker killed the container after its timeout.

### Upgrading from 1.x

- If you call logrotate yourself, for example with `docker exec`, use the new paths:
  `logrotate -s /run/logrotate/logrotate.status -f /run/logrotate/logrotate.conf`
- If your `LOGS_PATH` contains spaces or characters outside the allowed set, rename the directory or mount it under a different path in the logrotate container.
- If you relied on logs being rotated whenever the container starts, set `MAX_SIZE` or trigger a rotation as shown above.
- If you run your own commands in the container, use `sh` instead of `bash`. The BusyBox versions of `grep`, `find` and similar tools remain available.
- To use a read-only root filesystem, mount a tmpfs at `/run/logrotate`. See the hardening section of the README.

## [1.2.4] - 2026-03-03

### Added

- Images for `linux/arm64` in addition to `linux/amd64`.
- `SU_USER` and `SU_GROUP` to set the logrotate `su` directive, for bind mounts on Docker Desktop.

## [1.2.3] - 2025-11-17

### Fixed

- Rotation when `MAX_SIZE` is set.

## 1.2.2 and earlier

The tags `v1.0.0` to `v1.2.2` point to the same commit as `v1.2.3`. Changes up to that point:

- Rotation of log files from a shared volume at a configurable interval (`TRIGGER_INTERVAL`), by size (`MAX_SIZE`) and with a configurable number of backups (`MAX_BACKUPS`).
- Rotated files are named with a timestamp that includes the time of day.
- `DELAYCOMPRESS` to delay compression until the next rotation.
- Monthly rebuild of the image.

[2.0.0]: https://github.com/samuelru/logrotate/compare/1.2.4...v2.0.0
[1.2.4]: https://github.com/samuelru/logrotate/compare/v1.2.3...1.2.4
[1.2.3]: https://github.com/samuelru/logrotate/releases/tag/v1.2.3
