---
type: Troubleshooting
title: zram Reconfiguration Gotchas
description: Why live zram reconfiguration fails on Fedora (systemd re-creates the device, reset returns EBUSY), the reliable config-plus-reboot path, and swapoff safety.
tags: [zram, systemd, zram-generator, troubleshooting, fedora, swapoff]
timestamp: 2026-12-08T16:15:00-05:00
---

# zram Reconfiguration Gotchas

## Live reconfiguration does not stick

| Attempt | Result |
|---------|--------|
| `swapoff /dev/zram0` → `zramctl --reset /dev/zram0` | `failed to reset: Device or resource busy`. Swap was already back on with the default settings. |
| `systemctl stop systemd-zram-setup@zram0.service` → `zramctl /dev/zram0 --algorithm zstd --size 31G` | `failed to reset: Device or resource busy`. `systemd-zram-setup@zram0.service` and `dev-zram0.swap` were `active` again seconds later with 8 G lzo-rle. |

zram on Fedora is owned by `zram-generator` and systemd. Device events
from the reset attempts appear to re-trigger setup with the configured
(default) values. The exact trigger was not proven. The behavior was
reproduced three times.

**Reliable path:** write `/etc/systemd/zram-generator.conf` and reboot.
This tests exactly the configuration that would be kept, and reverting
it is a single file delete.

```bash
sudo tee /etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
EOF
# reboot, then verify:
zramctl          # expect: zstd, ~ram/2
```

## swapoff safety

- `swapoff` pulls every swapped page back into RAM. It fails or triggers OOM kills if `MemAvailable` < swap used.
- Stop large consumers first (e.g. `crc stop`), then `swapoff`.
- Draining ~3.8 GiB of zram takes up to ~1 minute.

## Related operational gotchas

| Gotcha | Detail |
|--------|--------|
| `/tmp` is tmpfs on Fedora | Logs written there vanish at reboot. Keep test logs under a home subdirectory. |
| `dmesg` restricted | Use `journalctl -k`. |
| `pkill -f <pattern>` inside `bash -c` | Kills the invoking shell when its own command line contains the pattern. Use `pkill -f '[m]ypattern'` and keep the literal name out of the rest of the command line. |
| `systemd-oomd` kill log | `journalctl -u systemd-oomd \| grep -i killed`. Grepping `kill` alone matches "Killer" in the unit description. |

## Related

- [zram swap fundamentals](./zram-swap-fundamentals.md)
- [Sizing zram for VM hosts](./zram-sizing-for-vm-hosts.md)
