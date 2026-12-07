# OBD2ConnectionManager — Polling Architecture

## Background

The apps communicate with a custom MCU (battery management controller) via an ELM327 Bluetooth LE adapter.
The ELM327 bridges BLE to a CAN bus using the UDS (ISO 14229) protocol — specifically service 0x22
(Read Data By Identifier) for custom PIDs in the `DD xx` range, plus standard OBD2 mode 0x01 for MCU run time.

---

## Constraint: No Pipelining on ELM327

The ELM327 is a single-threaded serial adapter. It processes **one command at a time**:

1. Host sends a command (e.g., `22 DD 90`)
2. ELM327 queries the CAN bus and waits for the ECU response
3. ELM327 returns the response (terminated with `>`) over BLE
4. Only then is it ready for the next command

Sending a second command before the `>` prompt arrives **interrupts** the in-progress bus search.
The adapter responds with `STOPPED`. The manager therefore never has more than one request outstanding.

**Conclusion: batching or pipelining of requests is not possible with the ELM327.** Throughput is
bounded by round-trip time, about 300 ms in real-world use over BLE. The way to get more data per
second is to put more values in each reply, which is what the combo PID DD 90 does.

---

## Architecture: Event-Driven, Response-Chained

There is no polling timer. Each reply triggers the next request:

```
┌─────────────────────────────────────────────────┐
│  Reply received (or watchdog timeout)           │
│    ↓                                            │
│  Parse reply → clear response gate              │
│    ↓                                            │
│  sendNextPollingCommand(): pick next request    │
│    ↓                                            │
│  Send; set gate; arm 2 s watchdog               │
│    ↓                                            │
│  BLE + CAN round-trip (~300 ms)                 │
│    ↓                                            │
│  Reply received → repeat                        │
└─────────────────────────────────────────────────┘
```

`sendNextPollingCommand()` is called from:

- `peripheral(_:didUpdateValueFor:)` after a reply is parsed
- ELM327 error and `STOPPED` replies (so a `NO DATA` doesn't stall the chain)
- the 2 s watchdog, to recover from a dropped reply
- `startAutomaticPolling()`, to send the first request

**Response gate.** `sendCommand` sets `waitingForResponse` and a 1.5 s safety timeout. Any reply
clears it. `sendNextPollingCommand()` does nothing while the gate is set.

**Run time** is read once in the handshake and then driven by a local 1-second timer. It is not polled.

---

## Two Polling Modes

The mode is chosen on every tick from the firmware version read in the handshake.
`MCUConstants.minimumFirmware*` (currently V1.3.8) is both the "update recommended" warning
threshold and the first version with DD 90.

### Combo mode (firmware at or above the minimum)

```
tick 0 … 98   →  DD 90   (voltage, current, cell min, cell max, status word)
tick 99       →  x-slow item, rotating: DD 85 (SOC) / DD 8E (kWh) / DD 8C (temperature)
tick 100 …    →  repeat
```

| Value | Refresh (at ~300 ms/tick) |
|-------|---------------------------|
| Pack voltage, pack current | about every 300 ms (~3.3 Hz) |
| Cell min, cell max, status/alerts | about every 300 ms |
| SOC, kWh, temperature | about every 90 s each (one slot every ~30 s) |

All five fast values in one reply come from the same measurement instant, so power (V × I) never
mixes readings taken a tick apart. A combo reply updates the same properties the individual PIDs do
(`rawPackVoltage`, `rawPackCurrent`, `rawCellMin/Max`, the alert flags).

### Individual-PID mode (older firmware; best effort)

A 3-slot cycle:

```
slot 0: DD 84 (current)
slot 1: DD 83 (voltage)
slot 2: slow queue [DD 81 status, DD 86 cell min, DD 87 cell max], rotating,
        with an x-slow item [DD 85, DD 8E, DD 8C] every 67th slow slot
```

At ~300 ms per request, voltage and current refresh about every 900 ms, and cell values and status
about every 2.7 s.

### Choosing the mode

| Property | Meaning |
|----------|---------|
| `supportsComboPolling` | firmware version is at or above `minimumFirmware` (false until the version reply arrives) |
| `legacyPollingOverride` | set to force individual-PID polling on newer firmware, for comparison |
| `multiFrameFallbackActive` | set when the adapter returned incomplete DD 90 replies several times in a row (see below); cleared on disconnect |
| `usesComboPolling` | `supportsComboPolling && !legacyPollingOverride && !multiFrameFallbackActive` |

---

## Handshake

| Step | Command | Purpose |
|------|---------|---------|
| 1 | `AT Z` | Reset adapter |
| 2 | `AT E0` | Echo off |
| 3 | `AT H0` | Headers off |
| 4 | `AT ST FF` | Maximum bus timeout |
| 5 | `AT SP 6` | ISO 15765-4 CAN, 11-bit, 500 kbit/s |
| 6 | `AT SH 7DF` | Functional (broadcast) request address |
| 7 | `22 DD 80` | Firmware version (decides the polling mode) |
| 8–9 | `22 DD 8A`, `22 DD 8B` | High / low voltage cutoffs |
| 10 | `22 DD 8D` | Pack capacity |
| 11 | `22 DD 85` | SOC (so it has a value before its first x-slow slot) |
| 12 | `22 DD 8E` | Current energy |
| 13 | `01 1F` | Run time (seeds the local timer) |
| 14 | `22 DD 8C` | Temperature |
| 15 | — | Start automatic polling |

`AT H0` is used for all firmware. Single-frame replies still parse because the parser searches for
`62DDxx` wherever it appears in the reply.

---

## Multi-Frame Replies (DD 90)

DD 90 returns 13 bytes, which does not fit in one CAN frame, so the reply is a First Frame plus one
Consecutive Frame (ISO 15765-2):

```
7DF  03 22 DD 90                    request
7E8  10 0D 62 DD 90 d0 d1 d2        First Frame (6 payload bytes)
7E0  30 0F 02                       Flow Control from the ELM327 (default; sent automatically)
7E8  21 d3 d4 d5 d6 d7 d8 d9        Consecutive Frame (7 payload bytes)
```

- The ELM327 sends the Flow Control itself, to `0x7E0` (`0x7E8 − 8`). The MCU's CAN receive filter
  must accept `0x7E0` as well as `0x7DF`.
- With `AT H0` the adapter strips the CAN IDs and PCI bytes and prints a byte count and numbered lines:

  ```
  00D
  0: 62 DD 90 E1 01 00
  1: 00 43 68 86 68 00 00
  >
  ```

- After removing whitespace a good reply is exactly `00D0:62DD90<3 data bytes>1:<7 data bytes>`, optionally
  followed by extra `n:` lines. The parser matches that shape strictly and reads the 10 data bytes as five
  little-endian 16-bit values. Anything else is ignored: no value or alert changes.
- A truncated reply (First Frame only, no `1:` line) is the adapter-fallback case described below. The gate
  still clears and polling continues.

### Adapter fallback

Some ELM327 adapters (seen on the bench with a second adapter, same MCU, firmware and app) never send the
Flow Control frame. The MCU sends its First Frame, waits for Flow Control, and no Consecutive Frame follows:
the reply is truncated, each request waits out the adapter's ~1 s timeout, and the pack and cell values never
update. Single-frame requests work fine on such an adapter, so the connection looks healthy.

The parser counts consecutive truncated DD 90 replies. After `MCUConstants.comboFailureLimit` (3), it sets
`multiFrameFallbackActive`, which makes `usesComboPolling` false, so polling continues with the individual PIDs.
A complete reply resets the count. The flag clears on disconnect, so reconnecting (for example after
unplugging the adapter) retries combo polling. The apps show a one-time alert (EVDisplay) or an orange note
(Panlong).

Only truncated replies count; malformed replies (below) do not. Adapter errors such as `NO DATA` are not counted, and incomplete replies caused
by a real bus interruption can also trigger the fallback until the next connection.

Byte layout, scaling and the full frame exchange are in `ComboPID-DD90-Specification.md`.

---

## Stray Frames and Adapter Differences

Bench captures (SavvyCAN, 500 kbit/s) of the same MCU and firmware with two adapters:

| | Panlong BL-B04 | ELM327 mini clone |
|---|---|---|
| Flow Control | `30 00 00`, 0.3 ms after the First Frame | `30 0F 02`, about 10 ms after the First Frame |
| Request interval | about 90 ms | about 150 ms |
| Normal exchanges (`REQ, FF, FC, CF`) | 1,238 of 1,238 | about 94–96% |
| `FF, FC, CF, FC, CF` or `FF, FC, FC, CF, CF` | none | about 4–6% |
| `FF` with no Flow Control (reported as `NO DATA`) | none | about 0.2% |

On the clone the adapter sometimes sends a second Flow Control, and the MCU answers it with an identical second
Consecutive Frame (the MCU does not ignore a Flow Control when no transfer is in progress). The adapter then
prints a garbled reply, for example `00D0:62DD90E101BD00D1:62DD90E101BD2:29`. An earlier, looser parse read such
replies through the garbage and produced false alerts and wrong values (a status word of `0x1D10` showed
Thermistor Census, HVC, LVC and Low Temperature alerts). The strict match above rejects them, so those exchanges
are skipped instead; DEBUG builds print `[combo] malformed reply ignored (DD 90 reply #N): ...`, where `N`
counts DD 90 replies since launch and matches the Nth DD 90 request in a bus capture.

Pinning the Flow Control (`AT FC SH 7E0`, `AT FC SD 30 00 00`, `AT FC SM 1`) was tried on the clone: the pin took
effect (every Flow Control became `30 00 00`) but the extra frames remained (3.7% against 5.8%, which may be run
to run variation) and the timing did not change, so it is not part of the handshake.

## Developer Tools in the Manager

- **Burst test** (`startBurstTest()`) — rapid-fire DD 84 requests for 60 s to measure raw round-trip throughput.
- **Polling cadence metrics** (`startPollingMetricsTest(duration:)`) — counts dispatches per lane over a window. In combo mode each DD 90 counts toward both the current and voltage counters.
- **`pinFlowControl()`** — bench aid that pins the ELM327's Flow Control frame to `7E0` with `30 00 00`.

The Panlong test app no longer has buttons for these; they remain in the manager.

---

## History

The original design polled one PID every 0.80 s from a timer, which gave a ~4.8 s update for pack
current. Replacing the timer with the response-chained loop, then moving to a three-tier queue and
finally the DD 90 combo PID, took pack current and voltage to ~300 ms. Earlier measurements and the
performance comparison are in `PollingCadenceTestResults.docx` and `ComboPID-PerformanceComparison.csv`.
