# Security Policy

## Supported Versions

Security fixes are released for the most recent version only (currently 2.x). The `latest` tag is rebuilt every month to pick up updates of the Alpine base image and its packages; version tags such as `2.0.0` are built once and do not receive these updates.

## Reporting a Vulnerability

Please do not open a public issue for a security problem.

Report it privately through GitHub: open the [Security tab](https://github.com/samuelru/logrotate/security) of this repository and choose **Report a vulnerability**. Include the image tag or commit you used, your configuration (environment variables, volume mounts) and the steps to reproduce the problem.

## Security Model

- The container runs logrotate as root, because it has to read and truncate log files that belong to the users of other containers. It needs no network access and only a few capabilities; see [Hardening](README.md#hardening) for the recommended options.
- Environment variables are checked against strict allow-lists before they are written to the logrotate configuration. Whoever can set the environment of the container still decides which files are rotated and deleted, so treat that as privileged access.
- Every container that can write to the log volume can create files there that logrotate will process. If the logs are written by a non-root user, set `SU_USER` and `SU_GROUP` to that user, so that logrotate does not act on the volume as root.
