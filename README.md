# Linux Log Rotation

A hands-on project covering log rotation on Linux three ways:

1. **`logrotate`** — the standard tool almost every distro ships with, driven by config files.
2. **A custom bash script** (`scripts/rotate_logs.sh`) — a from-scratch reimplementation, useful on minimal systems without `logrotate` or as a reference for how rotation actually works.
3. **A runnable Docker demo** that generates logs continuously and rotates them live, so you can watch the whole thing happen instead of just reading about it.

## Why log rotation matters

Left unmanaged, application and system logs grow without bound and will eventually fill a disk — which on most Linux systems takes down far more than logging (databases refuse writes, processes can't fork, etc.). Log rotation solves this by periodically:

- **Renaming/archiving** the current log file so the application starts writing a fresh one
- **Compressing** older archives to save space
- **Deleting** archives past a retention window
- **Signaling the application** to reopen its log file handle, since renaming a file doesn't stop a process from writing to the old (now unlinked) inode

## Project layout

```
linux-log-rotation/
├── app/
│   └── generate_logs.sh          # demo app: writes fake log lines continuously
├── scripts/
│   └── rotate_logs.sh            # standalone bash log rotator (no dependencies)
├── logrotate/
│   ├── myapp.logrotate.conf      # production-style logrotate config for the demo app
│   └── nginx-example.logrotate.conf  # real-world reference (nginx's stock config)
├── systemd/
│   ├── logrotate-myapp.service   # runs rotate_logs.sh once
│   ├── logrotate-myapp.timer     # schedules the service hourly
│   └── crontab-example.txt       # cron alternative to the systemd timer
└── docker/
    ├── Dockerfile
    ├── docker-compose.yml
    ├── entrypoint.sh
    └── demo-myapp.logrotate.conf # scaled-down config so the demo rotates in seconds
```

## Option 1: `logrotate` (recommended for real systems)

`logrotate` is configured via files in `/etc/logrotate.d/`, one per service/log group, and is normally invoked once a day by cron (`/etc/cron.daily/logrotate`) or `logrotate.timer` on systemd distros — you don't need to schedule it yourself.

Install the example config:

```bash
sudo cp logrotate/myapp.logrotate.conf /etc/logrotate.d/myapp
```

Key directives explained (see the file for full comments):

| Directive | Meaning |
|---|---|
| `daily` / `size 10M` | rotate once a day, or immediately if the file exceeds 10M |
| `rotate 14` | keep 14 old copies |
| `compress` / `delaycompress` | gzip old copies, but leave the most recent one uncompressed so a process still flushing buffered writes doesn't write into a `.gz` |
| `missingok` / `notifempty` | don't error on a missing file; don't rotate an empty one |
| `create 0640 myapp myapp` | recreate the log file with these permissions after rotation |
| `postrotate` / `endscript` | shell commands run after rotation — typically signal the app to reopen its log file |

Test without waiting for the daily cron run:

```bash
sudo logrotate --debug /etc/logrotate.d/myapp   # dry run, shows what would happen
sudo logrotate --force /etc/logrotate.d/myapp   # force a real rotation now
```

`logrotate/nginx-example.logrotate.conf` shows the same pattern against a real service (nginx reopens logs on `SIGUSR1`).

## Option 2: `scripts/rotate_logs.sh` (dependency-free)

A standalone implementation of the same shift-and-compress scheme (`app.log` → `app.log.1` → `app.log.2.gz` → ... → deleted), for boxes without `logrotate`, containers, or as a teaching reference.

```bash
chmod +x scripts/rotate_logs.sh

./scripts/rotate_logs.sh \
  -f /var/log/myapp/app.log \
  -s 10M \
  -n 14 \
  -c \
  -p "systemctl reload myapp"
```

Options:

| Flag | Meaning |
|---|---|
| `-f FILE` | log file to rotate (required) |
| `-s SIZE` | only rotate if the file is at least this big (`10M`, `500K`, `1G`, or a plain byte count) — omit to always rotate |
| `-n COUNT` | number of rotated copies to keep (default 7) |
| `-c` | gzip rotated copies (newest rotation is left uncompressed, like `delaycompress`) |
| `-p CMD` | command to run after rotation (reload/signal the app) |

It uses `flock` so two overlapping cron/timer runs can't race each other, and preserves the log file's permissions/ownership across rotation.

Schedule it with cron (`systemd/crontab-example.txt`) or a systemd timer (`systemd/logrotate-myapp.service` + `.timer`):

```bash
sudo cp systemd/logrotate-myapp.service systemd/logrotate-myapp.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now logrotate-myapp.timer
systemctl list-timers logrotate-myapp.timer   # confirm it's scheduled
```

## Option 3: Docker demo (see it happen)

The demo container runs `app/generate_logs.sh` in the background (continuously appending log lines) alongside a loop that rotates the log every 5 seconds using either real `logrotate` or the custom script, against a scaled-down 20K threshold so you see rotation within seconds instead of waiting for a 10M file.

```bash
cd docker
docker compose up --build
```

Watch the output — you'll see `app.log` grow, then get rotated to a timestamped copy (e.g. `app.log-20260720-023449`), with older rotations compressed to `.gz` (`delaycompress` leaves the newest rotation uncompressed) and copies past the retention count deleted. In `MODE=custom` (below) the naming is `app.log.1`, `app.log.2.gz`, etc. instead, matching `scripts/rotate_logs.sh`'s scheme.

Switch to the custom script instead of `logrotate`:

```bash
MODE=custom docker compose up --build
```

Inspect the rotated files directly:

```bash
docker compose exec log-rotation-demo sh -c "ls -la /var/log/myapp"
```

Stop with `Ctrl+C`, then `docker compose down -v` to remove the demo volume.

## Proof of work

All three paths were run for real in a GitHub Codespace, not just read for syntax. That pass caught two real bugs (inline comments breaking `logrotate`'s parser, and `MODE=custom` being silently ignored) — both fixed and re-verified live. Session output below.

**`logrotate` path — bug found, fixed, and a real rotation verified end-to-end:**

![logrotate config bug found and fixed, then a real 11M log file rotated with correct permissions and dateext naming](screenshots/logrotate-bug-and-fix.png)

**Docker demo — live rotation, plus the `MODE=custom` bug found and fixed:**

![Docker demo rotating a live-growing log file, then MODE=custom found broken and fixed](screenshots/docker-demo-live-and-mode-fix.png)

**Dependency-free bash script — multi-generation rotation and compression verified:**

![rotate_logs.sh correctly rotating, skipping below-threshold files, and compressing older generations](screenshots/rotate-script-verified.png)

## Choosing between `logrotate` and the custom script

- **Use `logrotate`** for anything running on a normal Linux server/VM — it's battle-tested, handles edge cases (locking, state tracking across reboots, `dateext`) you'd otherwise have to reinvent, and is already scheduled by the OS.
- **Use the custom script** in minimal containers/images that don't want to install `logrotate` and `cron`, or when you need rotation logic embedded directly in an app's own supervisor/init process.

## License

Copyright (c) 2026 Dinesh Ravichandiran. All rights reserved.

This code is made available for viewing on GitHub only. No permission is
granted to use, copy, modify, or distribute it without express written
consent from the copyright holder.
