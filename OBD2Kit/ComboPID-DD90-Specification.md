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

**In DD 90:** The ELM327's default Flow Control, as captured on the bench, is `0x30 0x0F 0x02` — CTS, block size 15, separation time 2 ms. Only one Consecutive Frame is needed, so block size does not matter, but the MCU should wait at least the separation time before sending it (2 ms is already covered by the ELM327's own latency). The MCU only needs to handle the CTS case. The app can instead pin `0x30 0x00 0x00` with `AT FC SH 7E0`, `AT FC SD 30 00 00`, `AT FC SM 1`; the MCU must work with either.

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

**CAN ID: `0x7E0`.** The request arrives on `0x7DF` (functional address) and the MCU answers on `0x7E8`, but the ELM327 sends Flow Control to `0x7E8 − 8 = 0x7E0`, the physical request ID paired with the response ID. **The MCU's CAN receive filter must accept `0x7E0` in addition to `0x7DF`.** A filter that passes only `0x7DF` silently drops the Flow Control, the MCU never sends the Consecutive Frame, and the app receives only the first six data bytes.

```
Byte:  0     1     2     3     4     5     6     7
       0x30  0x0F  0x02  0x00  0x00  0x00  0x00  0x00
       │     │     │
       │     │     Separation time = 2 ms
       │     Block size = 15
       CTS (Continue To Send)
```

(Bytes shown are the ELM327's default, as captured on the bench. See the note under "In DD 90" above for the pinned alternative `30 00 00`.)

**MCU action:** When this frame arrives, proceed to send the Consecutive Frame.
ISO 15765-2 specifies a maximum wait of **1000 ms** for the Flow Control frame (the N_Bs timeout).
On the bench the Flow Control arrived about 9–10 ms after the First Frame, and the Consecutive Frame followed it within 0.3 ms.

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
d[4] = 0x5A  d[5] = 0x91   ← cellMin 37210  (÷10000 = 3.721 V)
d[6] = 0x68  d[7] = 0x92   ← cellMax 37480  (÷10000 = 3.748 V)
d[8] = 0x00  d[9] = 0x00   ← status    0x0000 (no faults)
```

**First Frame:**
```
10  0D  62  DD  90  83  0E  F3
```

**Flow Control (ELM327 → MCU, CAN ID `0x7E0`):**
```
30  0F  02  00  00  00  00  00
```

**Consecutive Frame 1:**
```
21  00  5A  91  68  92  00  00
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

5. **Wait for Flow Control** from the ELM327: a CAN frame with ID **`0x7E0`** and byte[0] = 0x30
   (the receive filter must accept `0x7E0`). Give up if it is not received within 1000 ms
   (ISO 15765-2 N_Bs). Do not use a shorter timeout — on the bench the frame arrives about 9–10 ms
   after the First Frame.

6. **Send Consecutive Frame 1:**
   ```
   canFrame[0] = 0x21
   canFrame[1..7] = buf[6..12]
   ```

7. Done. The ELM327 reassembles both frames and delivers the complete payload to the app
   (see "What the app receives" below).

---

## What the app receives

With `AT H0` (headers off) the ELM327 strips the CAN ID and the PCI bytes. For a multi-frame reply it prints the total byte count, then the data in numbered lines:

```
00D
0: 62 DD 90 E1 01 00
1: 00 43 68 86 68 00 00
>
```

`00D` is the 13-byte payload length. Line `0:` carries the First Frame's six payload bytes and line `1:` the Consecutive Frame's seven. The app strips the `n:` markers and parses `62DD90` followed by 10 data bytes. With `AT H1` the raw frames appear instead (`7E8 10 0D ...`, `7E8 21 ...`).

### Bench capture (SavvyCAN, 500 kbit/s)

```
0x7DF  03 22 DD 90 00 00 00 00      request
0x7E8  10 0D 62 DD 90 E1 01 00      First Frame
0x7E0  30 0F 02 00 00 00 00 00      Flow Control (ELM327 default)
0x7E8  21 00 43 68 86 68 00 00      Consecutive Frame
```

Decoded: 48.1 V, 0.0 A, cell min 2.6691 V, cell max 2.6758 V, status 0x0000.

---

## Notes

- **Existing PIDs unchanged.** DD 83, DD 84, DD 86, DD 87, DD 8F remain in the firmware
  for backwards compatibility and diagnostic use.
- **App change required.** The app will switch from `AT H1` to `AT H0` in the handshake.
  The ELM327 then delivers the reassembled payload (in the numbered-line format above)
  rather than raw CAN frames.
- **Signed integers.** Pack voltage and pack current are signed Int16. The two's complement
  representation is standard — negative current indicates regen/charging.
