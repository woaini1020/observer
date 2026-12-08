import UIKit
import AVFoundation

/// 取景 + 参数 + 悬浮层的统一状态机
final class ObserverEngine: NSObject {

    static let shared = ObserverEngine()

    // MARK: 会话
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "observer.session.queue")
    private let photoOutput = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var configured = false
    private var activeGrabber: PhotoGrabber?
    private(set) var previewLayer: AVCaptureVideoPreviewLayer?

    // MARK: 参数
    private(set) var zoom: CGFloat = 1.0
    private(set) var torchOn = false
    var showCrosshair = true
    var showGrid = false
    var showRuler = false
    var overlayEnabled = true
    var passthrough = true
    var autoCalibrate = false

    // MARK: 悬浮层
    private var overlayWindow: OverlayWindow?
    private weak var windowScene: UIWindowScene?

    // MARK: - 生命周期

    func attach(windowScene: UIWindowScene) {
        self.windowScene = windowScene
    }

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self = self, granted else { return }
            self.sessionQueue.async {
                if !self.configured {
                    self.configure()
                }
                if !self.session.isRunning {
                    self.session.startRunning()
                }
            }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func configure() {
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { return }
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080
        if let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) {
            session.addInput(input)
        }
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        session.commitConfiguration()
        device = dev
        configured = true
        DispatchQueue.main.async {
            if self.previewLayer == nil {
                let layer = AVCaptureVideoPreviewLayer(session: self.session)
                layer.videoGravity = .resizeAspectFill
                self.previewLayer = layer
            }
        }
    }

    // MARK: - 变焦 / 手电

    func setZoom(_ value: CGFloat) {
        zoom = max(1.0, min(value, 8.0))
        guard let dev = device else { return }
        if (try? dev.lockForConfiguration()) != nil {
            let cap = min(dev.activeFormat.videoMaxZoomFactor, 8.0)
            dev.videoZoomFactor = max(1.0, min(zoom, cap))
            dev.unlockForConfiguration()
        }
    }

    @discardableResult
    func toggleTorch() -> Bool {
        guard let dev = device, dev.hasTorch else { return false }
        if (try? dev.lockForConfiguration()) != nil {
            defer { dev.unlockForConfiguration() }
            if dev.torchMode == .on {
                dev.torchMode = .off
                torchOn = false
            } else {
                do {
                    try dev.setTorchModeOn(level: 0.7)
                    torchOn = true
                } catch {
                    torchOn = false
                }
            }
        }
        return torchOn
    }

    // MARK: - 定格

    func grabFrame(completion: @escaping (UIImage?) -> Void) {
        guard session.isRunning, session.outputs.contains(photoOutput) else {
            completion(nil)
            return
        }
        let settings = AVCapturePhotoSettings()
        settings.flashMode = .off
        let grabber = PhotoGrabber(completion: completion)
        activeGrabber = grabber
        photoOutput.capturePhoto(with: settings, delegate: grabber)
    }

    // MARK: - 悬浮层

    func applyOverlay() {
        guard let scene = windowScene else { return }
        if overlayEnabled {
            if overlayWindow == nil {
                let win = OverlayWindow(windowScene: scene)
                win.rootViewController = OverlayController(engine: self)
                overlayWindow = win
            }
            overlayWindow?.isUserInteractionEnabled = !passthrough
            overlayWindow?.isHidden = false
            overlayWindow?.setNeedsLayout()
        } else {
            overlayWindow?.isHidden = true
        }
    }

    // MARK: - 本地参数

    private enum Key {
        static let crosshair = "observer.crosshair"
        static let grid = "observer.grid"
        static let ruler = "observer.ruler"
        static let overlay = "observer.overlay"
        static let passthrough = "observer.passthrough"
        static let zoom = "observer.zoom"
    }

    func loadSettings() {
        let d = UserDefaults.standard
        showCrosshair = d.object(forKey: Key.crosshair) as? Bool ?? true
        showGrid = d.object(forKey: Key.grid) as? Bool ?? false
        showRuler = d.object(forKey: Key.ruler) as? Bool ?? false
        overlayEnabled = d.object(forKey: Key.overlay) as? Bool ?? true
        passthrough = d.object(forKey: Key.passthrough) as? Bool ?? true
        let z = d.double(forKey: Key.zoom)
        zoom = z > 0 ? CGFloat(z) : 1.0
    }

    func saveSettings() {
        let d = UserDefaults.standard
        d.set(showCrosshair, forKey: Key.crosshair)
        d.set(showGrid, forKey: Key.grid)
        d.set(showRuler, forKey: Key.ruler)
        d.set(overlayEnabled, forKey: Key.overlay)
        d.set(passthrough, forKey: Key.passthrough)
        d.set(Double(zoom), forKey: Key.zoom)
    }
}

/// 单帧抓取回调（定格用）
final class PhotoGrabber: NSObject, AVCapturePhotoCaptureDelegate {
    private let completion: (UIImage?) -> Void

    init(completion: @escaping (UIImage?) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        var image: UIImage?
        if let data = photo.fileDataRepresentation() {
            image = UIImage(data: data)
        }
        completion(image)
    }
}
