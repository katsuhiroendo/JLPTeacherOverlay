import AVFoundation
import CoreVideo

/// Owns the capture session for the built-in camera. Frames arrive on `videoQueue`; nothing is recorded or sent.
final class CameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum CameraError: LocalizedError {
        case denied, restricted, noCamera, cannotAddInput(String), cannotAddOutput
        var errorDescription: String? {
            switch self {
            case .denied: return "カメラの使用が許可されていません。システム設定 › プライバシーとセキュリティ › カメラ で「JLP Teacher Overlay」をオンにしてください。"
            case .restricted: return "このMacではカメラの使用が制限されています（管理者の設定）。"
            case .noCamera: return "内蔵カメラが見つかりません。"
            case .cannotAddInput(let why): return "カメラを開けませんでした：\(why)"
            case .cannotAddOutput: return "カメラの映像を受け取れませんでした。"
            }
        }
    }

    /// Called on `videoQueue` for every frame.
    var onFrame: ((CVPixelBuffer, CMTime) -> Void)?
    /// Called on the main queue when the session stops by itself (error, interruption, camera taken away).
    var onStoppedUnexpectedly: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "overlay.camera.session")
    let videoQueue = DispatchQueue(label: "overlay.camera.video", qos: .userInteractive)
    private var configured = false
    private(set) var deviceName = ""
    private var observers: [NSObjectProtocol] = []

    var isRunning: Bool { session.isRunning }

    static func requestAccess() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .video) { return }
            throw CameraError.denied
        case .denied: throw CameraError.denied
        case .restricted: throw CameraError.restricted
        @unknown default: throw CameraError.denied
        }
    }

    /// Prefers the built-in camera; falls back to any camera (e.g. Continuity) only when there is none.
    private static func findCamera() -> AVCaptureDevice? {
        var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
        if #available(macOS 14.0, *) { types += [.external, .continuityCamera] }
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
        return found.first { $0.deviceType == .builtInWideAngleCamera } ?? found.first
    }

    func start() async throws {
        try await Self.requestAccess()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            sessionQueue.async {
                do {
                    if !self.configured { try self.configure() }
                    if !self.session.isRunning { self.session.startRunning() }
                    c.resume()
                } catch { c.resume(throwing: error) }
            }
        }
    }

    func stop() {
        sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    /// Blocks until the camera is off (used when the app quits or the Mac sleeps).
    func stopAndWait() {
        sessionQueue.sync { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func configure() throws {
        guard let device = Self.findCamera() else { throw CameraError.noCamera }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        let input: AVCaptureDeviceInput
        do { input = try AVCaptureDeviceInput(device: device) } catch {
            throw CameraError.cannotAddInput(error.localizedDescription)
        }
        guard session.canAddInput(input) else { throw CameraError.cannotAddInput("入力を追加できません") }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true   // never queue up: keeps latency and load low
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else { throw CameraError.cannotAddOutput }
        session.addOutput(output)
        deviceName = device.localizedName
        configured = true

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            let err = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            self?.onStoppedUnexpectedly?("カメラでエラーが起きました：\(err?.localizedDescription ?? "不明")")
        })
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            self?.onStoppedUnexpectedly?("カメラが中断されました（他のアプリが使用中の可能性があります）。")
        })
        observers.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: .main) { [weak self] _ in
            self?.onStoppedUnexpectedly?("カメラが外されました。")
        })
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(pixels, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }
}
