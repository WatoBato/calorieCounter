@preconcurrency import AVFoundation
import CalorieCore
import SwiftUI

/// The back camera: what it sees, the photos it takes and the barcodes in front of it.
@Observable
final class Camera: NSObject {
    private(set) var isRefused = false
    /// The barcode in view, while `scansBarcodes` is on.
    private(set) var barcode: Barcode?
    /// Stands in for the camera on the simulator, in debug builds.
    private(set) var sample: UIImage?
    var scansBarcodes = false
    var usesFlash = false

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let codes = AVCaptureMetadataOutput()
    /// Everything slow happens here, one after the other. Shared, so that a camera has stopped before the next one starts.
    private static let queue = DispatchQueue(label: "camera")
    @ObservationIgnored private var device: AVCaptureDevice?
    @ObservationIgnored private var level: AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var seesBarcode = false
    @ObservationIgnored private var taking: CheckedContinuation<Data?, Never>?

    /// Asks for access the first time.
    func start() async {
        if device == nil { await setUp() }
        guard device != nil, !Task.isCancelled else { return }
        // A barcode still in view from before stays known, or it would open again by itself. One that is gone can be scanned again.
        seesBarcode = false
        await run()
        try? await Task.sleep(for: .seconds(2))
        if !seesBarcode { barcode = nil }
    }

    func stop() {
        Self.queue.async { [session] in session.stopRunning() }
    }

    /// Comes back when the camera runs, or can't, as during a video call.
    private func run() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Self.queue.async { [session] in
                session.startRunning()
                done.resume()
            }
        }
    }

    private func setUp() async {
        // The first one there is. Those with more lenses switch by themselves for food and barcodes up close.
        let kinds: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera]
        guard let found = AVCaptureDevice.DiscoverySession(deviceTypes: kinds, mediaType: .video, position: .back).devices.first else {
            #if DEBUG
            sample = Self.sampleTable()
            #endif
            return
        }
        isRefused = await !AVCaptureDevice.requestAccess(for: .video)
        guard !isRefused, device == nil else { return }
        device = found
        level = AVCaptureDevice.RotationCoordinator(device: found, previewLayer: nil)
        codes.setMetadataObjectsDelegate(self, queue: Self.queue)
        Self.queue.async { [session, output, codes] in
            session.beginConfiguration()
            session.sessionPreset = .photo
            if let input = try? AVCaptureDeviceInput(device: found), session.canAddInput(input) { session.addInput(input) }
            if session.canAddOutput(output) { session.addOutput(output) }
            if session.canAddOutput(codes) { session.addOutput(codes) }
            let wanted: [AVMetadataObject.ObjectType] = [.ean13, .ean8, .upce, .itf14]
            codes.metadataObjectTypes = wanted.filter { codes.availableMetadataObjectTypes.contains($0) }
            // The picture is wider than the screen, and a barcode past its sides must not open. The sensor's y runs across the phone.
            codes.rectOfInterest = CGRect(x: 0, y: 0.2, width: 1, height: 0.6)
            session.commitConfiguration()
            found.adjust { $0.videoZoomFactor = $0.plainZoom }
        }
    }

    /// Nil when the camera could not take it.
    func takePhoto() async -> Shot? {
        if let sample { return await Shot(sample.jpegData(compressionQuality: 0.9) ?? Data()) }
        // An early tap waits for the camera to start. One that broke down starts again.
        await run()
        guard taking == nil, session.isRunning, let connection = output.connection(with: .video), connection.isActive else { return nil }
        if let angle = level?.videoRotationAngleForHorizonLevelCapture, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        let settings = AVCapturePhotoSettings()
        if usesFlash, output.supportedFlashModes.contains(.on) { settings.flashMode = .on }
        let picture: Data? = await withCheckedContinuation { continuation in
            taking = continuation
            output.capturePhoto(with: settings, delegate: self)
        }
        guard let picture else { return nil }
        return await Shot(picture)
    }

    /// `point` runs from 0, 0 to 1, 1 on the camera's own sensor.
    func focus(at point: CGPoint) {
        device?.adjust { device in
            if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusPointOfInterest = point
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposurePointOfInterestSupported, device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposurePointOfInterest = point
                device.exposureMode = .continuousAutoExposure
            }
        }
    }

    func zoom(by scale: CGFloat) {
        device?.adjust { device in
            let most = min(device.plainZoom * 5, device.maxAvailableVideoZoomFactor)
            device.videoZoomFactor = min(most, max(device.minAvailableVideoZoomFactor, device.videoZoomFactor * scale))
        }
    }

    private func finish(_ picture: Data?) {
        taking?.resume(returning: picture)
        taking = nil
    }

    private func see(_ texts: [String]) {
        let seen = scansBarcodes ? texts.compactMap { Barcode($0) }.first : nil
        seesBarcode = seen != nil
        if seen != barcode { barcode = seen }
    }
}

extension Camera: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let picture = photo.fileDataRepresentation()
        Task { @MainActor in finish(picture) }
    }

    /// Comes last, and alone when there is no photo.
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?
    ) {
        if error != nil { Task { @MainActor in finish(nil) } }
    }
}

extension Camera: AVCaptureMetadataOutputObjectsDelegate {
    /// Called for every frame with a code, and once without any when the code is gone.
    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection
    ) {
        let texts = metadataObjects.compactMap { ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }
        Task { @MainActor in see(texts) }
    }
}

private extension AVCaptureDevice {
    /// The zoom that shows the picture of the normal lens. On a camera with a wider one, that is not 1.
    nonisolated var plainZoom: CGFloat { CGFloat(virtualDeviceSwitchOverVideoZoomFactors.first?.doubleValue ?? 1) }

    nonisolated func adjust(_ change: (AVCaptureDevice) -> Void) {
        guard (try? lockForConfiguration()) != nil else { return }
        change(self)
        unlockForConfiguration()
    }
}

#if DEBUG
private extension Camera {
    /// The sample lunch on a table as tall as the screen.
    static func sampleTable() -> UIImage? {
        guard let lunch = Bundle.main.path(forResource: "lunch", ofType: "jpg").flatMap({ UIImage(contentsOfFile: $0) }) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1170, height: 2532), format: format).image { _ in
            // Its top is bare table, 390 pixels to a plank. Each picture covers the food in the one before.
            for y in [-210, 180, 1740, 2130] { lunch.draw(at: CGPoint(x: 0, y: y)) }
        }
    }
}
#endif

/// What the camera sees, over the whole view. Tap to focus, pinch to zoom.
struct CameraPreview: UIViewRepresentable {
    let camera: Camera
    let isPaused: Bool

    func makeUIView(context: Context) -> CameraPreviewView { CameraPreviewView(camera) }

    func updateUIView(_ view: CameraPreviewView, context: Context) { view.preview.connection?.isEnabled = !isPaused }
}

final class CameraPreviewView: UIView {
    private let camera: Camera

    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    init(_ camera: Camera) {
        self.camera = camera
        super.init(frame: .zero)
        preview.session = camera.session
        preview.videoGravity = .resizeAspectFill
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched)))
    }

    required init?(coder: NSCoder) { nil }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        window?.endEditing(true)
        camera.focus(at: preview.captureDevicePointConverted(fromLayerPoint: tap.location(in: self)))
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        camera.zoom(by: pinch.scale)
        pinch.scale = 1
    }
}
