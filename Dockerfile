FROM alpine:3

LABEL maintainer="SamuelRu"
LABEL description="Docker image for rotating log files from other containers"
LABEL license="MIT"
LABEL copyright="Copyright (c) 2025 Samuel Runggaldier"
LABEL source="https://github.com/samuelru/logrotate"

# Bring the base packages up to date and install the required packages.
# The shell, crond and gzip are provided by BusyBox, which is part of Alpine.
RUN apk upgrade --no-cache && \
    apk add --no-cache \
    logrotate \
    tzdata

# Create directories for logs and for the generated configuration
RUN mkdir -p /logs /run/logrotate

# Copy entrypoint script
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

# Set environment variables with default values
ENV LOGS_PATH="/logs/*.log" \
    TRIGGER_INTERVAL="daily" \
    MAX_SIZE="NONE" \
    MAX_AGE="365" \
    MAX_BACKUPS="365" \
    TZ="UTC" \
    DELAYCOMPRESS="true"

# Set volume for logs
VOLUME /logs

# Set entrypoint
ENTRYPOINT ["/entrypoint.sh"]

# Default command
CMD ["run"]
