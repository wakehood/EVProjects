import Testing
@testable import OBD2Kit

// All test responses are pre-cleaned: no spaces, CR, LF, or ">".
// Byte order inside each PID is little-endian (LSB first) as the ELM327 delivers it.
// Every expected value was hand-derived from the production scaling formula so that
// a future scaling-factor change will immediately fail the matching test.

@Suite("CAN Response Parsing")
struct CANParsingTests {

    // Helper: create a manager with no BLE stack.
    private func makeManager() -> OBD2ConnectionManager {
        OBD2ConnectionManager(isPreviewMock: false, autoConnect: false)
    }

    // MARK: - Pack Voltage DD83  (scale ×0.1 V, little-endian uint16)

    @Test("Pack voltage 148.0 V")
    func packVoltageNominal() {
        // 1480 raw = 0x05C8 → LE bytes: C8 05
        let m = makeManager()
        m.parseCANResponse("62DD83C805")
        #expect(abs(m.rawPackVoltage - 148.0) < 0.001)
        #expect(m.mcuPackVoltage == "148.0 V")
    }

    @Test("Pack voltage low 90.0 V")
    func packVoltageLow() {
        // 900 raw = 0x0384 → LE bytes: 84 03
        let m = makeManager()
        m.parseCANResponse("62DD838403")
        #expect(abs(m.rawPackVoltage - 90.0) < 0.001)
    }

    // MARK: - Pack Current DD84  (scale ×0.1 A, signed int16, little-endian)

    @Test("Pack current positive 16.8 A (charging)")
    func packCurrentPositive() {
        // 168 raw = 0x00A8 → LE bytes: A8 00
        let m = makeManager()
        m.parseCANResponse("62DD84A800")
        #expect(abs(m.rawPackCurrent - 16.8) < 0.001)
        #expect(m.mcuPackCurrent == "16.8 A")
    }

    @Test("Pack current negative -20.0 A (discharging)")
    func packCurrentNegative() {
        // -200 as Int16 → UInt16 = 0xFF38 → LE bytes: 38 FF
        let m = makeManager()
        m.parseCANResponse("62DD8438FF")
        #expect(abs(m.rawPackCurrent - (-20.0)) < 0.001)
    }

    @Test("Pack current zero")
    func packCurrentZero() {
        let m = makeManager()
        m.parseCANResponse("62DD840000")
        #expect(m.rawPackCurrent == 0.0)
    }

    // MARK: - State of Charge DD85  (single byte, 0-100)

    @Test("SOC 78%")
    func socNominal() {
        // 78 = 0x4E
        let m = makeManager()
        m.parseCANResponse("62DD854E")
        #expect(m.rawSOCPercentage == 78)
        #expect(m.mcuSOC == "78%")
    }

    @Test("SOC clamped to 100 when byte exceeds 100")
    func socClamped() {
        // 0xFF = 255 — clamped to 100 by min(..., 100)
        let m = makeManager()
        m.parseCANResponse("62DD85FF")
        #expect(m.rawSOCPercentage == 100)
    }

    @Test("SOC 0%")
    func socZero() {
        let m = makeManager()
        m.parseCANResponse("62DD8500")
        #expect(m.rawSOCPercentage == 0)
    }

    // MARK: - Cell voltages DD86-DD89  (scale ×0.0001 V, little-endian uint16)

    @Test("Cell min 3.3200 V")
    func cellMin() {
        // 33200 = 0x81B0 → LE bytes: B0 81
        let m = makeManager()
        m.parseCANResponse("62DD86B081")
        #expect(abs(m.rawCellMin - 3.3200) < 0.00001)
        #expect(m.cellMin == "3.3200 V")
    }

    @Test("Cell max 3.4100 V")
    func cellMax() {
        // 34100 = 0x8534 → LE bytes: 34 85
        let m = makeManager()
        m.parseCANResponse("62DD873485")
        #expect(abs(m.rawCellMax - 3.4100) < 0.00001)
    }

    @Test("Cell mean 3.3700 V")
    func cellMean() {
        // 33700 = 0x83A4 → LE bytes: A4 83
        let m = makeManager()
        m.parseCANResponse("62DD88A483")
        #expect(abs(m.rawCellMean - 3.3700) < 0.00001)
    }

    @Test("Cell std dev 0.0080 V")
    func cellStdDev() {
        // 80 = 0x0050 → LE bytes: 50 00
        let m = makeManager()
        m.parseCANResponse("62DD895000")
        #expect(abs(m.rawCellStdDev - 0.0080) < 0.000001)
    }

    // MARK: - Voltage cutoffs DD8A / DD8B  (scale ×0.0001 V, little-endian uint16)

    @Test("HVC 3.4000 V")
    func hvc() {
        // 34000 = 0x84D0 → LE bytes: D0 84
        let m = makeManager()
        m.parseCANResponse("62DD8AD084")
        #expect(abs(m.rawMcuHighVoltageCutoff - 3.4000) < 0.00001)
    }

    @Test("LVC 2.4000 V")
    func lvc() {
        // 24000 = 0x5DC0 → LE bytes: C0 5D
        let m = makeManager()
        m.parseCANResponse("62DD8BC05D")
        #expect(abs(m.rawMcuLowVoltageCutoff - 2.4000) < 0.00001)
    }

    // MARK: - Temperature DD8C  (two signed bytes: high, low)

    @Test("Temperatures positive: high 31°C, low 24°C")
    func tempPositive() {
        // 0x1F = 31, 0x18 = 24
        let m = makeManager()
        m.parseCANResponse("62DD8C1F18")
        #expect(m.rawMcuHighTemp == 31.0)
        #expect(m.rawMcuLowTemp  == 24.0)
    }

    @Test("Temperatures negative: high -5°C, low -15°C")
    func tempNegative() {
        // Int8(-5) → UInt8: 0xFB; Int8(-15) → UInt8: 0xF1
        let m = makeManager()
        m.parseCANResponse("62DD8CFBF1")
        #expect(m.rawMcuHighTemp == -5.0)
        #expect(m.rawMcuLowTemp  == -15.0)
    }

    @Test("Temperatures zero")
    func tempZero() {
        let m = makeManager()
        m.parseCANResponse("62DD8C0000")
        #expect(m.rawMcuHighTemp == 0.0)
        #expect(m.rawMcuLowTemp  == 0.0)
    }

    // MARK: - Pack capacity DD8D  (scale ×0.1 kWh, little-endian uint16)

    @Test("Max capacity 20.0 kWh")
    func maxKwh() {
        // 200 = 0x00C8 → LE bytes: C8 00
        let m = makeManager()
        m.parseCANResponse("62DD8DC800")
        #expect(abs(m.rawPackCapacityKwh - 20.0) < 0.00001)
    }

    // MARK: - Current capacity DD8E  (scale ×0.1 kWh, little-endian uint16)

    @Test("Current capacity 15.6 kWh")
    func curKwh() {
        // 156 = 0x009C → LE bytes: 9C 00
        let m = makeManager()
        m.parseCANResponse("62DD8E9C00")
        #expect(abs(m.rawCurrentKwh - 15.6) < 0.00001)
    }

    // MARK: - Firmware version DD80

    @Test("Firmware V1.3.8 is the recommended minimum")
    func firmwareV138() {
        // major=1, minor=3 → b0 = (1<<4)|3 = 0x13; patch=8 → b1 = 0x08
        let m = makeManager()
        m.parseCANResponse("62DD801308")
        #expect(m.rawVersionData.major == 1)
        #expect(m.rawVersionData.minor == 3)
        #expect(m.rawVersionData.patch == 8)
        #expect(m.mcuVersion == "V1.3.8")
        #expect(m.firmwareTooOld == false)
    }

    @Test("Firmware V1.3.7 is below the recommended minimum")
    func firmwareTooOld() {
        // major=1, minor=3, patch=7 → b0=0x13, b1=0x07
        let m = makeManager()
        m.parseCANResponse("62DD801307")
        #expect(m.firmwareTooOld == true)
    }

    @Test("Firmware V2.0.0 is new enough")
    func firmwareV200() {
        // major=2, minor=0 → b0 = (2<<4)|0 = 0x20; patch=0 → b1 = 0x00
        let m = makeManager()
        m.parseCANResponse("62DD802000")
        #expect(m.firmwareTooOld == false)
    }

    // MARK: - Alert status DD81  (16-bit big-endian flag word)

    @Test("No alerts — all bits clear")
    func alertsNone() {
        let m = makeManager()
        m.parseCANResponse("62DD810000")
        #expect(m.alertGroundFault == 0)
        #expect(m.alertHardware    == 0)
        #expect(m.alertCCensus     == 0)
        #expect(m.alertTCensus     == 0)
        #expect(m.alertHVC         == 0)
        #expect(m.alertLVC         == 0)
        #expect(m.alertHiTemp      == 0)
        #expect(m.alertLoTemp      == 0)
        #expect(m.alertNotLocked   == 0)
        #expect(m.hasReceivedStatus == true)
    }

    @Test("Ground fault bit set (0x8000)")
    func alertGroundFault() {
        let m = makeManager()
        m.parseCANResponse("62DD818000")
        #expect(m.alertGroundFault == 1)
        #expect(m.alertHardware    == 0)
    }

    @Test("LVC bit set (0x0400)")
    func alertLVC() {
        let m = makeManager()
        m.parseCANResponse("62DD810400")
        #expect(m.alertLVC == 1)
        #expect(m.alertHVC == 0)
    }

    @Test("All nine alert bits set (0xFFC0)")
    func alertsAll() {
        // bits 15-6: 1111 1111 1100 0000 = 0xFFC0
        let m = makeManager()
        m.parseCANResponse("62DD81FFC0")
        #expect(m.alertGroundFault == 1)
        #expect(m.alertHardware    == 1)
        #expect(m.alertCCensus     == 1)
        #expect(m.alertTCensus     == 1)
        #expect(m.alertHVC         == 1)
        #expect(m.alertLVC         == 1)
        #expect(m.alertHiTemp      == 1)
        #expect(m.alertLoTemp      == 1)
        #expect(m.alertNotLocked   == 1)
    }

    // MARK: - Multi-PID response (adapter may send multiple PIDs in one burst)

    @Test("Two PIDs in one response string — both decoded")
    func multiPIDResponse() {
        // Voltage 148.0V followed immediately by current 16.8A
        let m = makeManager()
        m.parseCANResponse("62DD83C80562DD84A800")
        #expect(abs(m.rawPackVoltage - 148.0) < 0.001)
        #expect(abs(m.rawPackCurrent - 16.8)  < 0.001)
    }

    // MARK: - Combo PID DD90  (multi-frame, AT H0 output: "00D" byte count, "0:" / "1:" lines)

    @Test("DD90 combo — bench capture, all five values")
    func comboBenchCapture() {
        // Captured on the bench: 48.1 V, 0.0 A, cell min 2.6691 V, cell max 2.6758 V, no faults.
        // ELM327 AT H0 text, whitespace removed: byte count, line 0 (FF payload), line 1 (CF payload).
        let m = makeManager()
        m.parseCANResponse("00D0:62DD90E101001:00436886680000")
        #expect(m.comboPIDAvailable)
        #expect(abs(m.rawPackVoltage - 48.1)   < 0.001)
        #expect(abs(m.rawPackCurrent - 0.0)    < 0.001)
        #expect(abs(m.rawCellMin - 2.6691)     < 0.00001)
        #expect(abs(m.rawCellMax - 2.6758)     < 0.00001)
        #expect(m.mcuPackVoltage == "48.1 V")
        #expect(m.cellMin == "2.6691 V")
        #expect(m.hasReceivedStatus)
        #expect(m.alertHVC == 0 && m.alertLVC == 0)
    }

    @Test("DD90 combo — negative current and fault bits")
    func comboNegativeCurrentAndFaults() {
        // 371.5 V (83 0E), -20.0 A (38 FF = 0xFF38), cell min 3.7210 V (5A 91), cell max 3.7480 V (68 92),
        // status 0x0C00 = HVC | LVC (00 0C).
        let m = makeManager()
        m.parseCANResponse("00D0:62DD90830E381:FF5A916892000C")
        #expect(abs(m.rawPackVoltage - 371.5) < 0.001)
        #expect(abs(m.rawPackCurrent - (-20.0)) < 0.001)
        #expect(abs(m.rawCellMin - 3.7210) < 0.00001)
        #expect(abs(m.rawCellMax - 3.7480) < 0.00001)
        #expect(m.lastComboStatus == 0x0C00)
        #expect(m.alertHVC == 1)
        #expect(m.alertLVC == 1)
        #expect(m.alertHardware == 0)
    }

    @Test("DD90 combo — truncated reply (Consecutive Frame missing) is ignored")
    func comboTruncated() {
        let m = makeManager()
        m.parseCANResponse("00D0:62DD90E10100")
        #expect(!m.comboPIDAvailable)
        #expect(m.rawPackVoltage == 0.0)
    }

    // MARK: - Stray frames on the bus (replies captured from the bench, text exactly as logged)

    @Test("DD90 reply with a duplicate trailing line is accepted and the extra line ignored")
    func comboDuplicateTrailingLine() {
        // Bus showed FF, FC, CF, FC, CF: the adapter prints the duplicate Consecutive Frame as a "2:" line.
        let m = makeManager()
        m.parseCANResponse("00D0:62DD90E1010A1:194968856800002:19496885680000")
        #expect(m.comboPIDAvailable)
        #expect(abs(m.rawPackVoltage - 48.1) < 0.001)
        #expect(abs(m.rawPackCurrent - 641.0) < 0.001)   // 0x190A = 6410
        #expect(abs(m.rawCellMin - 2.6697) < 0.00001)
        #expect(abs(m.rawCellMax - 2.6757) < 0.00001)
        #expect(m.lastComboStatus == 0)
    }

    @Test("Interleaved reply is ignored: no false alerts, values unchanged")
    func comboInterleavedReplyIgnored() {
        // Previously decoded as status 0x1D10 (false Thermistor Census / HVC / LVC / LoTemp alerts).
        let m = makeManager()
        m.parseCANResponse("00D0:62DD90E101DD00D1:62DD90E101DD2:18")
        #expect(!m.comboPIDAvailable)
        #expect(m.alertTCensus == 0 && m.alertHVC == 0 && m.alertLVC == 0 && m.alertLoTemp == 0)
        #expect(!m.hasReceivedStatus)
        #expect(m.rawPackVoltage == 0.0)
    }

    @Test("Second interleaved reply shape is also ignored")
    func comboInterleavedReplyIgnored2() {
        let m = makeManager()
        m.parseCANResponse("00D0:62DD90E101FB00D1:62DD90E101FB2:183:184C6886680000")
        #expect(!m.comboPIDAvailable)
        #expect(!m.hasReceivedStatus)
    }

    @Test("Malformed replies do not count as an adapter that cannot do multi-frame")
    func comboMalformedDoesNotTriggerFallback() {
        let m = makeManager()
        m.rawVersionData = (MCUConstants.minimumFirmwareMajor, MCUConstants.minimumFirmwareMinor, MCUConstants.minimumFirmwarePatch)
        for _ in 0..<(MCUConstants.comboFailureLimit + 2) {
            m.parseCANResponse("00D0:62DD90E101DD00D1:62DD90E101DD2:18")
        }
        #expect(!m.multiFrameFallbackActive)
        #expect(m.usesComboPolling)
    }

    // MARK: - Adapter fallback (First Frame with no Consecutive Frame)

    // A reply from an adapter that never sends Flow Control: byte count, line 0 only.
    private let firstFrameOnly = "00D0:62DD90E10100"
    private let completeReply   = "00D0:62DD90E101001:00436886680000"

    private func makeComboManager() -> OBD2ConnectionManager {
        let m = makeManager()
        m.rawVersionData = (MCUConstants.minimumFirmwareMajor,
                            MCUConstants.minimumFirmwareMinor,
                            MCUConstants.minimumFirmwarePatch)
        return m
    }

    @Test("Repeated incomplete DD90 replies fall back to individual-PID polling")
    func comboFallbackAfterRepeatedFailures() {
        let m = makeComboManager()
        #expect(m.usesComboPolling)
        for _ in 0..<(MCUConstants.comboFailureLimit - 1) { m.parseCANResponse(firstFrameOnly) }
        #expect(!m.multiFrameFallbackActive)
        #expect(m.usesComboPolling)
        m.parseCANResponse(firstFrameOnly)
        #expect(m.multiFrameFallbackActive)
        #expect(!m.usesComboPolling)
    }

    @Test("A complete DD90 reply resets the failure count")
    func comboFailureCountResets() {
        let m = makeComboManager()
        for _ in 0..<(MCUConstants.comboFailureLimit - 1) { m.parseCANResponse(firstFrameOnly) }
        m.parseCANResponse(completeReply)
        for _ in 0..<(MCUConstants.comboFailureLimit - 1) { m.parseCANResponse(firstFrameOnly) }
        #expect(!m.multiFrameFallbackActive)
        #expect(m.usesComboPolling)
    }

    // MARK: - Firmware gate for combo polling

    @Test("Combo polling is used only from the minimum firmware version")
    func comboFirmwareGate() {
        let m = makeManager()
        m.rawVersionData = (1, 3, 7)
        #expect(!m.usesComboPolling)
        m.rawVersionData = (MCUConstants.minimumFirmwareMajor,
                            MCUConstants.minimumFirmwareMinor,
                            MCUConstants.minimumFirmwarePatch)
        #expect(m.usesComboPolling)
        m.rawVersionData = (1, 9, 0)
        #expect(m.usesComboPolling)
        m.rawVersionData = (0, 0, 0)   // before the version reply arrives
        #expect(!m.usesComboPolling)
    }

    // MARK: - Unrecognised / garbage — no crash, no state change

    @Test("Garbage response does not crash or corrupt state")
    func garbage() {
        let m = makeManager()
        let voltageBefore = m.rawPackVoltage
        m.parseCANResponse("DEADBEEF")
        #expect(m.rawPackVoltage == voltageBefore)
    }
}
