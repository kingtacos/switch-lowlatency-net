# switch-lowlatency-net

Low-latency, high-throughput **Atmosphère ExeFS IPS patches** and Wi-Fi tuning for **Nintendo Switch Horizon OS `22.1.0`**, built for high-bitrate local game streaming (such as [Artemis-444](https://github.com/kingtacos/Artemis-444) and Moonlight-Switch).

> [!IMPORTANT]
> **Disclaimer — Presented AS IS:**
> Tested only on a single setup (Nintendo Switch Mariko LCD on HOS `22.1.0` + Atmosphère, 5 GHz 80 MHz 802.11ac LAN, wired Windows 11 PC host). Provided **AS IS** with no warranty or guarantees for other hardware revisions, routers, or firmware versions.
>
> **Firmware Pinning:** ExeFS IPS patches are strictly tied to the exact HOS `22.1.0` `bsdsockets` and `wlan` Build IDs. Atmosphère automatically ignores IPS files whose Build ID does not match your installed firmware, so they will simply stop applying (rather than crash) after a HOS update until ported.

---

## What's Included

### 1. `bsd_lowlatency` (`bsdsockets` Build ID `82E8F5E56B40BA17D4373EAEA0A85303126661A2`)
- **Raises FreeBSD `net.isr.defaultqlimit` from `256 → 1024`** (`VA 0x17878c`) — eliminates the kernel NetISR queue overflow that causes severe UDP packet-drop storms above ~35–45 Mbps.
- **Packed-batch UDP `recv` IPC fast path** (`src/batch_recv.s`, `232`-byte AArch64 code cave at `VA 0x11c400`) — allows opt-in clients to pass flag `0x40000000` (`SWITCH_BSD_BATCH_FLAG`) to `recv()` and receive multiple UDP datagrams (each prefixed with a little-endian `uint16_t` length) in a single HOS IPC call, cutting per-packet syscall/IPC overhead at 100–200 Mbps.
  - All normal Switch games and homebrew (`bit 30 == 0`) execute a 2-instruction fast path straight into stock `sys_recvfrom`.
  - See [`examples/moonlight-common-c-switch-batch-recv.patch`](examples/moonlight-common-c-switch-batch-recv.patch) for a reference client probe and unpacker.

### 2. `wlan_lowlatency` (`wlan` Build ID `CB93DC8123432C1C14269C6817B2F29CE4008525`)
- **Disables Wi-Fi power-save while awake (`PM_FAST → PM_OFF`)** (`VA 0xfc864`: `mov w1, #2 → mov w1, #0`; `VA 0x131b84`: rodata `2 → 0`) — eliminates 10–100 ms Wi-Fi beacon-sleep latency spikes.
- **Preserves BCM4356 LDPC FEC (`ldpc_cap`)** (`VA 0x6d1fc` & `VA 0x6d9b8`: skips both `p2pwl_iovar_setint_bss("ldpc_cap", 0)` calls via `mov w0, wzr`) — stops HOS from explicitly disabling LDPC on the Broadcom radio during interface bring-up.

### 3. 80 MHz 802.11ac PHY Unlock (`atmosphere/config/system_settings.ini.example`)
```ini
[wlan_config]
force_enable_80mhz_support = u8!0x1
```
Unlocks 80 MHz channel width (`866.7 Mbps` PHY) on non-OLED Switch units.

---

## Installation (HOS `22.1.0` + Atmosphère)

1. Download the release zip from [Releases](../../releases) (or clone this repo).
2. Copy the ExeFS patch folders to your Switch SD card:
   - `atmosphere/exefs_patches/bsd_lowlatency/82E8F5E56B40BA17D4373EAEA0A85303126661A2.ips`
   - `atmosphere/exefs_patches/wlan_lowlatency/CB93DC8123432C1C14269C6817B2F29CE4008525.ips`
3. *(Optional, for non-OLED Switches)* Merge `atmosphere/config/system_settings.ini.example` into `/atmosphere/config/system_settings.ini` on your SD card.
4. On the Switch, go to **System Settings → Internet → Internet Settings → `<your 5 GHz Wi-Fi>` → Change Settings → MTU** and set **`1500`** (default is `1400`).
5. **Reboot** into Atmosphère for the ExeFS patches and `system_settings.ini` to take effect.

### Rollback
Delete `/atmosphere/exefs_patches/bsd_lowlatency` and `/atmosphere/exefs_patches/wlan_lowlatency` from your SD card (and revert `system_settings.ini` / MTU if desired), then reboot.

---

## Verified Checksums (HOS `22.1.0`)

| File | Size | SHA-256 |
|---|---:|---|
| `atmosphere/exefs_patches/bsd_lowlatency/82E8F5E56B40BA17D4373EAEA0A85303126661A2.ips` | 291 B | `73e51a05e55c08efc959c34fdf045f5fa056ed9e26c34bb66db00ff92b045759` |
| `atmosphere/exefs_patches/wlan_lowlatency/CB93DC8123432C1C14269C6817B2F29CE4008525.ips` | 49 B | `749187980c8ee107f1d5ec79b88b60db62de6fbab010e176b29d4317f1df94f2` |

---

## Measured Benchmarks

Measured on a wired 1 Gbps Windows 11 PC → 5 GHz 80 MHz 802.11ac router → Nintendo Switch (Mariko LCD, HOS `22.1.0`, `MTU 1500`):

| Metric | Stock HOS `22.1.0` | With `switch-lowlatency-net` + 80 MHz + MTU 1500 |
|---|---:|---:|
| **LAN Ping RTT (avg)** | `5 ms` (`3–10 ms` jitter) | **`2 ms`** (`1–2 ms` steady on 12/15 packets) |
| **MTU 1500 DF Ping (1400 B)** | — | **`10/10` (`0%` loss, no fragmentation)** |
| **FTP PC → Switch (20 MiB)** | — | **`9.34 MB/s` (~`74.7 Mbps`)** *(SD-write-limited)* |
| **FTP Switch → PC (20 MiB)** | — | **`13.63 MB/s` (~`109.0 Mbps`)** *(SD-read + TCP)* |
| **Sustained UDP Streaming** *(w/ `512 KB` `bsd:u` RX buf)* | `~35–45 Mbps` | **`140–200 Mbps`** (`0` drops / `0` skips / `0` underruns) |
| **Live 36s `180 Mbps` Stream (`Artemis-444` `pacing.csv`)** | — | **`0` network drops · `0` hitches (`>22 ms`) · `0` skips** |

- **A/B verification on `net.isr.defaultqlimit`:** Removing `bsd_lowlatency` caused **90%+ UDP packet drop storms even at `41 Mbps`** during high-bitrate bursts.

---

## Batch-Recv Client ABI (`SWITCH_BSD_BATCH_FLAG`)

Clients can detect and use the `bsdsockets` packed-batch fast path safely at runtime:
1. **Probe:** Call `recv(sock, smallBuf, 16, 0x40000000 | MSG_DONTWAIT)`.
   - On patched `bsdsockets`, buffers `< 2048` bytes immediately return `-1` with `errno == EINVAL`.
   - On stock `bsdsockets`, bit 30 is ignored/unhandled differently so clients cleanly fall back to normal `recv()`.
2. **Receive:** Allocate a `>= 2048`-byte buffer (e.g. `32 KB` or `64 KB`) and call `recv(sock, buf, bufLen, 0x40000000)`.
   - Packet 0 uses the caller's normal flags (blocking with `SO_RCVTIMEO`); packets `1..N` drain non-blocking (`MSG_DONTWAIT`) until the queue empties or `< 2048` bytes remain.
   - Output format is a sequence of `[uint16_t len_le][payload bytes...]` records; return value is total packed bytes written.

---

## License

MIT — see [`LICENSE`](LICENSE). No Nintendo binaries are distributed in this repository.
