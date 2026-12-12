<p align="center">
  <img src="https://raw.githubusercontent.com/samuelru/logrotate/main/.github/assets/logrotate-logo.png" alt="Docker Logrotate Logo" width="200" height="200">
</p>

# Docker Logrotate

A lightweight Docker image that performs log rotation for other containers running in the same Docker environment.

[![Build and Publish Docker Image](https://github.com/samuelru/logrotate/actions/workflows/docker-publish.yml/badge.svg)](https://github.com/samuelru/logrotate/actions/workflows/docker-publish.yml)

## 📦 Available Tags

**Choose the right version for your environment:**

- **`latest`**: Latest stable build (updated monthly) - recommended for testing
- **`2.0.0`**: Specific version (from git tag v2.0.0) - recommended for production
- **`2.0`**: Latest patch version of a specific minor version - for controlled updates
- **`2`**: Latest minor.patch version of a specific major version - for automatic updates

Example: `samuelrunggaldier/logrotate:2.0.0`

Version 2 contains breaking changes. See the [changelog](https://github.com/samuelru/logrotate/blob/main/CHANGELOG.md) before upgrading from 1.x.

## 🔄 Overview

This container runs logrotate to manage log files from other containers in your Docker environment. It helps prevent log files from growing too large and consuming all available disk space.

## ✨ Features

- Rotates log files from other containers
- Configurable rotation interval (hourly, daily, weekly, monthly, yearly)
- Configurable size-based rotation
- Configurable number of backup copies to keep
- Timezone support
- Automatic compression of rotated logs

## 🚀 Quick Start

```yaml
version: '3.8'

services:
  # Example service that generates logs
  app:
    image: your-app-image
    volumes:
      - logs:/logs

  # Logrotate service
  logrotate:
    image: samuelrunggaldier/logrotate:latest
    volumes:
      - logs:/logs
    environment:
      TZ: "Europe/Berlin"
      LOGS_PATH: "/logs/*.log"
      TRIGGER_INTERVAL: daily
      MAX_SIZE: 100M
      MAX_AGE: 30
      MAX_BACKUPS: 30
      DELAYCOMPRESS: "true"

volumes:
  logs:
    driver: local
```

### Run on Docker Desktop

Run locally with Docker Desktop using Docker Compose:

```bash
docker compose up -d
docker compose logs -f logrotate
```

Notes:

- The sample uses a named volume `logs` that works out-of-the-box on Docker Desktop.
- To use a bind mount instead, replace `logs:/logs` with `./logs:/logs` and ensure the folder is in a file-shared location (Docker Desktop Settings → Resources → File sharing).

## ⚙️ Environment Variables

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

Values are validated at startup; the container stops with an error message if a value is not allowed.

## 🔒 Security

The container runs as root to be able to read and truncate the logs of other containers. It works with a read-only root filesystem (mount a tmpfs at `/run/logrotate`) and with all capabilities dropped except `CHOWN`, `DAC_OVERRIDE`, `FOWNER`, `SETGID` and `SETUID`. See the [hardening section](https://github.com/samuelru/logrotate/blob/main/README.md#hardening) of the full documentation for a complete example and for the `su` directive.

## 🔗 Links

- [GitHub Repository](https://github.com/samuelru/logrotate)
- [Full Documentation](https://github.com/samuelru/logrotate/blob/main/README.md)
- [Changelog](https://github.com/samuelru/logrotate/blob/main/CHANGELOG.md)

## 📄 License

This project is licensed under the MIT License.