# CRC Host Memory & zram

Host-side memory management for running a large CRC (OpenShift Local) VM alongside desktop apps on Fedora: zram fundamentals and Fedora's 8 GiB default cap, why visible RAM is below installed RAM, how the CRC VM consumes host memory (no balloon, shmem-backed, swap invisible per process), a sizing rule with measured 8 G lzo-rle vs 31 G zstd results, the null result for swappiness 60 vs 100 plus the tuned Performance swappiness=10 trap, live-reconfiguration gotchas, and an A/B test method for memory settings.

* [zram Swap Fundamentals](zram-swap-fundamentals.md) - What swap and zram are, which pages they hold, how zram consumes RAM (on demand plus a fixed table), Fedora defaults, and lzo-rle vs zstd.
* [Visible vs Installed RAM](visible-vs-installed-ram.md) - Why a 64 GB x86 laptop shows ~62 GiB MemTotal — firmware carve-outs before boot plus kernel reservations at boot — and how to account for it.
* [CRC VM Memory Behavior on the Host](crc-vm-memory-behavior.md) - How a CRC libvirt VM consumes host memory — no balloon, shmem-backed guest RAM, step-wise growth to the full allocation, swap invisible in per-process VmSwap.
* [Sizing zram for VM Hosts](zram-sizing-for-vm-hosts.md) - Sizing rule for zram when a large VM shares a laptop with desktop apps — overflow estimate, 1.5× rule, ram/2 cap, growth limits — with measured before/after results.
* [Swappiness and tuned Profiles](swappiness-and-tuned.md) - What vm.swappiness controls, the measured null result (60 vs 100), and how tuned's Performance profile silently sets swappiness=10 unless /etc/sysctl.d overrides it.
* [zram Reconfiguration Gotchas](zram-reconfig-gotchas.md) - Why live zram reconfiguration fails on Fedora (systemd re-creates the device, reset returns EBUSY), the reliable config-plus-reboot path, and swapoff safety.
* [Memory A/B Test Method](memory-ab-test-method.md) - How to compare host memory settings with real workloads — logger fields, settled windows, per-minute rates, and decision criteria fixed before looking at data.
