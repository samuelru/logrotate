<p align="center">
  <img src=".github/assets/logrotate-logo.png" alt="Docker Logrotate Logo" width="200" height="200">
</p>

# Docker Logrotate

[![Build and Publish Docker Image](https://github.com/samuelru/logrotate/actions/workflows/docker-publish.yml/badge.svg)](https://github.com/samuelru/logrotate/actions/workflows/docker-publish.yml)
[![Docker Hub](https://img.shields.io/docker/pulls/samuelrunggaldier/logrotate.svg)](https://hub.docker.com/r/samuelrunggaldier/logrotate)

A Docker image that performs log rotation for other containers running in the same Docker Swarm environment.

## Overview

This container runs logrotate to manage log files from other containers in your Docker Swarm. It helps prevent log files from growing too large and consuming all available disk space. The container is designed to be lightweight and configurable through environment variables.

## Features

- Rotates log files from other containers in the same Docker Swarm
- Configurable rotation interval (daily, weekly, monthly, yearly)
- Configurable size-based rotation
- Configurable number of backup copies to keep
- Timezone support
- Automatic compression of rotated logs

## Usage

### Environment Variables

All environment variables are optional and have default values:

| Variable | Description | Default | Options |
|----------|-------------|---------|---------|
| `LOGS_PATH` | Path to log files to rotate | `/logs/*.log` | One or more absolute path patterns, separated by spaces |
| `TRIGGER_INTERVAL` | How often to rotate logs | `daily` | `hourly`, `daily`, `weekly`, `monthly`, `yearly` |
| `MAX_SIZE` | Rotate if log file size reaches this threshold | `NONE` | `NONE` or size (e.g., `1k`, `10M`, `1G`) |
| `MAX_AGE` | Remove rotated logs older than N days | `365` | `NONE` or days (e.g., `7`, `30`, `365`) |
| `MAX_BACKUPS` | Number of backup copies to keep | `365` | Any non-negative integer |
| `DELAYCOMPRESS` | Delay compression of rotated logs until next rotation | `true` | `true`, `false` |
| `TZ` | Timezone | `UTC` | Any valid timezone (e.g., `Europe/Berlin`) |
| `SU_USER` | User for the logrotate `su` directive; set it together with `SU_GROUP` when the log directory is writable by a group or by everyone | not set | Numeric UID of the log owner, or a user that exists inside the container |
| `SU_GROUP` | Group for the logrotate `su` directive | not set | Numeric GID of the log owner, or a group that exists inside the container |

Values are validated at startup. The container stops with an error message if a value is not allowed, for example a `LOGS_PATH` that is not absolute or contains characters other than letters, digits and `_ . / * ? [ ] @ + : , = -`.

### Docker Compose Example

```yaml
version: '3.8'

services:
  # Example service that generates logs. Replace it with your own service,
  # for example Traefik with "--accesslog.filepath=/logs/access.log".
  app:
    image: alpine:3
    command:
      - sh
      - -c
      - 'while true; do echo "$$(date) example log line" >> /logs/app.log; sleep 1; done'
    volumes:
      - logs:/logs  # folder containing app.log
    deploy:
      restart_policy:
        condition: on-failure
        delay: 5s

  # Logrotate service
  logrotate:
    image: samuelrunggaldier/logrotate:latest  # Use latest version, or specify a version like 2.0.0
    volumes:
      - logs:/logs
    environment:
      TZ: "Europe/Berlin"
      LOGS_PATH: "/logs/*.log"
      TRIGGER_INTERVAL: daily
      MAX_SIZE: NONE
      MAX_AGE: 365
      MAX_BACKUPS: 365
      DELAYCOMPRESS: "true"
    deploy:
      restart_policy:
        condition: on-failure
        delay: 5s

volumes:
  logs:
    driver: local
```

The application has to append to its log file, because logrotate copies the log and then truncates it in place (`copytruncate`).

The [docker-compose.yml](docker-compose.yml) in this repository additionally contains the options described under [Hardening](#hardening).

### When Logs Are Rotated

- At the interval set with `TRIGGER_INTERVAL` (at minute 0 of the hour for `hourly`, otherwise at midnight in the timezone set with `TZ`).
- If `MAX_SIZE` is set: additionally whenever a log has reached that size. This is checked when the container starts and then every 15 minutes.

Starting or restarting the container does not rotate logs that are below `MAX_SIZE`. If logrotate cannot rotate a file, for example because of missing permissions, the error is written to the container log and the remaining files are still rotated.

### Run on Docker Desktop (Windows/macOS)

You can run this stack locally with Docker Desktop using Docker Compose. The included `docker-compose.yml` already contains an example app that writes a log line every second for `logrotate` to rotate.

Steps:

1. Clone this repository or copy the `docker-compose.yml` into an empty folder.
2. From that folder, start the stack:
   ```bash
   docker compose up -d
   ```
3. Watch the `logrotate` container logs:
   ```bash
   docker compose logs -f logrotate
   ```
4. List rotated files (example uses the named volume `logs` mounted at `/logs`):
   ```bash
   docker compose exec logrotate sh -lc "ls -l /logs"
   ```
5. Stop and clean up when done:
   ```bash
   docker compose down -v
   ```

Notes for Windows/macOS:

- The provided compose file uses a named volume (`logs`), which works out-of-the-box on Docker Desktop. If you prefer a bind mount, use `./logs:/logs` and ensure the project folder is within a directory shared with Docker Desktop (Settings → Resources → File sharing).
- Timezone can be set via `TZ` (e.g., `Europe/Berlin`).
- You can change which files are rotated by adjusting `LOGS_PATH` (default `/logs/*.log`).
- If you use a bind mount (`./logs:/logs`) and see an error like: `error: skipping "/logs/*.log" because parent directory has insecure permissions (...) Set "su" directive in config file`, set `SU_USER` and `SU_GROUP`. This adds `su user group` to the logrotate config. See [The `su` Directive](#the-su-directive) for which values to use.

Run without Compose (optional):

```bash
docker run -d --name logrotate \
  -e TZ=UTC \
  -e LOGS_PATH="/logs/*.log" \
  -e TRIGGER_INTERVAL=daily \
  -e MAX_SIZE=NONE \
  -e MAX_BACKUPS=365 \
  -v logs:/logs \
  samuelrunggaldier/logrotate:latest
```

### Deployment

To deploy the stack to a Docker Swarm:

```bash
docker stack deploy -c docker-compose.yml mystack
```

## Security

### Hardening

The container runs as root, because it has to read and truncate log files that belong to the users of other containers. It needs nothing else, so the root filesystem can be read-only and all capabilities except the following five can be dropped:

```yaml
logrotate:
  image: samuelrunggaldier/logrotate:latest
  volumes:
    - logs:/logs
    # Generated configuration; needed because the root filesystem is read-only
    - type: tmpfs
      target: /run/logrotate
  read_only: true
  cap_drop:
    - ALL
  cap_add:
    - CHOWN         # keep the owner of rotated files
    - DAC_OVERRIDE  # read and truncate logs owned by other users
    - FOWNER        # keep the mode of rotated files
    - SETGID        # cron, and the su directive
    - SETUID        # the su directive
  security_opt:
    - no-new-privileges:true  # ignored by "docker stack deploy"
```

These options require version 2.0.0 or later. Older images write their configuration to `/etc` and fail to start with a read-only root filesystem.

### The `su` Directive

logrotate refuses to rotate logs in a directory that is writable by everyone, or by a group other than root, because any user with write access to such a directory could make logrotate act on files of their choice. It reports `parent directory has insecure permissions`. This typically happens with bind mounts on Docker Desktop.

Setting `SU_USER` and `SU_GROUP` tells logrotate which user to rotate as. Prefer the numeric UID and GID that own the log files (see `ls -ln` in the log directory) over `root`: logrotate then has no more access to the volume than the application that writes the logs.

```yaml
environment:
  SU_USER: 1000
  SU_GROUP: 1000
```

A numeric ID that is unknown inside the container is registered in `/etc/passwd` and `/etc/group` at startup. This needs a writable root filesystem, so it cannot be combined with `read_only: true`. Users and groups that already exist in the image, such as `root` or `nobody`, work with a read-only root filesystem.

### Other Notes

- Whoever can set the environment variables of the container decides which files are rotated and deleted. Treat that as privileged access.
- Do not mount more than the log directories into the container.
- To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Common Configurations

### Daily Rotation with Size Limit

```yaml
logrotate:
  image: samuelrunggaldier/logrotate:latest
  volumes:
    - logs:/logs
  environment:
    TRIGGER_INTERVAL: daily
    MAX_SIZE: 100M
    MAX_BACKUPS: 30
```

### Weekly Rotation

```yaml
logrotate:
  image: samuelrunggaldier/logrotate:latest
  volumes:
    - logs:/logs
  environment:
    TRIGGER_INTERVAL: weekly
    MAX_BACKUPS: 52
```

### Rotating Specific Log Files

```yaml
logrotate:
  image: samuelrunggaldier/logrotate:latest
  volumes:
    - logs:/logs
  environment:
    LOGS_PATH: "/logs/app-*.log"
```

### With Delayed Compression

```yaml
logrotate:
  image: samuelrunggaldier/logrotate:latest
  volumes:
    - logs:/logs
  environment:
    TRIGGER_INTERVAL: daily
    MAX_BACKUPS: 30
    DELAYCOMPRESS: "true"
```

## Building the Image

### Local Build

To build the Docker image locally:

```bash
docker build -t samuelrunggaldier/logrotate:latest .
```

### CI/CD Pipeline

This project uses GitHub Actions for continuous integration and delivery:

1. **Automated Builds**: Every push to the main branch and pull request triggers an automated build.
   Before an image is published, the shell scripts are linted, the [smoke test](TESTING.md) runs and the image is scanned for known vulnerabilities.
2. **Versioned Releases**: Creating a tag with the format `v*` (e.g., `v2.0.0`) triggers a versioned release.
3. **Monthly Updates**: The image is automatically rebuilt and published on the first day of each month to ensure it stays up-to-date.
4. **Docker Hub Publishing**: Successfully built images are automatically published to [Docker Hub](https://hub.docker.com/r/samuelrunggaldier/logrotate).

### Versioning Strategy

The Docker images follow semantic versioning:

| Tag Format | Example | Description |
|------------|---------|-------------|
| `latest` | `samuelrunggaldier/logrotate:latest` | Latest stable build from the main branch (updated monthly) |
| `{version}` | `samuelrunggaldier/logrotate:2.0.0` | Specific version (from git tag v2.0.0) |
| `{major}.{minor}` | `samuelrunggaldier/logrotate:2.0` | Latest patch version of a specific minor version |
| `{major}` | `samuelrunggaldier/logrotate:2` | Latest minor.patch version of a specific major version |
| `main` | `samuelrunggaldier/logrotate:main` | Latest build from the main branch (same as latest, updated monthly) |
| `sha-{commit}` | `samuelrunggaldier/logrotate:sha-a1b2c3d` | Build from a specific commit |

To use a specific version in your docker-compose.yml, choose one of these options:

```yaml
# Option 1: Use a specific version
logrotate:
  image: samuelrunggaldier/logrotate:2.0.0
```

```yaml
# Option 2: Use latest 2.x.x version
logrotate:
  image: samuelrunggaldier/logrotate:2
```

```yaml
# Option 3: Use latest version
logrotate:
  image: samuelrunggaldier/logrotate:latest
```

All changes are listed in the [changelog](CHANGELOG.md). Version 2 contains breaking changes; see [Upgrading from 1.x](CHANGELOG.md#upgrading-from-1x) before switching from a 1.x image.

## Troubleshooting

### Logs Not Rotating

1. Check that the log files match the pattern specified in `LOGS_PATH`
2. Verify that the container has proper permissions to access the log files
3. Check the container logs for any errors:
   ```bash
   docker service logs mystack_logrotate
   ```

### Container Exiting Unexpectedly

1. Check the container logs. A line starting with `ERROR:` names the environment variable that was rejected
2. With a read-only root filesystem, make sure a tmpfs is mounted at `/run/logrotate`
3. Check system resources (memory, disk space)

### "Destination Already Exists" Error

If you see errors like `error: destination /logs/access.log-YYYYMMDD already exists, skipping rotation`:

1. This is fixed in the latest version by using a more precise timestamp format that includes hours, minutes, and seconds
2. If using an older version, you can work around this by:
   - Manually removing the existing rotated log files
   - Restarting the logrotate container
   - Scheduling the container to run at different times than when logs are created

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

## Third-Party Components

This project uses the following third-party components:

- [Alpine Linux](https://alpinelinux.org/) - Licensed under [GNU General Public License](https://www.gnu.org/licenses/gpl-3.0.en.html)
- [logrotate](https://github.com/logrotate/logrotate) - Licensed under [GNU General Public License v2](https://www.gnu.org/licenses/old-licenses/gpl-2.0.en.html)
- [tzdata](https://www.iana.org/time-zones) - Public Domain
- [BusyBox](https://busybox.net/) (shell, cron and gzip; part of Alpine Linux) - Licensed under [GNU General Public License v2](https://www.gnu.org/licenses/old-licenses/gpl-2.0.en.html)

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

By contributing to this project, you agree that your contributions will be licensed under the project's MIT License.