import Testing
@testable import OBD2Kit

// smoothedPowerKW and smoothedPackCurrent are moving averages over the last
// `powerSmoothingWindow` samples, recorded once per received current reply.
// Pack voltage is held at 148.0 V (0x05C8 → "C805") so power is simply 148 × amps / 1000.

@Suite("Power and Current Smoothing")
struct SmoothingTests {

    private func makeManager() -> OBD2ConnectionManager {
        let m = OBD2ConnectionManager(isPreviewMock: false, autoConnect: false)
        m.parseCANResponse("62DD83C805")   // 148.0 V
        return m
    }

    /// Feeds one pack-current reply (DD84, signed int16, ×0.1 A, little-endian).
    private func sendCurrent(_ m: OBD2ConnectionManager, tenthsOfAmp: Int16) {
        let raw = UInt16(bitPattern: tenthsOfAmp)
        let lsb = String(format: "%02X", raw & 0xFF)
        let msb = String(format: "%02X", raw >> 8)
        m.parseCANResponse("62DD84" + lsb + msb)
    }

    @Test("Window is 10 samples")
    func windowSize() {
        #expect(OBD2ConnectionManager.powerSmoothingWindow == 10)
    }

    @Test("Starts at zero before any reply")
    func startsAtZero() {
        let m = makeManager()
        #expect(m.smoothedPowerKW == 0.0)
        #expect(m.smoothedPackCurrent == 0.0)
    }

    @Test("First sample equals the instantaneous value")
    func firstSample() {
        let m = makeManager()
        sendCurrent(m, tenthsOfAmp: 168)   // 16.8 A
        #expect(abs(m.smoothedPackCurrent - 16.8) < 0.001)
        #expect(abs(m.smoothedPowerKW - 148.0 * 16.8 / 1000.0) < 0.0001)
    }

    @Test("Averages the samples received so far, including discharge")
    func averagesPartialWindow() {
        let m = makeManager()
        sendCurrent(m, tenthsOfAmp: 168)    //  16.8 A
        sendCurrent(m, tenthsOfAmp: 0)      //   0.0 A
        sendCurrent(m, tenthsOfAmp: -200)   // -20.0 A
        let meanAmps = (16.8 + 0.0 - 20.0) / 3.0
        #expect(abs(m.smoothedPackCurrent - meanAmps) < 0.001)
        #expect(abs(m.smoothedPowerKW - 148.0 * meanAmps / 1000.0) < 0.0001)
    }

    @Test("Raw values stay instantaneous while the smoothed ones lag")
    func rawIsNotSmoothed() {
        let m = makeManager()
        sendCurrent(m, tenthsOfAmp: 168)
        sendCurrent(m, tenthsOfAmp: 0)
        #expect(m.rawPackCurrent == 0.0)
        #expect(abs(m.smoothedPackCurrent - 8.4) < 0.001)
    }

    @Test("Window holds only the last 10 samples")
    func windowDropsOldest() {
        let m = makeManager()
        sendCurrent(m, tenthsOfAmp: 168)                      // one 16.8 A sample, then zeros
        for _ in 0..<9 { sendCurrent(m, tenthsOfAmp: 0) }
        // 10 samples in the window: 16.8 and nine zeros.
        #expect(abs(m.smoothedPackCurrent - 1.68) < 0.001)

        sendCurrent(m, tenthsOfAmp: 0)                        // 11th sample pushes 16.8 A out
        #expect(abs(m.smoothedPackCurrent) < 0.001)
        #expect(abs(m.smoothedPowerKW) < 0.0001)
    }

    @Test("Steady power keeps advancing the average instead of freezing it")
    func steadyValueConverges() {
        let m = makeManager()
        for _ in 0..<5 { sendCurrent(m, tenthsOfAmp: 200) }   // 20.0 A
        // Power then holds at 0 A: repeated identical replies must still move the average.
        var previous = m.smoothedPackCurrent
        for _ in 0..<10 {
            sendCurrent(m, tenthsOfAmp: 0)
            #expect(m.smoothedPackCurrent <= previous)
            previous = m.smoothedPackCurrent
        }
        #expect(abs(m.smoothedPackCurrent) < 0.001)
    }

    @Test("Leaving demo mode clears the averages")
    func resetClearsAverages() {
        let m = makeManager()
        sendCurrent(m, tenthsOfAmp: 168)
        sendCurrent(m, tenthsOfAmp: 168)
        #expect(m.smoothedPackCurrent > 0)

        m.deactivateDemoMode()   // calls resetTelemetry()
        #expect(m.smoothedPowerKW == 0.0)
        #expect(m.smoothedPackCurrent == 0.0)

        // The next sample starts a fresh window rather than averaging with stale ones.
        m.parseCANResponse("62DD83C805")
        sendCurrent(m, tenthsOfAmp: 100)
        #expect(abs(m.smoothedPackCurrent - 10.0) < 0.001)
    }

    @Test("DD90 combo replies feed the averages too")
    func comboRepliesAreSampled() {
        let m = makeManager()
        // 371.5 V, -20.0 A, valid cell bytes and status (same capture as the combo parsing tests).
        m.parseCANResponse("00D0:62DD90830E381:FF5A916892000C")
        #expect(abs(m.smoothedPackCurrent - (-20.0)) < 0.001)
        #expect(abs(m.smoothedPowerKW - (371.5 * -20.0 / 1000.0)) < 0.0001)
    }
}
