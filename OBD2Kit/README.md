# OBD2Kit

A Swift package for communicating with custom CAN bus devices via an ELM327-based Bluetooth Low Energy OBD2 adapter.

OBD2Kit manages the full lifecycle of a BLE OBD2 connection: adapter discovery, ELM327 handshake, UDS/OBD2 polling, and CAN response parsing.

---

## Requirements

- iOS 18.4+
- Swift 5.9+
- ELM327-compatible BLE OBD2 adapter (FFF0/FFF1/FFF2 service/characteristic UUIDs)

---

## Installation

Add OBD2Kit as a local Swift Package dependency in Xcode:

1. File → Add Package Dependencies
2. Choose "Add Local…" and select the `OBD2Kit` directory

Or add it to your `Package.swift`:

```swift
dependencies: [
    .package(path: "../OBD2Kit")
]
```

---

## Overview

`OBD2ConnectionManager` is an `@Observable` class that subclasses `NSObject` and implements `CBCentralManagerDelegate` and `CBPeripheralDelegate`. It is designed to be used as an environment object in a SwiftUI application.

### Connection Lifecycle

By default the manager auto-connects on initialization. Apps that want to start the connection themselves (for example, from a Connect button) pass `autoConnect: false` and call `connect()` manually:

```swift
// Auto-connect on launch (default)
let manager = OBD2ConnectionManager()

// Manual connect
let manager = OBD2ConnectionManager(autoConnect: false)
manager.connect()
```

### ELM327 Handshake

On connection, the manager automatically runs the ELM327 initialization sequence:

| Step | Command | Purpose |
|------|---------|---------|
| 1 | `AT Z` | Reset adapter |
| 2 | `AT E0` | Echo off |
| 3 | `AT H0` | Headers off (the adapter reassembles multi-frame replies such as DD 90) |
| 4 | `AT ST FF` | Maximum bus timeout |
| 5 | `AT SP 6` | ISO 15765-4 CAN protocol |
| 6 | `AT SH 7DF` | Broadcast request header |
| 7–14 | UDS queries | Read version, voltage cutoffs, pack capacity, SOC, current energy, run time, temperature |
| 15 | — | Begin automatic polling |

### Automatic Polling

After the handshake the manager polls in one of two modes, chosen by the firmware version read in the handshake (`MCUConstants.minimumFirmware*`, currently V1.3.8):

**Firmware at or above the minimum — combo polling.** A single multi-frame request, `DD 90`, returns pack voltage, pack current, cell minimum, cell maximum and the status word from the same instant. DD 90 is sent on every tick except every 100th, which instead requests one item from the x-slow queue (SOC, current energy, temperature, rotating). At ~300 ms per round-trip the fast values refresh about 3.3 times a second and each x-slow item about every 90 seconds.

**Older firmware — individual PIDs (best effort).** A 3-slot cycle:

- **Slot 0:** Pack current (DD 84)
- **Slot 1:** Pack voltage (DD 83)
- **Slot 2:** One item from a 3-item slow queue (status, cell min, cell max), with an x-slow item (SOC, current energy, temperature) every 67th slow slot

Firmware below the minimum also triggers an "update recommended" warning in the apps. `legacyPollingOverride` forces the individual-PID loop on newer firmware, for comparison. `usesComboPolling` reports the mode in use.

**Adapter fallback.** Some ELM327 adapters never send the ISO 15765-2 Flow Control frame, so a DD 90 reply arrives as a First Frame only and the pack and cell values never update. If the manager sees `MCUConstants.comboFailureLimit` (3) incomplete DD 90 replies in a row, it sets `multiFrameFallbackActive` and polls with the individual PIDs until the next connection. One complete reply resets the count. The apps show a one-time "Bluetooth Adapter Limitation" alert (EVDisplay) or an orange note in the Polling Mode card (Panlong). Unplugging and reconnecting the adapter, or using a different one, may restore combo polling.

**Stray frames and adapter differences.** A DD 90 reply is accepted only if it has exactly the expected shape (`00D`, line `0:` with 3 data bytes, line `1:` with 7 data bytes); extra trailing lines are ignored, and anything else is discarded without changing any value or alert. Bench measurements with the same MCU and firmware:

| | Panlong BL-B04 | ELM327 mini clone |
|---|---|---|
| Flow Control sent | `30 00 00`, 0.3 ms after the First Frame | `30 0F 02`, about 10 ms after the First Frame |
| Request interval | about 90 ms (about 11 per second) | about 150 ms |
| Exchanges with an extra Flow Control and duplicate Consecutive Frame | none in 1,238 | 4–6% (the MCU resends its Consecutive Frame; the adapter prints a garbled reply) |

On the clone those exchanges are skipped, not misread, so about 4–6% of updates are lost. Pinning the clone's Flow Control to `30 00 00` (`AT FC SH 7E0`, `AT FC SD 30 00 00`, `AT FC SM 1`) took effect but did not remove the extra frames or speed it up, so it is not used.

---

## Supported PIDs

All PIDs use UDS service `22` (ReadDataByIdentifier) with custom DIDs in the `DD xx` range, plus one standard OBD2 PID. The "Polled" column describes combo polling (firmware at or above the minimum); older firmware polls the individual PIDs as described above.

| DID | Description | Polled |
|-----|-------------|--------|
| `01 1F` | MCU Run Time | Handshake only (then a local timer) |
| `DD 80` | MCU Firmware Version | Handshake only |
| `DD 81` | MCU Status / Alert Flags (includes ground fault) | Fast, inside DD 90 |
| `DD 83` | Pack Voltage | Fast, inside DD 90 |
| `DD 84` | Pack Current | Fast, inside DD 90 |
| `DD 85` | State of Charge | Handshake, then x-slow |
| `DD 86` | Cell Minimum Voltage | Fast, inside DD 90 |
| `DD 87` | Cell Maximum Voltage | Fast, inside DD 90 |
| `DD 88` | Cell Mean Voltage | Not polled |
| `DD 89` | Cell Voltage Std Deviation | Not polled |
| `DD 8A` | High Voltage Cutoff | Handshake only |
| `DD 8B` | Low Voltage Cutoff | Handshake only |
| `DD 8C` | MCU Temperature (Hi/Lo) | Handshake, then x-slow |
| `DD 8D` | Pack Max Capacity (kWh) | Handshake only |
| `DD 8E` | Pack Current Energy (kWh) | Handshake, then x-slow |
| `DD 90` | Combo: voltage, current, cell min, cell max, status (multi-frame) | Fast (firmware V1.3.8+) |

`DD 8F` (Ground Fault Monitor) no longer exists; ground fault is bit `0x8000` of the status word (`DD 81` and `DD 90`). See `ComboPID-DD90-Specification.md` for the DD 90 byte layout and frame exchange.

---

## Published Properties

All properties are `@Observable` and update on the main actor.

### Connection
| Property | Type | Description |
|----------|------|-------------|
| `connectionStatus` | `String` | Human-readable connection state |
| `isConnected` | `Bool` | BLE peripheral connected and ready |
| `isScanning` | `Bool` | Currently scanning for peripherals |
| `receivedLogs` | `[String]` | Rolling log of the last 25 bus messages |

### MCU Telemetry (Raw)
| Property | Type | Description |
|----------|------|-------------|
| `rawPackVoltage` | `Double` | Volts |
| `rawPackCurrent` | `Double` | Amps (negative = discharge) |
| `rawSOCPercentage` | `Int` | 0–100 % |
| `rawCellMin/Max` | `Double` | Cell voltages in volts. `rawCellMean/StdDev` still exist but are no longer requested |
| `rawMcuHighTemp / rawMcuLowTemp` | `Double` | °C |
| `rawPackCapacityKwh` | `Double` | Nominal capacity |
| `rawCurrentKwh` | `Double` | Present energy |
| `rawAvailableEnergyKwh` | `Double` | Computed: SOC × capacity |

### MCU Telemetry (Smoothed, for display)
Moving averages over the last `powerSmoothingWindow` (10) samples. A sample is recorded once per received reply — a DD 90 combo reply, a DD 84 current reply, or a demo-mode tick — not once per render, so the average keeps advancing when a value holds steady. They reset with the rest of the telemetry. The `raw…` values above are never smoothed.

| Property | Type | Description |
|----------|------|-------------|
| `smoothedPowerKW` | `Double` | Pack power in kW (positive = charging), the average of voltage × current per sample |
| `smoothedPackCurrent` | `Double` | Amps (negative = discharge) |

### Polling Mode
| Property | Type | Description |
|----------|------|-------------|
| `supportsComboPolling` | `Bool` | Firmware is at or above `minimumFirmware` |
| `legacyPollingOverride` | `Bool` | Force individual-PID polling (comparison/testing) |
| `multiFrameFallbackActive` | `Bool` | Adapter did not complete DD 90 replies; individual-PID polling in use |
| `usesComboPolling` | `Bool` | Polling with DD 90 right now |

### Alert Flags
`alertGroundFault`, `alertHardware`, `alertCCensus`, `alertTCensus`, `alertHVC`, `alertLVC`, `alertHiTemp`, `alertLoTemp`, `alertNotLocked` — each `Int`, `1` = active.

---

## Subclassing

`OBD2ConnectionManager` is declared `open` to support subclassing. Override `sendCommand(_:)` to intercept outgoing commands, or add additional parsing in a subclass that calls `super`.

---

## Developer Tools

The manager includes built-in test utilities accessible from a debug UI:

- **Burst test** (`startBurstTest()`) — measures raw round-trip throughput (requests/sec, success rate, timeouts) over a 60-second run.
- **Polling cadence metrics** (`startPollingMetricsTest(duration:)`) — measures actual fast/slow lane dispatch rates over a configurable window.
- **Flow Control pin** (`pinFlowControl()`) — bench aid for multi-frame bring-up: pins the ELM327's Flow Control frame to `7E0` with data `30 00 00`.

---

## License

Private / proprietary. All rights reserved.
