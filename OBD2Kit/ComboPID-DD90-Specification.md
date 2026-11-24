# Multi-Frame PID DD 90 — Implementation Specification

**For:** MCU Firmware  
**Date:** November 2026  
**Status:** Ready to implement

---

## Overview

PID DD 90 is a new multi-frame UDS ReadDataByIdentifier (Mode 22) response that returns five
time-critical values in a single request/response exchange. It replaces five individual polls
with one, and guarantees all values come from the same measurement instant.

---

## Payload Definition

Total data: 5 × 2 bytes = **10 bytes**, all little-endian (LSB first).

| Offset | Size | Type    | Scale        | Value             | Existing PID |
|--------|------|---------|--------------|-------------------|--------------|
| 0–1    | 2    | Int16   | ÷ 10 → V     | Pack voltage      | DD 83        |
| 2–3    | 2    | Int16   | ÷ 10 → A     | Pack current (signed) | DD 84   |
| 4–5    | 2    | UInt16  | ÷ 10000 → V  | Cell min voltage  | DD 86        |
| 6–7    | 2    | UInt16  | ÷ 10000 → V  | Cell max voltage  | DD 87        |
| 8–9    | 2    | UInt16  | bitmask      | Fault status word | DD 8F        |

**Little-endian note:** LSB is transmitted first. For a value of 3715 (= 371.5 V):
- Byte 0 (LSB) = 0x83
- Byte 1 (MSB) = 0x0E

This matches the existing formula: `value = (signed(B) * 256 + A) / scale`

---

## ISO 15765-2 PCI Reference

The first byte (or first two bytes for FF) of every CAN frame is the **Protocol Control Information (PCI)**, identifying the frame type and carrying length or sequence metadata.

| Frame Type | Abbr | Byte 0 | Byte 1 | Byte 2 | Role in DD 90 |
|---|---|---|---|---|---|
| **Single Frame** | SF | High nibble = `0x0`; low nibble = data length (1–7) | — | — | App → MCU request |
| **First Frame** | FF | High nibble = `0x1`; low nibble = upper 4 bits of total length | Lower 8 bits of total length | — | MCU → App, frame 1 |
| **Consecutive Frame** | CF | High nibble = `0x2`; low nibble = sequence number (1–F, wraps to 0) | — | — | MCU → App, frame 2 |
| **Flow Control** | FC | High nibble = `0x3`; low nibble = flow status (see below) | Block size | Separation time | ELM327 → MCU (automatic) |

### Flow Status (FC byte 0, low nibble)

| Nibble | Meaning | MCU action |
|---|---|---|
| `0x0` | Continue To Send (CTS) | Send the next CF immediately |
| `0x1` | Wait | Pause; another FC frame will follow |
| `0x2` | Overflow / Abort | Abort the transaction |

### Separation Time (FC byte 2)

| Value | Meaning |
|---|---|
| `0x00` | Send as fast as possible |
| `0x01`–`0x7F` | 1–127 milliseconds |
| `0xF1`–`0xF9` | 100–900 microseconds |

**In DD 90:** The ELM327 always sends `0x30 0x00 0x00` — CTS, block-size 0 (send all remaining frames), no delay. The MCU only needs to handle the CTS case.

---

## Full CAN Frame Exchange

### Step 1 — App sends request (single CAN frame)

```
Byte:  0     1     2     3     4     5     6     7
       0x03  0x22  0xDD  0x90  0x00  0x00  0x00  0x00
       │     │     └─────┘     └──── padding ────┘
       │     │     PID DD 90
       │     Mode 22 (ReadDataByIdentifier)
       PCI: single frame, 3 payload bytes
```

---

### Step 2 — MCU sends First Frame

Total UDS payload = 13 bytes: `0x62` + `0xDD` + `0x90` + 10 data bytes.
The First Frame carries the first 6 of those 13 bytes.

```
Byte:  0     1     2     3     4     5     6     7
       0x10  0x0D  0x62  0xDD  0x90  d[0]  d[1]  d[2]
       └──┘  │     │     └─────┘     └────────────────
       FF    │     │     PID echo    First 3 data bytes
       PCI   │     Positive response (0x22 | 0x40)
             Total payload length = 13 (0x0D)
```

Where `d[0]`, `d[1]`, `d[2]` are the first 3 data bytes (voltage low, voltage high, current low).

---

### Step 3 — ELM327 sends Flow Control to MCU (automatic — MCU must receive it)

```
Byte:  0     1     2     3     4     5     6     7
       0x30  0x00  0x00  0x00  0x00  0x00  0x00  0x00
       │     │     │
       │     │     Separation time = 0 (send immediately)
       │     Block size = 0 (send all remaining frames)
       CTS (Continue To Send)
```

**MCU action:** When this frame arrives, proceed immediately to send the Consecutive Frame.
ISO 15765-2 specifies a maximum wait of **1000 ms** for the Flow Control frame (the N_Bs timeout).
In practice the ELM327 responds in a few milliseconds.

---

### Step 4 — MCU sends Consecutive Frame 1

Carries the remaining 7 bytes of payload (data bytes 3–9).

```
Byte:  0     1     2     3     4     5     6     7
       0x21  d[3]  d[4]  d[5]  d[6]  d[7]  d[8]  d[9]
       │     └──────────────────────────────────────
       CF    Remaining 7 data bytes
       PCI: sequence number 1
```

---

## Concrete Example

Values: 371.5 V, 24.3 A, cellMin 3.721 V, cellMax 3.748 V, no faults.

Data bytes (little-endian):
```
d[0] = 0x83  d[1] = 0x0E   ← voltage  3715  (÷10 = 371.5 V)
d[2] = 0xF3  d[3] = 0x00   ← current   243  (÷10 = 24.3 A)
d[4] = 0x54  d[5] = 0x91   ← cellMin 37210  (÷10000 = 3.721 V)
d[6] = 0x68  d[7] = 0x92   ← cellMax 37480  (÷10000 = 3.748 V)
d[8] = 0x00  d[9] = 0x00   ← status    0x0000 (no faults)
```

**First Frame:**
```
10  0D  62  DD  90  83  0E  F3
```

**Flow Control (ELM327 → MCU):**
```
30  00  00  00  00  00  00  00
```

**Consecutive Frame 1:**
```
21  00  54  91  68  92  00  00
```

---

## MCU Implementation Steps

1. **Register PID 0xDD90** in the UDS Mode 22 dispatch table alongside existing PIDs.

2. **On request received**, sample all five values atomically (same measurement cycle):
   - Pack voltage
   - Pack current
   - Cell min voltage
   - Cell max voltage
   - Fault status word

3. **Assemble the 13-byte payload:**
   ```
   buf[0]  = 0x62
   buf[1]  = 0xDD
   buf[2]  = 0x90
   buf[3]  = voltage  & 0xFF       (LSB)
   buf[4]  = voltage  >> 8         (MSB)
   buf[5]  = current  & 0xFF       (LSB)
   buf[6]  = current  >> 8         (MSB)
   buf[7]  = cellMin  & 0xFF       (LSB)
   buf[8]  = cellMin  >> 8         (MSB)
   buf[9]  = cellMax  & 0xFF       (LSB)
   buf[10] = cellMax  >> 8         (MSB)
   buf[11] = status   & 0xFF       (LSB)
   buf[12] = status   >> 8         (MSB)
   ```

4. **Send First Frame:**
   ```
   canFrame[0] = 0x10
   canFrame[1] = 0x0D        (total length = 13)
   canFrame[2..7] = buf[0..5]
   ```

5. **Wait for Flow Control** from ELM327 (CAN frame with byte[0] = 0x30).
   Timeout if not received within 25 ms.

6. **Send Consecutive Frame 1:**
   ```
   canFrame[0] = 0x21
   canFrame[1..7] = buf[6..12]
   ```

7. Done. The ELM327 reassembles both frames transparently and delivers the
   complete payload to the app.

---

## Notes

- **Existing PIDs unchanged.** DD 83, DD 84, DD 86, DD 87, DD 8F remain in the firmware
  for backwards compatibility and diagnostic use.
- **App change required.** The app will switch from `AT H1` to `AT H0` in the handshake
  so the ELM327 delivers the reassembled payload rather than raw CAN frames.
- **Signed integers.** Pack voltage and pack current are signed Int16. The two's complement
  representation is standard — negative current indicates regen/charging.
