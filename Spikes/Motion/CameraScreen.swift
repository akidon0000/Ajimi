// カメラの画面。AVCaptureSession をふつうに使うだけで、Simulator 用のコードは無い。
import AVFoundation
import CoreImage
import SwiftUI

@Observable
final class Camera {
    let session = AVCaptureSession()
    var available = true
    var code: String?
    private let reader = FrameReader()

    func start() async {
        guard !session.isRunning else { return }
        guard let device = AVCaptureDevice.default(for: .video), await AVCaptureDevice.requestAccess(for: .video),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { available = false; return }
        reader.onCode = { [weak self] code in Task { @MainActor in self?.code = code } }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(reader, queue: DispatchQueue(label: "camera"))
        if session.canAddOutput(output) { session.addOutput(output) }
        session.startRunning()
    }
}

/// 届いたフレームから QR コードを読む。映像が見えているだけでなく、アプリが中身を使えることを確かめる
nonisolated final class FrameReader: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    var onCode: (@Sendable (String?) -> Void)?
    private let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyLow])
    private var count = 0

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        count += 1
        guard count % 6 == 0, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let found = detector?.features(in: CIImage(cvPixelBuffer: pixels)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
        onCode?(found)
    }
}

struct CameraScreen: View {
    @State private var camera = Camera()

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            if camera.available {
                Preview(session: camera.session).ignoresSafeArea(edges: .top)
                if let code = camera.code {
                    Text("QR: \(code)")
                        .font(.headline)
                        .foregroundStyle(.black)
                        .padding(12)
                        .background(.white, in: .rect(cornerRadius: 12))
                        .padding(16)
                }
            } else {
                Text("この端末にはカメラがありません").font(.title2.bold()).foregroundStyle(.white).frame(maxHeight: .infinity)
            }
        }
        .task { await camera.start() }
    }
}

private struct Preview: UIViewRepresentable {
    let session: AVCaptureSession
    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        if let layer = view.layer as? AVCaptureVideoPreviewLayer {
            layer.session = session
            layer.videoGravity = .resizeAspectFill
        }
        return view
    }
    func updateUIView(_ view: PreviewView, context: Context) {}
}
