import CoreMedia
import CoreVideo
import Foundation
import IOSurface
import VideoToolbox

/// 符号化した 1 フレーム。`data` は Annex-B（開始コード 00 00 00 01 区切り）。キーフレームには SPS と PPS が付く。
struct H264Frame {
    let data: Data
    let isKeyframe: Bool
    /// 撮影した時刻（1970 年からのミリ秒）。Session Manager が RTP の時刻にする。
    let timestampMs: UInt64
}

/// 端末の画面（IOSurface）を VideoToolbox で H.264 にする（ADR 0020）。
/// 低遅延の設定（B フレームなし、Constrained Baseline、リアルタイム）。画面の大きさが変わったら作り直す。
final class H264Encoder {
    private let maxLongSide: Int
    private let bitrate: Int
    private let keyframeInterval: TimeInterval
    private let onFrame: (H264Frame) -> Void
    private let lock = NSLock()
    private var session: VTCompressionSession?
    private var transfer: VTPixelTransferSession?
    private var sourceSize = CGSize.zero
    private var forceKeyframe = true
    private var lastKeyframeAt = Date.distantPast

    init(maxLongSide: Int, bitrate: Int = 3_000_000, keyframeInterval: TimeInterval = 2, onFrame: @escaping (H264Frame) -> Void) {
        self.maxLongSide = maxLongSide
        self.bitrate = bitrate
        self.keyframeInterval = keyframeInterval
        self.onFrame = onFrame
    }

    /// 次に符号化するフレームを、キーフレームにする。
    func requestKeyframe() {
        lock.lock()
        forceKeyframe = true
        lock.unlock()
    }

    func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        teardown()
    }

    func encode(surface: IOSurfaceRef) {
        var unmanaged: Unmanaged<CVPixelBuffer>?
        guard CVPixelBufferCreateWithIOSurface(nil, surface, nil, &unmanaged) == kCVReturnSuccess,
              let source = unmanaged?.takeRetainedValue() else { return }
        let size = CGSize(width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))

        lock.lock()
        defer { lock.unlock() }
        if session == nil || size != sourceSize { rebuild(for: size) }
        guard let session, let transfer, let pool = VTCompressionSessionGetPixelBufferPool(session) else { return }
        var destination: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &destination) == kCVReturnSuccess, let destination else { return }
        guard VTPixelTransferSessionTransferImage(transfer, from: source, to: destination) == noErr else { return }

        let now = Date()
        let needsKeyframe = forceKeyframe || now.timeIntervalSince(lastKeyframeAt) >= keyframeInterval
        var properties: CFDictionary?
        if needsKeyframe {
            properties = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
            forceKeyframe = false
            lastKeyframeAt = now
        }
        let timestampMs = UInt64(now.timeIntervalSince1970 * 1000)
        let presentation = CMTime(value: CMTimeValue(timestampMs), timescale: 1000)
        let deliver = onFrame
        VTCompressionSessionEncodeFrame(
            session, imageBuffer: destination, presentationTimeStamp: presentation, duration: .invalid,
            frameProperties: properties, infoFlagsOut: nil
        ) { status, _, sampleBuffer in
            guard status == noErr, let sampleBuffer, let frame = Self.annexB(sampleBuffer, timestampMs: timestampMs) else { return }
            deliver(frame)
        }
    }

    // MARK: - 作り直し

    private func rebuild(for size: CGSize) {
        teardown()
        sourceSize = size
        let long = max(size.width, size.height)
        let scale = long > CGFloat(maxLongSide) ? CGFloat(maxLongSide) / long : 1
        let width = Int(size.width * scale) & ~1
        let height = Int(size.height * scale) & ~1
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
        ]
        let specification: [CFString: Any] = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true]
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: specification as CFDictionary, imageBufferAttributes: attributes as CFDictionary,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &created
        )
        guard status == noErr, let created else {
            FileHandle.standardError.write(Data("sim-agent: H.264 のエンコーダーを作れない（\(status)）\n".utf8))
            return
        }
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_ConstrainedBaseline_AutoLevel)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
        VTSessionSetProperty(created, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: 30 as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(created)
        var transferSession: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transferSession)
        session = created
        transfer = transferSession
        forceKeyframe = true
        FileHandle.standardError.write(Data("sim-agent: H.264 \(width)x\(height)\n".utf8))
    }

    private func teardown() {
        if let session {
            VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            VTCompressionSessionInvalidate(session)
        }
        if let transfer { VTPixelTransferSessionInvalidate(transfer) }
        session = nil
        transfer = nil
        sourceSize = .zero
    }

    // MARK: - AVCC → Annex-B

    static func annexB(_ sample: CMSampleBuffer, timestampMs: UInt64) -> H264Frame? {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let isKeyframe = !((attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
        let startCode = Data([0, 0, 0, 1])
        var output = Data()

        if isKeyframe, let format = CMSampleBufferGetFormatDescription(sample) {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil
            )
            for index in 0..<count {
                var pointer: UnsafePointer<UInt8>?
                var size = 0
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
                )
                if let pointer {
                    output.append(startCode)
                    output.append(pointer, count: size)
                }
            }
        }

        guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        var length = 0
        var base: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &base) == kCMBlockBufferNoErr,
              let base else { return nil }
        base.withMemoryRebound(to: UInt8.self, capacity: length) { bytes in
            var offset = 0
            // 各 NAL の前の 4 バイトは長さ。開始コードに置き換える。
            while offset + 4 <= length {
                let size = Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
                offset += 4
                guard size > 0, offset + size <= length else { break }
                output.append(startCode)
                output.append(bytes + offset, count: size)
                offset += size
            }
        }
        return output.isEmpty ? nil : H264Frame(data: output, isKeyframe: isKeyframe, timestampMs: timestampMs)
    }
}
