//
//  ODB2ConnectionManager.swift
//  OBD2Kit
//

import Foundation
import CoreBluetooth
import Observation

@Observable
open class OBD2ConnectionManager: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    public var connectionStatus = String(localized: "Initializing...")
    public var isScanning = false
    public var receivedLogs: [String] = []

    public var isConnected: Bool = false
    public var hasReceivedStatus: Bool = false
    public var isChargingAllowed: Bool = false
    public var isChargePlugConnected: Bool = false
    private var mockTimer: Timer?

    public var mcuRunTime = "--:--:--"
    public var mcuVersion = "--.--"
    public var mcuPackVoltage = "--.- V"
    public var mcuPackCurrent = "--.- A"
    public var mcuSOC = "--%"
    public var cellMin = "--.---- V"
    public var cellMax = "--.---- V"
    public var cellMean = "--.---- V"
    public var cellStdDev = "--.---- V"

    public var rawRunTimeSeconds = 0
    public var rawVersionData: (major: Int, minor: Int, patch: Int) = (0, 0, 0)
    public var firmwareTooOld: Bool = false
    public var rawPackVoltage = 0.0
    public var rawPackCurrent = 0.0
    /// Pack power in kW (positive = charging) averaged over the last `powerSmoothingWindow` samples.
    /// Use this for display; the instantaneous value flickers too much to read.
    public private(set) var smoothedPowerKW = 0.0
    /// Pack current in amps (negative = discharge) averaged over the same window, for display.
    public private(set) var smoothedPackCurrent = 0.0
    public static let powerSmoothingWindow = 10
    private var powerSamples: [Double] = []
    private var currentSamples: [Double] = []
    public var rawSOCPercentage = 0
    public var rawCellMin = 0.0
    public var rawCellMax = 0.0
    public var rawCellMean = 0.0
    public var rawCellStdDev = 0.0
    public var rawMcuHighVoltageCutoff = 0.0  //volts
    public var rawMcuLowVoltageCutoff  = 0.0 //volts

    public var rawMcuHighTemp = 0.0
    public var rawMcuLowTemp = 0.0

    public var rawPackCapacityKwh = 0.0
    public var rawCurrentKwh = 0.0
    public var rawAvailableEnergyKwh: Double { Double(rawSOCPercentage) / 100.0 * rawPackCapacityKwh }

    public var rawVcuMotorRPM = 0.0
    public var rawVcuHighTemp = 35.0
    public var rawVcuLowTemp  = 28.0

    public var alertGroundFault = 0
    public var alertHardware = 0
    public var alertCCensus = 0
    public var alertTCensus = 0
    public var alertHVC = 0
    public var alertLVC = 0
    public var alertHiTemp = 0
    public var alertLoTemp = 0
    public var alertNotLocked = 0

    public var isBurstTesting = false
    public var burstSentCount = 0
    public var burstReplyCount = 0
    public var burstTimeoutCount = 0
    public var burstRunCount = 0

    public var isPollingMetricsRunning = false
    public var pollingMetricsTotalCount = 0
    public var pollingMetricsCurrentCount = 0
    public var pollingMetricsVoltageCount = 0
    public var pollingMetricsSlowCount = 0

    public var comboPIDAvailable: Bool = false
    public var lastComboVoltage: Double = 0
    public var lastComboCurrent: Double = 0
    public var lastComboCellMin: Double = 0
    public var lastComboCellMax: Double = 0
    public var lastComboStatus: Int = 0

    /// True when the reported firmware (at or above the recommended minimum) supports DD 90.
    public var supportsComboPolling: Bool {
        rawVersionData >= (MCUConstants.minimumFirmwareMajor,
                           MCUConstants.minimumFirmwareMinor,
                           MCUConstants.minimumFirmwarePatch)
    }

    /// Set to poll with the individual PIDs even when the firmware supports DD 90 (bench comparison).
    public var legacyPollingOverride: Bool = false

    /// True when polling uses DD 90: supported by the firmware and not overridden.
    /// Set when the adapter returned incomplete DD 90 replies several times in a row (First Frame but
    /// no Consecutive Frame), meaning it is not completing multi-frame transfers. Polling then falls
    /// back to the individual PIDs until the next connection.
    public var multiFrameFallbackActive: Bool = false
    private var comboFailureCount = 0
    private var comboReplySeq = 0   // DD 90 replies seen since launch; lets a log line be matched to a bus capture

    /// True when polling uses DD 90: supported by the firmware, not overridden, and the adapter has
    /// not shown that it cannot complete multi-frame replies.
    public var usesComboPolling: Bool {
        supportsComboPolling && !legacyPollingOverride && !multiFrameFallbackActive
    }

    private var centralManager: CBCentralManager?
    private var obdPeripheral: CBPeripheral?
    private var scanTimeoutTask: DispatchWorkItem?
    private var connectTimeoutTask: DispatchWorkItem?
    public var scanTimedOut: Bool = false
    private var txCharacteristic: CBCharacteristic?
    private var rxCharacteristic: CBCharacteristic?
    private var incomingBuffer = ""
    private var currentInitStep = 0
    // Response gate: set when a command is sent, cleared when a reply (or the timeout) arrives.
    private var waitingForResponse = false
    private var responseTimeoutTask: DispatchWorkItem?
    public private(set) var isPollingActive = false
    private var pollingWatchdog: DispatchWorkItem?
    private var pollTickCounter = 0
    private var slowQueueIndex = 0
    private var burstStartDate: Date?
    private var burstStartInstant: ContinuousClock.Instant?
    private var burstTimeoutWorkItem: DispatchWorkItem?
    private var burstDurationWorkItem: DispatchWorkItem?
    private var burstStopRequested = false
    private var burstRunResults: [(rps: Double, successRate: Double, timeouts: Int)] = []
    private var pollingMetricsStartInstant: ContinuousClock.Instant?
    private var pollingMetricsDurationWorkItem: DispatchWorkItem?
    private var runtimeTimer: Timer?
    private var xSlowQueueIndex = 0
    private var xSlowCounter = 0
    private var candidatePeripherals: [(peripheral: CBPeripheral, rssi: Int)] = []
    private var selectionWorkItem: DispatchWorkItem?
    private var mockAlertTick = 0

    public let isPreviewMock: Bool
    public private(set) var isDemoModeActive: Bool = false

    private let serialServiceUUID = CBUUID(string: "FFF0")
    private let writeCharacteristicUUID = CBUUID(string: "FFF1")
    private let notifyCharacteristicUUID = CBUUID(string: "FFF2")
    private let preferredPeripheralUUIDKey = "preferredOBDPeripheralUUID"
    private let rssiConnectThreshold = -85  // dBm; ignores adapters too far away to be "ours"

    //MCU PIDs and commands
    private let customServiceReq  = "22 "
    private let customServiceResp = "62 "

    //MCU Run Time
    private let mcuRunTimeReq: String   = "01 1F"
    private let mcuRunTimeResp: String  = "411F"

    //MCU Version
    private let mcuVersionPid: String   = "DD 80"
    var mcuVersionReq: String {
        get {self.customServiceReq + self.mcuVersionPid}
    }
    var mcuVersionResp: String {
        get {(self.customServiceResp + self.mcuVersionPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Status/Alerts
    private let mcuStatusPid: String    = "DD 81"
    var mcuStatusReq: String {
        get {self.customServiceReq + self.mcuStatusPid}
    }
    var mcuStatusResp: String {
        get {(self.customServiceResp + self.mcuStatusPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Pack Voltage
    private let mcuPackVoltPid: String  = "DD 83"
    var mcuPackVoltReq: String {
        get {self.customServiceReq + self.mcuPackVoltPid}
    }
    var mcuPackVoltResp: String {
        get {(self.customServiceResp + self.mcuPackVoltPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Pack Current
    private let mcuPackCurPid: String   = "DD 84"
    var mcuPackCurReq: String {
        get {self.customServiceReq + self.mcuPackCurPid}
    }
    var mcPackCurResp: String {
        get {(self.customServiceResp + self.mcuPackCurPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU State of Charge
    private let mcuSocPid: String       = "DD 85"
    var mcuSocReq: String {
        get {self.customServiceReq + self.mcuSocPid}
    }
    var mcuSocResp: String {
        get {(self.customServiceResp + self.mcuSocPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Cell Min Voltage
    private let mcuCellMinPid: String   = "DD 86"
    var mcuCellMinReq: String {
        get {self.customServiceReq + self.mcuCellMinPid}
    }
    var mcuCellMinResp: String {
        get {(self.customServiceResp + self.mcuCellMinPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Cell Max Voltage
    private let mcuCellMaxPid: String   = "DD 87"
    var mcuCellMaxReq: String {
        get {self.customServiceReq + self.mcuCellMaxPid}
    }
    var mcuCellMaxResp: String {
        get {(self.customServiceResp + self.mcuCellMaxPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Cell Mean Voltage
    private let mcuCellAvgPid: String   = "DD 88"
    var mcuCellAvgReq: String {
        get {self.customServiceReq + self.mcuCellAvgPid}
    }
    var mcuCellAvgResp: String {
        get {(self.customServiceResp + self.mcuCellAvgPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Std Deviation Cell Voltages
    private let mcuStdDevPid: String    = "DD 89"
    var mcuStdDevReq: String {
        get {self.customServiceReq + self.mcuStdDevPid}
    }
    var mcuStdDevResp: String {
        get {(self.customServiceResp + self.mcuStdDevPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU High Voltage Cutoff
    private let mcuHvcPid: String       = "DD 8A"
    var mcuHvcReq: String {
        get {self.customServiceReq + self.mcuHvcPid}
    }
    var mcuHvcResp: String {
        get {(self.customServiceResp + self.mcuHvcPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Low voltage Cutoff
    private let mcuLvcPid: String       = "DD 8B"
    var mcuLvcReq: String {
        get {self.customServiceReq + self.mcuLvcPid}
    }
    var mcuLvcResp: String {
        get {(self.customServiceResp + self.mcuLvcPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU High and Low temperature
    private let mcuTempPid: String      = "DD 8C"
    var mcuTempReq: String {
        get {self.customServiceReq + self.mcuTempPid}
    }
    var mcuTempResp: String {
        get {(self.customServiceResp + self.mcuTempPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Max capacity in kWh
    private let mcuMaxKwhPid: String    = "DD 8D"
    var mcuMaxKwhReq: String {
        get {self.customServiceReq + self.mcuMaxKwhPid}
    }
    var mcuMaxKwhResp: String {
        get {(self.customServiceResp + self.mcuMaxKwhPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Current Capacity in kWh
    private let mcuCurKwhPid: String    = "DD 8E"
    var mcuCurKwhReq: String {
        get {self.customServiceReq + self.mcuCurKwhPid}
    }
    var mcuCurKwhResp: String {
        get {(self.customServiceResp + self.mcuCurKwhPid).replacingOccurrences(of: " ", with: "")}
    }

    //MCU Combo PID — multi-frame, AT H0 required (DD 90)
    private let mcuComboPid: String  = "DD 90"
    private var mcuComboReq: String  { customServiceReq + mcuComboPid }
    private var mcuComboResp: String { (customServiceResp + mcuComboPid).replacingOccurrences(of: " ", with: "") }

    public init(isPreviewMock: Bool = false, autoConnect: Bool = true) {
        self.isPreviewMock = isPreviewMock
        super.init()

        if isPreviewMock {
            startMockDataStream()
        } else if autoConnect {
            centralManager = CBCentralManager(delegate: self, queue: nil)
        } else {
            connectionStatus = String(localized: "Ready to Connect")
        }
    }

    public func connect() {
        guard !isPreviewMock else { return }
        if centralManager == nil {
            connectionStatus = String(localized: "Initializing...")
            centralManager = CBCentralManager(delegate: self, queue: nil)
        } else {
            retryScanning()
        }
    }

    /// Adds the current instantaneous power and pack current to their moving-average windows.
    /// Called once per received reply (not per render) so the averages keep advancing when values are steady.
    private func recordPowerSample() {
        powerSamples.append(rawPackVoltage * rawPackCurrent / 1000.0)
        currentSamples.append(rawPackCurrent)
        if powerSamples.count > Self.powerSmoothingWindow {
            powerSamples.removeFirst(powerSamples.count - Self.powerSmoothingWindow)
            currentSamples.removeFirst(currentSamples.count - Self.powerSmoothingWindow)
        }
        smoothedPowerKW = powerSamples.reduce(0, +) / Double(powerSamples.count)
        smoothedPackCurrent = currentSamples.reduce(0, +) / Double(currentSamples.count)
    }

    public func startMockDataStream() {
        self.rawSOCPercentage = 78
        self.isConnected = true
        self.isChargingAllowed = true
        self.isChargePlugConnected = true

        self.rawPackVoltage = 147.0
        self.rawPackCurrent = 16.8 // ~2.47 kW

        self.rawCellMin = 2.9
        self.rawCellMax = 3.1
        self.rawCellMean = 3.0
        self.rawCellStdDev = 0.008
        self.rawMcuHighVoltageCutoff = 3.40  //volts
        self.rawMcuLowVoltageCutoff  = 2.40 //volts

        self.rawMcuLowTemp = 24.0
        self.rawMcuHighTemp = 31.0
        self.rawVcuMotorRPM = 3_500.0
        self.rawVcuLowTemp  = 35.0
        self.rawVcuHighTemp = 42.0

        self.rawPackCapacityKwh = 20.0
        self.rawCurrentKwh = Double(self.rawSOCPercentage) / 100.0 * self.rawPackCapacityKwh

        self.alertGroundFault = 0
        self.alertHardware    = 0
        self.alertCCensus     = 0
        self.alertTCensus     = 0
        self.alertHVC         = 0
        self.alertLVC         = 0
        self.alertHiTemp      = 0
        self.alertLoTemp      = 0
        self.alertNotLocked   = 0

        mockAlertTick = 0
        mockTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }

            Task { @MainActor in
                self.rawPackVoltage = max(100.0, min(160.0, self.rawPackVoltage + Double.random(in: -0.5...0.5)))
                self.rawPackCurrent = max(-100.0, min(150.0, self.rawPackCurrent + Double.random(in: -1.5...1.5)))
                self.recordPowerSample()

                let variance = Double.random(in: -0.01...0.01)
                self.rawCellMean = max(3.2, min(4.2, self.rawCellMean + variance))
                self.rawCellMin = self.rawCellMean - Double.random(in: 0.01...0.03)
                self.rawCellMax = self.rawCellMean + Double.random(in: 0.01...0.03)
                self.rawCellStdDev = max(0.002, min(0.040, self.rawCellStdDev + Double.random(in: -0.001...0.001)))

                // Temperatures drift slowly; high always stays above low
                self.rawMcuLowTemp  = max(15.0, min(45.0, self.rawMcuLowTemp  + Double.random(in: -0.3...0.3)))
                self.rawMcuHighTemp = max(self.rawMcuLowTemp + 2.0, min(60.0, self.rawMcuHighTemp + Double.random(in: -0.3...0.3)))

                self.rawVcuMotorRPM = max(0, min(18_000, self.rawVcuMotorRPM + Double.random(in: -300...300)))
                self.rawVcuLowTemp  = max(20.0, min(55.0, self.rawVcuLowTemp  + Double.random(in: -0.5...0.5)))
                self.rawVcuHighTemp = max(self.rawVcuLowTemp + 2.0, min(75.0, self.rawVcuHighTemp + Double.random(in: -0.5...0.5)))

                if self.rawSOCPercentage > 1 && Double.random(in: 0...1) > 0.7 {
                    self.rawSOCPercentage -= 1
                }
                self.rawCurrentKwh = Double(self.rawSOCPercentage) / 100.0 * self.rawPackCapacityKwh

                // Every 8 seconds toggle a random alert bit to demonstrate the alert UI
                self.mockAlertTick += 1
                if self.mockAlertTick % 8 == 0 {
                    switch Int.random(in: 0...8) {
                    case 0:  self.alertGroundFault  = self.alertGroundFault  == 0 ? 1 : 0
                    case 1:  self.alertHardware     = self.alertHardware     == 0 ? 1 : 0
                    case 2:  self.alertCCensus      = self.alertCCensus      == 0 ? 1 : 0
                    case 3:  self.alertTCensus      = self.alertTCensus      == 0 ? 1 : 0
                    case 4:  self.alertHVC          = self.alertHVC          == 0 ? 1 : 0
                    case 5:  self.alertLVC          = self.alertLVC          == 0 ? 1 : 0
                    case 6:  self.alertHiTemp       = self.alertHiTemp       == 0 ? 1 : 0
                    case 7:  self.alertLoTemp       = self.alertLoTemp       == 0 ? 1 : 0
                    default: self.alertNotLocked    = self.alertNotLocked    == 0 ? 1 : 0
                    }
                }
            }
        }
    }

    @MainActor deinit {
        mockTimer?.invalidate()
    }

    public func activateDemoMode() {
        isDemoModeActive = true
        centralManager?.stopScan()
        scanTimeoutTask?.cancel()
        connectTimeoutTask?.cancel()
        stopAutomaticPolling()
        if let p = obdPeripheral {
            centralManager?.cancelPeripheralConnection(p)
        }
        obdPeripheral = nil
        isScanning = false
        scanTimedOut = false
        mockTimer?.invalidate()
        mockTimer = nil
        startMockDataStream()
        hasReceivedStatus = true
        mcuVersion = MCUConstants.minimumFirmwareString
        rawVersionData = (MCUConstants.minimumFirmwareMajor, MCUConstants.minimumFirmwareMinor, MCUConstants.minimumFirmwarePatch)
        connectionStatus = String(localized: "Demo Mode")
    }

    public func deactivateDemoMode() {
        mockTimer?.invalidate()
        mockTimer = nil
        isDemoModeActive = false
        resetTelemetry()
        hasReceivedStatus = false
        if let cm = centralManager, cm.state == .poweredOn {
            connectionStatus = String(localized: "Initializing...")
            connect()
        } else {
            connectionStatus = String(localized: "Bluetooth Off")
        }
    }

    public func startScanning() {
        guard let cm = centralManager, cm.state == .poweredOn else { return }

        // If we've connected to an adapter before, reconnect directly without scanning.
        // This avoids grabbing a neighbour's FFF0 adapter in a multi-vehicle environment.
        if let uuidString = UserDefaults.standard.string(forKey: preferredPeripheralUUIDKey),
           let uuid = UUID(uuidString: uuidString),
           let peripheral = cm.retrievePeripherals(withIdentifiers: [uuid]).first {
            scanTimeoutTask?.cancel()
            obdPeripheral = peripheral
            peripheral.delegate = self
            DispatchQueue.main.async {
                self.connectionStatus = String(localized: "Connecting...")
            }
            cm.connect(peripheral, options: nil)
            armConnectTimeout()
            return
        }

        // Full scan — arm a timeout so the user isn't stuck on "Scanning…" forever.
        scanTimedOut = false
        isScanning = true
        connectionStatus = String(localized: "Scanning...")
        candidatePeripherals = []
        selectionWorkItem?.cancel()
        selectionWorkItem = nil
        logMessage("Scanning for adapters...")
        cm.scanForPeripherals(withServices: [serialServiceUUID], options: nil)

        scanTimeoutTask?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.isScanning else { return }
            self.centralManager?.stopScan()
            DispatchQueue.main.async {
                self.isScanning = false
                self.scanTimedOut = true
                self.connectionStatus = String(localized: "No Adapter Found")
            }
            print("[scan] timed out after 20s — no FFF0 adapter found")
            self.logMessage("Scan timed out — no adapter found")
        }
        scanTimeoutTask = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: timeout)
    }

    public func retryScanning() {
        guard !isPreviewMock else { return }
        scanTimedOut = false
        startScanning()
    }

    public func forgetPreferredPeripheral() {
        UserDefaults.standard.removeObject(forKey: preferredPeripheralUUIDKey)
    }

    public func disconnect() {
        if let p = obdPeripheral {
            centralManager?.cancelPeripheralConnection(p)
        }
    }

    open func sendCommand(_ command: String) {
        guard let p = obdPeripheral, let ch = txCharacteristic else { return }
        if let data = (command + "\r").data(using: .utf8) {
            let writeType: CBCharacteristicWriteType = ch.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            p.writeValue(data, for: ch, type: writeType)
            if !isBurstTesting {
                logMessage("Sent: \(command)")
                waitingForResponse = true
                responseTimeoutTask?.cancel()
                let task = DispatchWorkItem { [weak self] in
                    self?.waitingForResponse = false
                }
                responseTimeoutTask = task
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: task)
            }
        }
    }

    private func logMessage(_ msg: String) {
        DispatchQueue.main.async {
            self.receivedLogs.append(msg)
            if self.receivedLogs.count > 25 {
                self.receivedLogs.removeFirst()
            }
        }
    }

    private func advanceHandshake() {
        currentInitStep += 1
        // AT Z needs ~1s for the chip to fully reset before accepting the next command.
        // A brief pause before polling starts lets the adapter settle after the version query.
        let delay: TimeInterval
        switch currentInitStep {
        case 1:  delay = 1.5
        case 15: delay = 0.5
        default: delay = 0.4
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            switch self.currentInitStep {
            case 1:  self.sendCommand("AT Z")
            case 2:  self.sendCommand("AT E0")
            // Headers off for all firmware: the ELM327 then reassembles multi-frame replies (DD 90),
            // and single-frame replies still parse because the parser searches for "62DDxx".
            case 3:  self.sendCommand("AT H0")
            case 4:  self.sendCommand("AT ST FF")  // maximum bus-search timeout (~1s)
            case 5:  self.sendCommand("AT SP 6")
            case 6:  self.sendCommand("AT SH 7DF")
            case 7:  self.sendCommand(self.mcuVersionReq)
            case 8:  self.sendCommand(self.mcuHvcReq)
            case 9:  self.sendCommand(self.mcuLvcReq)
            case 10: self.sendCommand(self.mcuMaxKwhReq)
            case 11: self.sendCommand(self.mcuSocReq)
            case 12: self.sendCommand(self.mcuCurKwhReq)
            case 13: self.sendCommand(self.mcuRunTimeReq)
            case 14: self.sendCommand(self.mcuTempReq)  // x-slow item: have a value before its first slot
            case 15:
                self.startAutomaticPolling()
            default: break
            }
        }
    }

    public func startAutomaticPolling() {
        stopAutomaticPolling()
        isPollingActive = true
        pollTickCounter = 0
        slowQueueIndex = 0
        xSlowQueueIndex = 0
        xSlowCounter = 0
        sendNextPollingCommand()
    }

    /// Test aid for multi-frame bring-up: pins the ELM327's Flow Control frame to
    /// CAN ID 7E0, data 30 00 00 (CTS, block size 0, no separation delay), user-defined mode.
    /// Sent one at a time with a pause so each "OK" is not merged with the next reply.
    public func pinFlowControl() {
        let commands = ["AT FC SH 7E0", "AT FC SD 30 00 00", "AT FC SM 1"]
        for (i, cmd) in commands.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.5) { [weak self] in
                self?.sendCommand(cmd)
            }
        }
    }

    public func stopAutomaticPolling() {
        isPollingActive = false
        pollingWatchdog?.cancel()
        pollingWatchdog = nil
    }

    // Fast lane (slots 0 and 1 of every 3-tick cycle): current and voltage on every pass.
    // Slow lane (slot 2): status, cell min/max — full rotation ~1.4 s at ideal speed.
    // X-slow lane: fires one x-slow item every xSlowInterval slow slots (~1 min/item at real-world BLE speed).
    private let xSlowInterval = MCUConstants.xSlowInterval  // every 67 slow slots ≈ 3 min/item at ~300 ms real round-trip
    
    private var slowPollQueue: [String] {
        [mcuStatusReq, mcuCellMinReq, mcuCellMaxReq]
    }
    private var xSlowPollQueue: [String] {
        [mcuSocReq, mcuCurKwhReq, mcuTempReq]
    }

    private func sendNextPollingCommand() {
        guard isPollingActive, isConnected, !isBurstTesting, !waitingForResponse else { return }

        let cmd: String
        if usesComboPolling {
            // Combo mode: DD 90 (voltage, current, cell min/max, status) on every tick except
            // every comboXSlowInterval-th, which services the x-slow queue instead.
            let interval = MCUConstants.comboXSlowInterval
            if pollTickCounter % interval == interval - 1 {
                let xSlow = xSlowPollQueue
                cmd = xSlow[xSlowQueueIndex % xSlow.count]
                xSlowQueueIndex += 1
                if isPollingMetricsRunning { pollingMetricsSlowCount += 1 }
            } else {
                cmd = mcuComboReq
                // One combo reply refreshes both fast-lane values.
                if isPollingMetricsRunning {
                    pollingMetricsCurrentCount += 1
                    pollingMetricsVoltageCount += 1
                }
            }
            if isPollingMetricsRunning { pollingMetricsTotalCount += 1 }
        } else {
            switch pollTickCounter % 3 {
            case 0:
                cmd = mcuPackCurReq
            case 1:
                cmd = mcuPackVoltReq
            default:
                xSlowCounter += 1
                if xSlowCounter % xSlowInterval == 0 {
                    let xSlow = xSlowPollQueue
                    cmd = xSlow[xSlowQueueIndex % xSlow.count]
                    xSlowQueueIndex += 1
                } else {
                    let slow = slowPollQueue
                    cmd = slow[slowQueueIndex % slow.count]
                    slowQueueIndex += 1
                }
            }
            if isPollingMetricsRunning {
                pollingMetricsTotalCount += 1
                switch pollTickCounter % 3 {
                case 0: pollingMetricsCurrentCount += 1
                case 1: pollingMetricsVoltageCount += 1
                default: pollingMetricsSlowCount += 1
                }
            }
        }
        pollTickCounter += 1

        sendCommand(cmd)

        // Watchdog: if no response arrives within 2 s, unstick the chain and move on.
        pollingWatchdog?.cancel()
        let watchdog = DispatchWorkItem { [weak self] in
            guard let self, self.isPollingActive else { return }
            self.sendNextPollingCommand()
        }
        pollingWatchdog = watchdog
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: watchdog)
    }

    // MARK: - Burst Test

    public func startBurstTest() {
        guard isConnected, !isBurstTesting else { return }
        if isPollingMetricsRunning {
            isPollingMetricsRunning = false
            pollingMetricsDurationWorkItem?.cancel(); pollingMetricsDurationWorkItem = nil
        }
        stopAutomaticPolling()
        isBurstTesting = true; burstStopRequested = false
        burstSentCount = 0; burstReplyCount = 0; burstTimeoutCount = 0
        burstStartDate = Date(); burstStartInstant = ContinuousClock.now
        let stamp = DateFormatter.localizedString(from: burstStartDate!, dateStyle: .none, timeStyle: .medium)
        print("╔══════════════════════════════╗")
        print("║  DD84 BURST TEST START       ║  \(stamp)")
        print("╚══════════════════════════════╝")
        let durationItem = DispatchWorkItem { [weak self] in
            guard let self, self.isBurstTesting else { return }
            self.burstStopRequested = true
        }
        burstDurationWorkItem = durationItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: durationItem)
        sendBurstCommand()
    }

    private func sendBurstCommand() {
        guard isBurstTesting else { return }
        if burstStopRequested { stopBurstTest(); return }
        burstSentCount += 1; sendCommand(mcuPackCurReq); armBurstTimeout()
    }

    private func armBurstTimeout() {
        burstTimeoutWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isBurstTesting else { return }
            self.burstTimeoutCount += 1; self.sendBurstCommand()
        }
        burstTimeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    public func stopBurstTest() {
        isBurstTesting = false; burstStopRequested = false
        burstTimeoutWorkItem?.cancel(); burstTimeoutWorkItem = nil
        burstDurationWorkItem?.cancel(); burstDurationWorkItem = nil
        let stopDate = Date()
        let stopStamp = DateFormatter.localizedString(from: stopDate, dateStyle: .none, timeStyle: .medium)
        let startStamp = burstStartDate.map { DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .medium) } ?? "?"
        let elapsed = burstStartInstant.map { ContinuousClock.now - $0 }
        let secs = elapsed.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 } ?? 0
        let rps = secs > 0 ? Double(burstReplyCount) / secs : 0
        let pct = burstSentCount > 0 ? Double(burstReplyCount) / Double(burstSentCount) * 100 : 0
        burstRunCount += 1
        burstRunResults.append((rps: rps, successRate: pct, timeouts: burstTimeoutCount))
        print("╔══════════════════════════════╗")
        print("║  DD84 BURST TEST STOP  Run #\(burstRunCount)  ║  \(stopStamp)")
        print("╠══════════════════════════════╣")
        print("  Start:         \(startStamp)")
        print("  Stop:          \(stopStamp)")
        print("  Duration:      \(String(format: "%.3f", secs)) s")
        print("  Sent:          \(burstSentCount)")
        print("  Received:      \(burstReplyCount)")
        print("  Timeouts:      \(burstTimeoutCount)")
        print("  Success Rate:  \(String(format: "%.1f", pct))%")
        print("  Avg Msgs/sec:  \(String(format: "%.2f", rps)) completed round-trips/sec")
        print("╚══════════════════════════════╝")
        if burstRunResults.count >= 2 {
            let rpsList = burstRunResults.map { $0.rps }
            let srList  = burstRunResults.map { $0.successRate }
            let toList  = burstRunResults.map { $0.timeouts }
            let meanRPS = rpsList.reduce(0, +) / Double(rpsList.count)
            let meanSR  = srList.reduce(0, +)  / Double(srList.count)
            let meanTO  = Double(toList.reduce(0, +)) / Double(toList.count)
            print("  ── Cumulative (\(burstRunResults.count) runs) ─────────────────────")
            print("  Avg Msgs/sec:  min=\(String(format: "%.2f", rpsList.min()!))  max=\(String(format: "%.2f", rpsList.max()!))  mean=\(String(format: "%.2f", meanRPS))")
            print("  Success Rate:  min=\(String(format: "%.1f", srList.min()!))%  max=\(String(format: "%.1f", srList.max()!))%  mean=\(String(format: "%.1f", meanSR))%")
            print("  Timeouts/run:  min=\(toList.min()!)  max=\(toList.max()!)  mean=\(String(format: "%.1f", meanTO))")
            print("  ──────────────────────────────────────────────")
        }
        startAutomaticPolling()
    }

    // MARK: - Polling Cadence Metrics Test

    public func startPollingMetricsTest(duration: TimeInterval = 30) {
        guard isConnected, !isPollingMetricsRunning, !isBurstTesting else { return }
        isPollingMetricsRunning = true
        pollingMetricsTotalCount = 0
        pollingMetricsCurrentCount = 0
        pollingMetricsVoltageCount = 0
        pollingMetricsSlowCount = 0
        pollingMetricsStartInstant = ContinuousClock.now
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        print("╔══════════════════════════════════════╗")
        print("║  POLLING CADENCE TEST START          ║  \(stamp)")
        print("╚══════════════════════════════════════╝")
        let item = DispatchWorkItem { [weak self] in self?.stopPollingMetricsTest() }
        pollingMetricsDurationWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    public func stopPollingMetricsTest() {
        guard isPollingMetricsRunning else { return }
        isPollingMetricsRunning = false
        pollingMetricsDurationWorkItem?.cancel()
        pollingMetricsDurationWorkItem = nil
        let elapsed = pollingMetricsStartInstant.map { ContinuousClock.now - $0 }
        let secs = elapsed.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 } ?? 0
        guard secs > 0 else { return }
        let totalRate    = Double(pollingMetricsTotalCount)   / secs
        let currentRate  = Double(pollingMetricsCurrentCount) / secs
        let voltageRate  = Double(pollingMetricsVoltageCount) / secs
        let slowRate     = Double(pollingMetricsSlowCount)    / secs
        let curInterval  = pollingMetricsCurrentCount > 0 ? secs / Double(pollingMetricsCurrentCount) * 1000 : 0
        let voltInterval = pollingMetricsVoltageCount > 0 ? secs / Double(pollingMetricsVoltageCount) * 1000 : 0
        let slowRotation = slowRate > 0 ? Double(slowPollQueue.count) / slowRate : 0
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        print("╔══════════════════════════════════════╗")
        print("║  POLLING CADENCE TEST RESULTS        ║  \(stamp)")
        print("╠══════════════════════════════════════╣")
        print("  Duration:        \(String(format: "%.1f", secs)) s")
        print("  Total commands:  \(pollingMetricsTotalCount)  (\(String(format: "%.1f", totalRate)) cmd/s)")
        print("  ── Fast Lane ──────────────────────────────")
        print("  Pack Current (DD84):  \(pollingMetricsCurrentCount) updates  \(String(format: "%.2f", currentRate)) Hz  avg \(String(format: "%.0f", curInterval)) ms/update")
        print("  Pack Voltage (DD83):  \(pollingMetricsVoltageCount) updates  \(String(format: "%.2f", voltageRate)) Hz  avg \(String(format: "%.0f", voltInterval)) ms/update")
        print("  ── Slow Lane ──────────────────────────────")
        print("  Slow items:  \(pollingMetricsSlowCount) dispatched  \(String(format: "%.2f", slowRate)) Hz  full rotation ~\(String(format: "%.1f", slowRotation)) s")
        print("╚══════════════════════════════════════╝")
    }

    private func printBurstProgress() {
        let elapsed = burstStartInstant.map { ContinuousClock.now - $0 }
        let secs = elapsed.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 } ?? 0
        let rps = secs > 0 ? Double(burstReplyCount) / secs : 0
        print("  [burst] sent=\(burstSentCount) rcvd=\(burstReplyCount) to=\(burstTimeoutCount) rps=\(String(format: "%.1f", rps))")
    }

    // Runtime is seeded once at handshake and then driven by a local 1-second timer.
    private func startRuntimeTimer() {
        runtimeTimer?.invalidate()
        runtimeTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.rawRunTimeSeconds += 1
            let v = self.rawRunTimeSeconds
            self.mcuRunTime = String(format: "%02d:%02d:%02d", v / 3600, (v % 3600) / 60, v % 60)
        }
    }

    // MARK: - Telemetry Reset

    private func resetTelemetry() {
        runtimeTimer?.invalidate()
        runtimeTimer = nil
        mcuRunTime = "--:--:--"
        mcuVersion = "--.--"
        mcuPackVoltage = "--.- V"
        mcuPackCurrent = "--.- A"
        mcuSOC = "--%"
        cellMin = "--.---- V"
        cellMax = "--.---- V"
        cellMean = "--.---- V"
        cellStdDev = "--.---- V"

        rawRunTimeSeconds = 0
        rawVersionData = (0, 0, 0)
        firmwareTooOld = false
        rawPackVoltage = 0.0
        rawPackCurrent = 0.0
        powerSamples.removeAll()
        currentSamples.removeAll()
        smoothedPowerKW = 0.0
        smoothedPackCurrent = 0.0
        rawSOCPercentage = 0
        rawCellMin = 0.0
        rawCellMax = 0.0
        rawCellMean = 0.0
        rawCellStdDev = 0.0
        rawMcuHighVoltageCutoff = 0.0
        rawMcuLowVoltageCutoff = 0.0
        rawMcuHighTemp = 0.0
        rawMcuLowTemp = 0.0
        rawPackCapacityKwh = 0.0
        rawCurrentKwh = 0.0
        rawVcuMotorRPM = 0.0
        rawVcuHighTemp = 0.0
        rawVcuLowTemp = 0.0

        alertGroundFault = 0
        alertHardware    = 0
        alertCCensus     = 0
        alertTCensus     = 0
        alertHVC         = 0
        alertLVC         = 0
        alertHiTemp      = 0
        alertLoTemp      = 0
        alertNotLocked   = 0

        isChargingAllowed = false
        isChargePlugConnected = false
        hasReceivedStatus = false
        scanTimedOut = false

        comboPIDAvailable = false
        comboFailureCount = 0
        multiFrameFallbackActive = false
        lastComboVoltage  = 0
        lastComboCurrent  = 0
        lastComboCellMin  = 0
        lastComboCellMax  = 0
        lastComboStatus   = 0
    }

    // MARK: - Connection Timeout

    private func armConnectTimeout() {
        connectTimeoutTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            print("[connect timeout] peripheral not responding after 10s — clearing saved UUID, falling back to scan")
            // Clear the stale UUID so the next scan goes through the full discovery path.
            // Cancel the pending connection before scanning; we guard against the
            // didDisconnectPeripheral → startScanning loop by clearing obdPeripheral first
            // so the disconnect handler's startScanning() call is a no-op here.
            UserDefaults.standard.removeObject(forKey: self.preferredPeripheralUUIDKey)
            if let p = self.obdPeripheral {
                self.obdPeripheral = nil
                self.centralManager?.cancelPeripheralConnection(p)
            } else {
                self.obdPeripheral = nil
            }
            DispatchQueue.main.async {
                self.isConnected = false
                self.logMessage("Connect timeout — retrying scan")
                self.startScanning()
            }
        }
        connectTimeoutTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: task)
    }

    // MARK: - CBCentralManagerDelegate

    public func centralManagerDidUpdateState(_ c: CBCentralManager) {
        DispatchQueue.main.async {
            if c.state == .poweredOn {
                self.startScanning()
            } else {
                self.scanTimeoutTask?.cancel()
                self.connectTimeoutTask?.cancel()
                self.connectionStatus = String(localized: "Bluetooth Off")
                self.isConnected = false
                self.isScanning = false
            }
        }
    }

    public func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard rssi.intValue >= rssiConnectThreshold else { return }

        // Update RSSI if already seen, otherwise add to candidate list.
        if let idx = candidatePeripherals.firstIndex(where: { $0.peripheral.identifier == p.identifier }) {
            candidatePeripherals[idx] = (p, rssi.intValue)
        } else {
            candidatePeripherals.append((p, rssi.intValue))
            logMessage("Candidate: \(p.name ?? p.identifier.uuidString) RSSI=\(rssi.intValue) dBm")
        }

        // Arm a one-shot selection timer the first time a candidate appears.
        // Keep scanning until it fires so nearby adapters (e.g. a neighbour's OBD dongle)
        // can be compared — we then connect to the strongest signal.
        guard selectionWorkItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.connectToBestCandidate(centralManager: c)
        }
        selectionWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: item)
    }

    private func connectToBestCandidate(centralManager: CBCentralManager) {
        scanTimeoutTask?.cancel()
        selectionWorkItem = nil
        guard let best = candidatePeripherals.max(by: { $0.rssi < $1.rssi }) else { return }
        if candidatePeripherals.count > 1 {
            let others = candidatePeripherals.filter { $0.peripheral.identifier != best.peripheral.identifier }
            print("[scan] \(candidatePeripherals.count) FFF0 adapters found — selecting RSSI \(best.rssi) dBm: \(best.peripheral.name ?? best.peripheral.identifier.uuidString)")
            for o in others {
                print("[scan] ignored RSSI \(o.rssi) dBm: \(o.peripheral.name ?? o.peripheral.identifier.uuidString)")
            }
        }
        candidatePeripherals = []
        centralManager.stopScan()
        obdPeripheral = best.peripheral
        best.peripheral.delegate = self
        DispatchQueue.main.async {
            self.isScanning = false
            self.connectionStatus = String(localized: "Connecting...")
        }
        centralManager.connect(best.peripheral, options: nil)
        armConnectTimeout()
    }

    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        connectTimeoutTask?.cancel()
        DispatchQueue.main.async {
            self.scanTimedOut = false
            // Stay disconnected until characteristics are confirmed — avoid showing
            // "Connected" while the service/characteristic discovery is still in flight.
            self.connectionStatus = String(localized: "Setting up…")
        }
        p.discoverServices([serialServiceUUID])
    }

    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        let reason = error?.localizedDescription ?? "unknown"
        print("[connect failed] \(reason) — clearing saved UUID, falling back to scan")
        // Saved UUID is stale — clear it so the next attempt does a full scan.
        UserDefaults.standard.removeObject(forKey: preferredPeripheralUUIDKey)
        obdPeripheral = nil
        DispatchQueue.main.async {
            self.isConnected = false
            self.logMessage("Connect failed: \(reason)")
            self.startScanning()
        }
    }

    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        stopAutomaticPolling()
        if isBurstTesting {
            isBurstTesting = false; burstStopRequested = false
            burstTimeoutWorkItem?.cancel(); burstTimeoutWorkItem = nil
            burstDurationWorkItem?.cancel(); burstDurationWorkItem = nil
            print("  [burst] interrupted by disconnect")
        }
        if isPollingMetricsRunning {
            isPollingMetricsRunning = false
            pollingMetricsDurationWorkItem?.cancel(); pollingMetricsDurationWorkItem = nil
            print("  [cadence] interrupted by disconnect")
        }
        currentInitStep = 0
        waitingForResponse = false
        responseTimeoutTask?.cancel()
        let reason = error?.localizedDescription ?? "clean disconnect"
        print("[disconnect] \(reason)")
        DispatchQueue.main.async {
            guard !self.isDemoModeActive else { return }
            self.connectionStatus = String(localized: "Disconnected")
            self.isConnected = false
            self.obdPeripheral = nil
            self.txCharacteristic = nil
            self.rxCharacteristic = nil
            self.resetTelemetry()
            self.logMessage("Disconnected: \(reason)")
            // Don't start a second scan if the connect-timeout handler already started one.
            if !self.isScanning {
                self.startScanning()
            }
        }
    }

    // MARK: - CBPeripheralDelegate

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        if let services = p.services {
            for s in services where s.uuid == serialServiceUUID {
                p.discoverCharacteristics([writeCharacteristicUUID, notifyCharacteristicUUID], for: s)
            }
        }
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard let characteristics = s.characteristics else { return }
        for ch in characteristics {
            if ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse) {
                self.txCharacteristic = ch
            }
            if ch.properties.contains(.notify) || ch.properties.contains(.read) {
                self.rxCharacteristic = ch
                p.setNotifyValue(true, for: ch)
            }
        }
        if txCharacteristic != nil && rxCharacteristic != nil {
            UserDefaults.standard.set(p.identifier.uuidString, forKey: preferredPeripheralUUIDKey)
            DispatchQueue.main.async {
                self.connectionStatus = String(localized: "Connected")
                self.isConnected = true
            }
            currentInitStep = 0
            advanceHandshake()
        }
    }

    public func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard ch.uuid == rxCharacteristic?.uuid,
              let data = ch.value,
              let fragment = String(data: data, encoding: .utf8)
        else { return }

        incomingBuffer += fragment

        // The ELM327 always terminates a complete response with ">". Waiting for ">" instead
        // of any "\r" ensures we don't process partial multi-line responses prematurely.
        guard incomingBuffer.contains(">") else { return }

        let res = incomingBuffer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        incomingBuffer = ""
        guard !res.isEmpty else { return }

        // Response received — clear the gate and cancel the safety timeout.
        waitingForResponse = false
        responseTimeoutTask?.cancel()

        if !isBurstTesting { logMessage("Received: \(res)") }

        // "STOPPED" means the adapter interrupted its CAN bus search because a new command
        // arrived before it finished. The adapter is now idle and ready for the next command.
        if res.contains("STOPPED") {
            waitingForResponse = false
            responseTimeoutTask?.cancel()
            if currentInitStep < 8 { advanceHandshake() }
            else { pollingWatchdog?.cancel(); sendNextPollingCommand() }
            return
        }

        if currentInitStep < 8 && (res.contains("OK") || res.contains("ELM327")) {
            waitingForResponse = false
            responseTimeoutTask?.cancel()
            advanceHandshake()
            return
        }

        // ELM327 adapter/bus error responses — advance the chain immediately
        // rather than stalling until the 2s watchdog fires.
        // During handshake (steps 7-10 are PID requests) NO DATA is especially
        // dangerous: the polling watchdog isn't running yet, so a stall is permanent.
        let isELMError = res.hasPrefix("?") ||
            res.contains("NO DATA") ||
            res.contains("UNABLE TO CONNECT") ||
            res.contains("CAN ERROR") ||
            res.contains("DATA ERROR") ||
            res.contains("BUFFER FULL") ||
            res.contains("FB ERROR") ||
            res.contains("BUS INIT")
        if isELMError {
            let trimmed = res.trimmingCharacters(in: .whitespacesAndNewlines)
            print("[elm error] step=\(currentInitStep) '\(trimmed)'")
            logMessage("[elm] \(trimmed)")
            if currentInitStep < 15 {
                advanceHandshake()
            } else {
                pollingWatchdog?.cancel()
                sendNextPollingCommand()
            }
            return
        }

        let clean = res
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: ">", with: "")
        parseCANResponse(clean)

        waitingForResponse = false
        responseTimeoutTask?.cancel()
        if !isBurstTesting {
            pollingWatchdog?.cancel()
            sendNextPollingCommand()
        }
    }

    // MARK: - CAN Response Parsing

    /// Decodes the 16-bit BMS fault word into the individual alert flags.
    private func applyStatusWord(_ status16: Int) {
        alertGroundFault  = (status16 & MCUConstants.AlertMask.groundFault)  != 0 ? 1 : 0
        alertHardware     = (status16 & MCUConstants.AlertMask.hardware)     != 0 ? 1 : 0
        alertCCensus      = (status16 & MCUConstants.AlertMask.cCensus)      != 0 ? 1 : 0
        alertTCensus      = (status16 & MCUConstants.AlertMask.tCensus)      != 0 ? 1 : 0
        alertHVC          = (status16 & MCUConstants.AlertMask.hvc)          != 0 ? 1 : 0
        alertLVC          = (status16 & MCUConstants.AlertMask.lvc)          != 0 ? 1 : 0
        alertHiTemp       = (status16 & MCUConstants.AlertMask.hiTemp)       != 0 ? 1 : 0
        alertLoTemp       = (status16 & MCUConstants.AlertMask.loTemp)       != 0 ? 1 : 0
        alertNotLocked    = (status16 & MCUConstants.AlertMask.notLocked)    != 0 ? 1 : 0
        hasReceivedStatus = true
    }


    internal func parseCANResponse(_ clean: String) {
        let getVal = { (sub: String) -> Int? in
            guard let r = clean.range(of: sub),
                  clean.count >= r.upperBound.utf16Offset(in: clean) + 4
            else { return nil }
            let a = String(clean[r.upperBound..<clean.index(r.upperBound, offsetBy: 2)])
            let b = String(clean[clean.index(r.upperBound, offsetBy: 2)..<clean.index(r.upperBound, offsetBy: 4)])
            return (Int(b, radix: 16) ?? 0) * 256 + (Int(a, radix: 16) ?? 0)
        }

        if let v = getVal(mcuRunTimeResp) {
            self.rawRunTimeSeconds = v
            self.mcuRunTime = String(format: "%02d:%02d:%02d", v / 3600, (v % 3600) / 60, v % 60)
            self.startRuntimeTimer()
            if currentInitStep == 13 { advanceHandshake() }
        }

        if let r = clean.range(of: mcuVersionResp),
           clean.distance(from: r.upperBound, to: clean.endIndex) >= 4 {
            let idx0 = r.upperBound
            let idx2 = clean.index(idx0, offsetBy: 2)
            let idx4 = clean.index(idx0, offsetBy: 4)
            if let b0 = Int(String(clean[idx0..<idx2]), radix: 16),
               let b1 = Int(String(clean[idx2..<idx4]), radix: 16) {
                let major = (b0 >> 4) & 0xF
                let minor = b0 & 0xF
                let patch = b1
                let tooOld = (major, minor, patch) < (MCUConstants.minimumFirmwareMajor, MCUConstants.minimumFirmwareMinor, MCUConstants.minimumFirmwarePatch)
                self.rawVersionData = (major: major, minor: minor, patch: patch)
                self.firmwareTooOld = tooOld
                self.mcuVersion = "V\(major).\(minor).\(patch)"
                if currentInitStep == 7 { advanceHandshake() }
            }
        }

        if let v = getVal(mcuPackVoltResp) {
            self.rawPackVoltage = Double(v) * 0.1
            self.mcuPackVoltage = String(format: "%.1f V", self.rawPackVoltage)
        }

        if let v = getVal(mcPackCurResp) {
            self.rawPackCurrent = Double(Int(Int16(bitPattern: UInt16(v)))) * 0.1
            self.mcuPackCurrent = String(format: "%.1f A", self.rawPackCurrent)
            recordPowerSample()
            if isBurstTesting {
                burstReplyCount += 1
                if burstReplyCount % 100 == 0 { printBurstProgress() }
                burstTimeoutWorkItem?.cancel()
                sendBurstCommand()
            }
        }

        if let r = clean.range(of: mcuSocResp),
           let soc = Int(clean[r.upperBound..<clean.index(r.upperBound, offsetBy: 2)], radix: 16) {
            self.rawSOCPercentage = min(soc, 100)
            self.mcuSOC = "\(self.rawSOCPercentage)%"
            if currentInitStep == 11 { advanceHandshake() }
        }

        if let r = clean.range(of: self.mcuStatusResp),
           let status16 = Int(String(clean[r.upperBound..<clean.index(r.upperBound, offsetBy: 4)]), radix: 16) {
            applyStatusWord(status16)
        }

        for did in [mcuCellMinResp, mcuCellMaxResp, mcuCellAvgResp, mcuStdDevResp] {
            if let v = getVal(did) {
                let cellValue = Double(v) * 0.0001
                let strFormat = String(format: "%.4f V", cellValue)
                if      did == mcuCellMinResp { self.rawCellMin    = cellValue; self.cellMin    = strFormat }
                else if did == mcuCellMaxResp { self.rawCellMax    = cellValue; self.cellMax    = strFormat }
                else if did == mcuCellAvgResp { self.rawCellMean   = cellValue; self.cellMean   = strFormat }
                else if did == mcuStdDevResp  { self.rawCellStdDev = cellValue; self.cellStdDev = strFormat }
            }
        }

        for did in [mcuHvcResp, mcuLvcResp] {
            if let v = getVal(did) {
                let vcoValue = Double(v) * 0.0001
                if did == mcuHvcResp {
                    self.rawMcuHighVoltageCutoff = vcoValue
                    if self.currentInitStep == 8 { self.advanceHandshake() }
                } else if did == mcuLvcResp {
                    self.rawMcuLowVoltageCutoff = vcoValue
                    if self.currentInitStep == 9 { self.advanceHandshake() }
                }
            }
        }

        if let r = clean.range(of: mcuTempResp),
           clean.distance(from: r.upperBound, to: clean.endIndex) >= 4,
           let byteA = UInt8(String(clean[r.upperBound..<clean.index(r.upperBound, offsetBy: 2)]), radix: 16),
           let byteB = UInt8(String(clean[clean.index(r.upperBound, offsetBy: 2)..<clean.index(r.upperBound, offsetBy: 4)]), radix: 16) {
            self.rawMcuHighTemp = Double(Int8(bitPattern: byteA))
            self.rawMcuLowTemp  = Double(Int8(bitPattern: byteB))
            if currentInitStep == 14 { advanceHandshake() }
        }

        if let v = getVal(mcuMaxKwhResp) {
            self.rawPackCapacityKwh = Double(v) * 0.1
            if self.currentInitStep == 10 { self.advanceHandshake() }
        }

        if let v = getVal(mcuCurKwhResp) {
            self.rawCurrentKwh = Double(v) * 0.1
            if currentInitStep == 12 { advanceHandshake() }
        }

        // DD 90 Combo PID — multi-frame, AT H0. The ELM327 prints a byte count ("00D" = 13) and numbered
        // lines. After whitespace removal a good reply is exactly:
        //     00D0:62DD90<3 data bytes>1:<7 data bytes>
        // and may be followed by extra "n:" lines (seen when a stray duplicate Consecutive Frame arrives).
        // The structure is matched strictly: bench traces showed replies where stray frames interleaved a
        // second "00D"/First Frame into the text, and a loose parse turned those bytes into false alerts
        // and wrong values. Anything that does not match exactly is ignored.
        if clean.contains(mcuComboResp) { comboReplySeq += 1 }
        let comboFrame = "00D0:62DD90[0-9A-F]{6}1:[0-9A-F]{14}(?=$|[0-9A-F]:)"
        if let m = clean.range(of: comboFrame, options: .regularExpression) {
            let frame = String(clean[m])                                  // 5 + 6 + 6 + 2 + 14 = 33 chars
            let data = String(frame.dropFirst(11).prefix(6)) + String(frame.dropFirst(19).prefix(14))
            let hexAt = { (offset: Int) -> UInt8? in
                let s = data.index(data.startIndex, offsetBy: offset)
                let e = data.index(s, offsetBy: 2)
                return UInt8(String(data[s..<e]), radix: 16)
            }
            if let d0 = hexAt(0),  let d1 = hexAt(2),
               let d2 = hexAt(4),  let d3 = hexAt(6),
               let d4 = hexAt(8),  let d5 = hexAt(10),
               let d6 = hexAt(12), let d7 = hexAt(14),
               let d8 = hexAt(16), let d9 = hexAt(18) {
                self.lastComboVoltage = Double(Int(Int16(bitPattern: UInt16(d0) | (UInt16(d1) << 8)))) * 0.1
                self.lastComboCurrent = Double(Int(Int16(bitPattern: UInt16(d2) | (UInt16(d3) << 8)))) * 0.1
                self.lastComboCellMin = Double(UInt16(d4) | (UInt16(d5) << 8)) * 0.0001
                self.lastComboCellMax = Double(UInt16(d6) | (UInt16(d7) << 8)) * 0.0001
                self.lastComboStatus  = Int(UInt16(d8) | (UInt16(d9) << 8))
                self.comboPIDAvailable = true
                self.comboFailureCount = 0

                // The combo reply refreshes the same values the individual PIDs do.
                self.rawPackVoltage = self.lastComboVoltage
                self.mcuPackVoltage = String(format: "%.1f V", self.rawPackVoltage)
                self.rawPackCurrent = self.lastComboCurrent
                self.mcuPackCurrent = String(format: "%.1f A", self.rawPackCurrent)
                self.recordPowerSample()
                self.rawCellMin = self.lastComboCellMin
                self.cellMin    = String(format: "%.4f V", self.rawCellMin)
                self.rawCellMax = self.lastComboCellMax
                self.cellMax    = String(format: "%.4f V", self.rawCellMax)
                self.applyStatusWord(self.lastComboStatus)
            }
        } else if clean.range(of: "00D0:62DD90[0-9A-F]{6}$", options: .regularExpression) != nil {
            // First Frame only: the Consecutive Frame never arrived (some adapters do not send the
            // Flow Control frame). After several in a row, fall back to the individual PIDs.
            comboFailureCount += 1
            if comboFailureCount >= MCUConstants.comboFailureLimit && !multiFrameFallbackActive {
                multiFrameFallbackActive = true
                print("[combo] \(comboFailureCount) incomplete DD 90 replies in a row — adapter is not completing multi-frame replies; falling back to individual-PID polling")
                logMessage("Adapter not completing multi-frame replies — using individual PIDs")
            }
        } else if clean.contains(mcuComboResp) {
            // A DD 90 reply that is neither complete nor a plain First Frame (stray or interleaved frames
            // on the bus). Ignore it; it is not evidence of an adapter that cannot do multi-frame.
            #if DEBUG
            print("[combo] malformed reply ignored (DD 90 reply #\(comboReplySeq)): \(clean)")
            #endif
        }
    }
}
