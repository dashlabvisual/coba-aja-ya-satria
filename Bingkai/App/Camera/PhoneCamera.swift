import AVFoundation
import SwiftUI
import UIKit

/// Kamera bawaan iPhone sebagai cadangan, lengkap dengan pratinjau.
final class PhoneCamera: NSObject, ObservableObject {
    let session = AVCaptureSession()
    var onPhoto: ((IncomingPhoto) -> Void)?
    var onStatus: ((CameraStatus) -> Void)?
    @Published private(set) var position: AVCaptureDevice.Position = .front

    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "bingkai.phone-camera")

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            guard let self else { return }
            guard granted else { return self.report(.denied) }
            self.queue.async { self.configure() }
        }
    }

    func stop() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    func flip() {
        position = position == .front ? .back : .front
        queue.async { self.configure() }
    }

    private func report(_ status: CameraStatus) { DispatchQueue.main.async { self.onStatus?(status) } }

    private func configure() {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
              let input = try? AVCaptureDeviceInput(device: device) else {
            return report(.failed("Kamera iPhone tidak tersedia."))
        }
        session.beginConfiguration()
        session.sessionPreset = .photo
        session.inputs.forEach(session.removeInput)
        if session.canAddInput(input) { session.addInput(input) }
        if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
        output.maxPhotoQualityPrioritization = .quality
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
        report(.ready(position == .front ? "Kamera depan iPhone" : "Kamera belakang iPhone"))
    }

    @MainActor
    func capture() -> String? {
        guard session.isRunning else { return "Kamera iPhone belum siap." }
        let orientation = Self.currentOrientation
        queue.async {
            guard let connection = self.output.connection(with: .video) else { return }
            if connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            settings.photoQualityPrioritization = .quality
            self.output.capturePhoto(with: settings, delegate: self)
        }
        return nil
    }

    @MainActor
    static var currentOrientation: AVCaptureVideoOrientation {
        switch UIApplication.shared.activeWindow?.windowScene?.interfaceOrientation {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .portraitUpsideDown: return .portraitUpsideDown
        default: return .portrait
        }
    }
}

extension PhoneCamera: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "IPHONE_\(formatter.string(from: Date())).jpg"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        guard (try? data.write(to: url)) != nil else { return }
        DispatchQueue.main.async { self.onPhoto?(IncomingPhoto(fileURL: url, originalName: name)) }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let connection = preview.connection, connection.isVideoOrientationSupported {
                connection.videoOrientation = PhoneCamera.currentOrientation
            }
        }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) { view.setNeedsLayout() }
}
