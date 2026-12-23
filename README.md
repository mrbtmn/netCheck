# NetCheck

**English** | [فارسی](README.fa.md)

A single-file internet connection monitor for Windows. It checks your connection about every 5 seconds, shows a live dashboard in the console and saves every check to a CSV file.

## Preview

![NetCheck dashboard](images/dashboard.png)

*Sample dashboard with example data.*

## Features

- Online/offline status over IPv4, with IPv6 as a fallback
- Latency in milliseconds
- Active network adapter, local IPv4/IPv6 and public IPv4/IPv6
- City and country estimated from your public IP
- CSV logging with automatic archiving and cleanup
- No installation and no administrator rights needed

## Requirements

- Windows 10 or 11
- Windows PowerShell 5.1 (included with Windows)

## Usage

1. Download `netCheck.bat` from this repository.
2. Put it in a folder you can write to, because the logs are saved next to it.
3. Double-click it. Press `Ctrl+C` to stop.

Windows may warn you about a downloaded script. Read the code first, then choose whether to run it.

## Status values

| Status | Meaning |
|---|---|
| `ONLINE-V4` | `1.1.1.1` answers ping |
| `ONLINE-V6` | IPv4 ping failed, but IPv6 ping works |
| `OFFLINE` | Neither answers. Networks that block ping also show this |

Latency is green up to 60 ms, yellow up to 150 ms and red above that.

## Settings

Edit these lines at the top of `netCheck.bat`:

| Setting | Default | Description |
|---|---|---|
| `MAX_ROWS` | `500` | Archive the log when it has more rows (`0` disables) |
| `MAX_BYTES` | `1048576` | Archive the log when it is larger, in bytes (`0` disables) |
| `PRUNE_MODE` | `BOTH` | Delete old archives by `AGE`, `COUNT`, `BOTH` or `OFF` |
| `MAX_AGE_DAYS` | `30` | Delete archives older than this |
| `KEEP_ARCHIVES` | `10` | Number of newest archives to keep |

## Log file

`netcheck_log.csv` has these columns:

`Timestamp, Check, Status, Adapter, Latency_ms, Local_IPv4, Local_IPv6, Public_IPv4, Public_IPv6, Location`

## Privacy

- The script pings Cloudflare (`1.1.1.1` or `2606:4700:4700::1111`).
- It asks [ipify](https://www.ipify.org) for your public IP on every check.
- It sends your public IP to [ipwho.is](https://ipwhois.io) to find the location, when the IP changes.
- Logs contain your IP addresses and location. Do not share or upload them without removing these.

## What it changes on your PC

- If the value is missing, it sets `VirtualTerminalLevel` under `HKCU\Console` to enable colors.
- It creates `netcheck_probe.ps1` and `netcheck_location.txt` in your temp folder.

## Limitations

The location is approximate. With a VPN, it normally shows the VPN server's location.
