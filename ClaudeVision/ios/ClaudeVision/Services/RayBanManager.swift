import Foundation
import Combine
import UIKit
import MWDATCore
import MWDATCamera

@MainActor
class RayBanManager: NSObject, ObservableObject, FrameSource {

    // MARK: - FrameSource Protocol

    @Published var latestFrame: Data?
    @Published var latestImage: UIImage?
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var connectionStatus: FrameSourceStatus = .disconnected
    @Published var frameCount: Int = 0

    let sourceType: FrameSourceType = .rayBan

    // MARK: - State

    @Published var glassesName: String = "Not Connected"
    @Published var hasActiveDevice: Bool = false
    @Published var registrationState: String = "unregistered"
    @Published var isRegistered: Bool = false

    // DAT SDK
    private var deviceSession: DeviceSession?
    private var camera: MWDATCamera.Camera?
    private var deviceSelector: AutoDeviceSelector?
    private var sessionStateToken: AnyListenerToken?
    private var sessionErrorToken: AnyListenerToken?
    private var stateToken: AnyListenerToken?
    private var frameToken: AnyListenerToken?
    private var errorToken: AnyListenerToken?
    private var deviceMonitorTask: Task<Void, Never>?
    private var diagnosticsTask: Task<Void, Never>?
    private var lastSessionState = "–"
    private var lastStreamState = "–"
    private var registrationTask: Task<Void, Never>?

    private var frameInterval: TimeInterval = 1.0
    private var jpegQuality: CGFloat = 0.5
    private var lastCaptureTime: Date = .distantPast

    // MARK: - Configuration

    func configure(frameInterval: TimeInterval = 1.0, jpegQuality: CGFloat = 0.5) {
        self.frameInterval = frameInterval
        self.jpegQuality = jpegQuality
    }

    // MARK: - Registration (MUST complete before streaming)

    func startMonitoringRegistration() {
        let wearables = Wearables.shared
        registrationTask = Task { @MainActor in
            for await state in wearables.registrationStateStream() {
                switch state {
                case .registered:
                    self.registrationState = "registered"
                    self.isRegistered = true
                    print("[RayBan] Registration complete")
                case .registering:
                    self.registrationState = "registering"
                    print("[RayBan] Registration in progress...")
                case .available, .unavailable:
                    self.registrationState = "unregistered"
                    self.isRegistered = false
                    print("[RayBan] Not registered")
                @unknown default:
                    break
                }
            }
        }

        // Check current state
        let currentState = wearables.registrationState
        switch currentState {
        case .registered:
            isRegistered = true
            registrationState = "registered"
        case .registering:
            registrationState = "registering"
        case .available, .unavailable:
            registrationState = "unregistered"
        @unknown default:
            break
        }
    }

    func register() async {
        guard !isRegistered else {
            print("[RayBan] Already registered")
            return
        }

        do {
            print("[RayBan] Starting registration with Meta AI...")
            connectionStatus = .connecting
            try await Wearables.shared.startRegistration()
        } catch {
            print("[RayBan] Registration error: \(error)")
            connectionStatus = .error("Registration failed: \(error.localizedDescription)")
        }
    }

    // MARK: - FrameSource Implementation (DAT SDK 1.x: DeviceSession -> Camera -> Stream)

    func start() throws {
        guard !isRunning, deviceSession == nil else { return }

        let currentState = Wearables.shared.registrationState
        if currentState == .registered {
            isRegistered = true
            registrationState = "registered"
        }
        guard isRegistered else {
            print("[RayBan] Not registered (state: \(currentState)) — starting registration first")
            connectionStatus = .error("Tap 'Connect Glasses' in Settings to register with Meta AI first")
            Task { await register() }
            return
        }

        connectionStatus = .connecting
        print("[RayBan] Creating device session...")

        let wearables = Wearables.shared
        let selector = AutoDeviceSelector(wearables: wearables)
        self.deviceSelector = selector
        startDiagnostics()

        deviceMonitorTask = Task { @MainActor in
            for await device in selector.activeDeviceStream() {
                self.hasActiveDevice = device != nil
                self.glassesName = device != nil ? "Ray-Ban Meta" : "No Device"
                print("[RayBan] Active device: \(device != nil)")
                if device != nil && self.deviceSession == nil {
                    self.createAndStartSession()
                } else if device == nil && self.deviceSession == nil {
                    self.connectionStatus = .connecting
                }
            }
        }

        if selector.activeDevice != nil {
            createAndStartSession()
        } else {
            print("[RayBan] Waiting for glasses to become available...")
            connectionStatus = .connecting
        }
    }

    private func createAndStartSession() {
        guard deviceSession == nil, let selector = deviceSelector else { return }
        do throws(DeviceSessionError) {
            let session = try Wearables.shared.createSession(deviceSelector: selector)
            self.deviceSession = session
            sessionStateToken = session.statePublisher.listen { [weak self] state in
                Task { @MainActor [weak self] in self?.handleSessionState(state) }
            }
            sessionErrorToken = session.errorPublisher.listen { [weak self] error in
                Task { @MainActor [weak self] in
                    print("[RayBan] Session error: \(error)")
                    self?.connectionStatus = .error("Glasses session: \(error.description)")
                }
            }
            try session.start()
        } catch {
            print("[RayBan] createSession/start failed: \(error)")
            deviceSession = nil
            if error == .noEligibleDevice {
                // Keep waiting: the device monitor retries when glasses become active.
                connectionStatus = .error("Venter på brillerne – tag dem på og tjek at de er forbundet i Meta AI.")
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard let self, self.deviceSelector != nil, self.deviceSession == nil else { return }
                    self.createAndStartSession()
                }
            } else {
                connectionStatus = .error("Glasses session failed: \(error.description)")
            }
        }
    }

    private func startDiagnostics() {
        diagnosticsTask?.cancel()
        diagnosticsTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.updateDiagnostics()
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func updateDiagnostics() {
        let w = Wearables.shared
        let ids = w.devices
        var parts: [String] = ["reg=\(w.registrationState.description)", "enheder=\(ids.count)"]
        for id in ids.prefix(2) {
            if let d = w.deviceForIdentifier(id) {
                parts.append("\(d.nameOrId()): link=\(d.linkState) kompat=\(d.compatibility()) på=\(d.donState) hængsler=\(d.hingeState)")
            }
        }
        parts.append("aktiv=\(deviceSelector?.activeDevice != nil ? "ja" : "nej")")
        parts.append("session=\(lastSessionState)")
        parts.append("stream=\(lastStreamState)")
        let text = parts.joined(separator: " | ")
        FrameSourceStatus.detail = text
        if case .connecting = connectionStatus {
            connectionStatus = .disconnected
            connectionStatus = .connecting  // re-publish so the label refreshes
        }
        print("[RayBan] diag: \(text)")
    }

    private func handleSessionState(_ state: DeviceSessionState) {
        lastSessionState = "\(state)"
        print("[RayBan] Session state: \(state)")
        switch state {
        case .started:
            if camera == nil { Task { await self.beginCameraStream() } }
        case .stopped:
            stateToken = nil; frameToken = nil; errorToken = nil
            sessionStateToken = nil; sessionErrorToken = nil
            camera = nil
            deviceSession = nil
            isRunning = false
            connectionStatus = hasActiveDevice ? .connecting : .disconnected
        case .paused, .starting, .stopping, .idle:
            if !isRunning { connectionStatus = .connecting }
        @unknown default:
            break
        }
    }

    private func beginCameraStream() async {
        guard let session = deviceSession, session.state == .started, camera == nil else { return }
        let wearables = Wearables.shared
        do {
            var status = try await wearables.checkPermissionStatus(.camera)
            if status != .granted {
                print("[RayBan] Requesting camera permission (opens Meta AI)...")
                status = try await wearables.requestPermission(.camera)
            }
            guard status == .granted else {
                connectionStatus = .error("Camera permission denied. Grant it in the Meta AI app.")
                return
            }
        } catch {
            print("[RayBan] Permission error: \(error) — trying anyway (Developer Mode)")
        }

        guard let session = deviceSession, session.state == .started, camera == nil else { return }
        let config = StreamConfiguration(videoCodec: .raw, resolution: .high, frameRate: 30)
        do throws(DeviceSessionError) {
            guard let newCamera = try session.addCamera(config: config) else {
                connectionStatus = .error("Couldn't create the glasses camera. Try again.")
                return
            }
            camera = newCamera
            let stream = newCamera.stream

            stateToken = stream.statePublisher.listen { [weak self] (state: StreamState) in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    print("[RayBan] Stream state: \(state)")
                    self.lastStreamState = "\(state)"
                    switch state {
                    case .streaming:
                        self.isRunning = true
                        self.connectionStatus = .connected
                    case .stopped:
                        self.isRunning = false
                        self.camera = nil
                        if self.deviceSession != nil { self.connectionStatus = .connecting }
                    case .waitingForDevice, .starting, .stopping, .paused:
                        self.connectionStatus = .connecting
                    @unknown default:
                        break
                    }
                }
            }

            frameToken = stream.videoFramePublisher.listen { [weak self] (videoFrame: VideoFrame) in
                guard let uiImage = videoFrame.makeUIImage() else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.latestImage = uiImage
                    self.frameCount += 1
                    let now = Date()
                    if now.timeIntervalSince(self.lastCaptureTime) >= self.frameInterval {
                        self.lastCaptureTime = now
                        if let jpegData = uiImage.jpegData(compressionQuality: self.jpegQuality) {
                            self.latestFrame = jpegData
                        }
                    }
                }
            }

            errorToken = stream.errorPublisher.listen { [weak self] (error: StreamError) in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let msg = self.formatError(error)
                    print("[RayBan] Stream error: \(msg)")
                    self.connectionStatus = .error(msg)
                }
            }

            stream.start()
        } catch {
            print("[RayBan] addCamera failed: \(error)")
            connectionStatus = .error("Glasses camera failed: \(error.description)")
        }
    }

    private func cleanupSession() {
        stateToken = nil
        frameToken = nil
        errorToken = nil
        sessionStateToken = nil
        sessionErrorToken = nil
        camera = nil
        deviceSession = nil
        deviceMonitorTask?.cancel()
        deviceMonitorTask = nil
        deviceSelector = nil
        isRunning = false
    }

    func stop() {
        diagnosticsTask?.cancel()
        diagnosticsTask = nil
        FrameSourceStatus.detail = ""
        lastSessionState = "–"
        lastStreamState = "–"
        camera?.stop()
        deviceSession?.stop()
        cleanupSession()
        connectionStatus = .disconnected
        latestFrame = nil
        latestImage = nil
        glassesName = "Not Connected"
        hasActiveDevice = false
    }

    func consumeFrame() -> Data? {
        return latestFrame
    }

    func cleanup() {
        stop()
        registrationTask?.cancel()
        registrationTask = nil
    }

    // MARK: - Error Formatting

    private func formatError(_ error: StreamError) -> String {
        switch error {
        case .deviceNotFound: return "Glasses not found. Power on and open hinges."
        case .deviceNotConnected: return "Glasses disconnected. Check Bluetooth."
        case .permissionDenied: return "Camera permission denied. Grant in Meta AI app Settings."
        case .hingesClosed: return "Open the glasses hinges (wear them) to stream."
        case .thermalHot: return "Glasses too hot. Streaming paused."
        case .batteryLow: return "Glasses battery low."
        case .peakPowerLimit: return "Glasses at power limit. Try again shortly."
        case .timeout: return "Connection timed out. Try again."
        case .videoStreamingError, .audioStreamingError: return "Video stream failed. Try again."
        case .photoCaptureFailed: return "Photo capture failed."
        case .internalError: return "Internal SDK error. Restart app."
        @unknown default: return "Glasses error: \(error.description)"
        }
    }
}
