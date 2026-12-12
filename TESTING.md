# Testing the Docker Logrotate Service

## Automated Smoke Test

The smoke test needs a running Docker daemon and Bash (on Windows, use Git Bash or WSL). It takes a little over a minute, because it waits for cron to start a job.

```bash
docker build -t logrotate:test .
bash tests/smoke.sh logrotate:test
```

It checks that:

- invalid or malicious environment variables are rejected, for example a line break in `MAX_BACKUPS` that would add a `postrotate` script to the configuration
- logs are rotated in a hardened container (read-only root filesystem, minimal capabilities), and rotated files keep their owner and mode
- starting or restarting the container does not rotate logs below `MAX_SIZE`
- `MAX_BACKUPS` and compression work
- `docker stop` ends the container immediately
- the `su` directive works with the numeric UID and GID of the log owner
- cron starts jobs with the recommended capabilities

The test creates containers and volumes whose names start with `lr-smoke-` and removes them when it ends. The GitHub Actions workflow runs the same test before an image is published.

## Manual Testing

### Testing Steps

1. **Build the Docker image**:
   ```bash
   docker build -t samuelrunggaldier/logrotate:1.0 .
   ```

2. **Create test log files**:
   Create a directory for logs and add some sample log files:
   ```bash
   mkdir -p test-logs
   echo "Test log entry 1" > test-logs/test.log
   echo "Test log entry 2" >> test-logs/test.log
   ```

3. **Run the container with test configuration**:
   ```bash
   docker run -d \
     --name logrotate-test \
     -v $(pwd)/test-logs:/logs \
     -e TRIGGER_INTERVAL=daily \
     -e MAX_SIZE=1k \
     -e MAX_BACKUPS=5 \
     samuelrunggaldier/logrotate:1.0
   ```

4. **Check container logs**:
   ```bash
   docker logs logrotate-test
   ```
   You should see output indicating that the logrotate configuration was generated and the cron job was set up.

5. **Generate more log data**:
   ```bash
   for i in {1..1000}; do echo "Log entry $i" >> test-logs/test.log; done
   ```

6. **Check if rotation occurred**:
   Size-based rotation is checked every 15 minutes. To rotate right away, run logrotate by hand:
   ```bash
   docker exec logrotate-test /usr/sbin/logrotate -s /run/logrotate/logrotate.status /run/logrotate/logrotate.conf
   ls -la test-logs/
   ```
   You should see a rotated log file (e.g., test.log-20250725-120000). It is compressed at the next rotation, unless `DELAYCOMPRESS` is `false`.

7. **Test in a Docker Swarm environment**:
   ```bash
   # Initialize swarm if not already done
   docker swarm init

   # Deploy the stack
   docker stack deploy -c docker-compose.yml logrotate-test

   # Check services
   docker service ls
   docker service logs logrotate-test_logrotate
   ```

### Verification Checklist

- [ ] Docker image builds successfully
- [ ] Container starts without errors
- [ ] Logrotate configuration is generated correctly
- [ ] Cron job is set up correctly
- [ ] Log files are rotated according to the configuration
- [ ] Rotated logs are compressed
- [ ] Old rotated logs are deleted according to MAX_BACKUPS
- [ ] Service works correctly in Docker Swarm

### Potential Issues to Watch For

1. **Permission issues**: Ensure the container has proper permissions to access and modify log files. With a bind mount, logrotate may report `parent directory has insecure permissions`; see the `su` directive in the README.
2. **Cron not running**: Check if cron daemon is running properly inside the container.
3. **Logrotate configuration errors**: Verify the generated logrotate configuration is valid.
4. **Volume mounting issues**: Ensure volumes are mounted correctly.

### Performance Considerations

- Monitor the container's resource usage (CPU, memory) during log rotation operations
- For very large log files, consider adjusting the container's resource limits
- If rotating many log files, consider increasing the rotation interval or using size-based rotation