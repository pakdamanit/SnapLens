import Foundation
import AppKit
import ScreenCaptureKit
import AVFoundation
import CoreVideo
import CoreMedia

final class ScreenRecorder: NSObject {
    enum RecorderError: LocalizedError {
        case noWriterOutput, cannotAddInput, writerFailed(String), displayNotFound
        var errorDescription: String? {
            switch self {
            case .noWriterOutput: return "Recorder not configured."
            case .cannotAddInput: return "Could not add video input."
            case .writerFailed(let m): return "Encoder failed: \(m)"
            case .displayNotFound: return "Display not found."
            }
        }
    }

    var onFinish: ((Result<URL, Error>) -> Void)?

    private(set) var isRecording = false
    private var outputFile: URL?

    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?

    private let outputQueue = DispatchQueue(label: "com.hamed.snaplens.recorder.output")
    private var firstPTS: CMTime?
    private var lastPTS: CMTime?
    private var sessionStarted = false
    private var framesAppended = 0
    private var finishing = false   // set on outputQueue; stops appends once we begin finalizing

    func start(display: SCDisplay,
               excludingWindows: [SCWindow] = [],
               region: CGRect,
               scaleFactor: CGFloat,
               outputURL: URL,
               showsCursor: Bool) throws {
        let width = max(2, Int(region.width * scaleFactor))
        let height = max(2, Int(region.height * scaleFactor))

        // --- Asset writer (H.264 mp4) ---
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: width * height * 8,
            AVVideoMaxKeyFrameIntervalKey: 60,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
        ]
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw RecorderError.cannotAddInput }
        writer.add(input)

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )

        guard writer.startWriting() else {
            throw RecorderError.writerFailed(writer.error?.localizedDescription ?? "unknown")
        }

        // --- Stream ---
        let config = SCStreamConfiguration()
        config.sourceRect = region                 // points, top-left origin of the display
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = showsCursor
        config.captureResolution = .best
        config.preservesAspectRatio = false
        config.queueDepth = 8

        let filter = SCContentFilter(display: display, excludingWindows: excludingWindows)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)

        self.writer = writer
        self.writerInput = input
        self.adaptor = adaptor
        self.stream = stream
        self.outputFile = outputURL
        self.firstPTS = nil
        self.lastPTS = nil
        self.sessionStarted = false

        stream.startCapture { [weak self] error in
            if let error = error {
                self?.finish(with: .failure(error))
            }
        }
        isRecording = true
    }

    func stop() {
        guard isRecording else { return }
        isRecording = false
        let stream = self.stream
        let writer = self.writer
        let input = self.writerInput
        let url = self.outputFile
        let handler = self.onFinish

        // Flip `finishing` so the frame callback stops appending right away.
        finishing = true

        // Tell the stream to stop, fire-and-forget. Do NOT nest finalize inside
        // its completion — when the stop is triggered from the menu the popover
        // dismissal can drop that completion, so `finishWriting` never runs and
        // the file ends up with no moov atom ("moov atom not found"). Instead we
        // finalize on outputQueue (serial, so it lands after in-flight appends)
        // and keep strong refs to writer/input/url so nothing depends on `self`.
        stream?.stopCapture { _ in }

        outputQueue.async {
            let frames = self.framesAppended
            guard frames > 0 else {
                writer?.cancelWriting()
                handler?(.failure(RecorderError.writerFailed("No frames were captured.")))
                return
            }
            input?.markAsFinished()
            writer?.finishWriting {
                if writer?.status == .completed, let url = url {
                    handler?(.success(url))
                } else {
                    handler?(.failure(writer?.error ?? RecorderError.writerFailed("finishWriting failed")))
                }
            }
        }
    }

    private func finish(with result: Result<URL, Error>) {
        isRecording = false
        onFinish?(result)
    }

    private func reset() {
        stream = nil
        writer = nil
        writerInput = nil
        adaptor = nil
        outputFile = nil
        firstPTS = nil
        sessionStarted = false
    }
}

extension ScreenRecorder: SCStreamOutput {
    // NOTE: the protocol selector is `stream(_:didOutputSampleBuffer:of:)`.
    // A wrong name (e.g. `didOutput`) silently never fires — every recording
    // ends up a 0-byte file because no frame is ever delivered.
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard sampleBuffer.isValid else { return }
        guard !finishing else { return }   // finalize in progress — do not append

        // Keep real frames. The first frame arrives as .started; subsequent
        // ones as .complete. Skip .idle/.blank/.suspended/.stopped.
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let statusRaw = attachments.first?[.status] as? Int {
            let accepted: [Int] = [SCFrameStatus.started.rawValue, SCFrameStatus.complete.rawValue]
            guard accepted.contains(statusRaw) else { return }
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let adaptor = adaptor,
              let input = writerInput,
              let writer = writer else { return }

        guard writer.status == .writing else { return }

        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        // Rebase timestamps so the movie starts at t=0.
        if !sessionStarted {
            sessionStarted = true
            firstPTS = rawPTS
            writer.startSession(atSourceTime: .zero)
        }

        guard input.isReadyForMoreMediaData else { return }

        let pts = CMTimeSubtract(rawPTS, firstPTS ?? rawPTS)
        // Guard monotonic PTS — a non-increasing timestamp fails the writer.
        if let last = lastPTS, pts <= last {
            return
        }
        if adaptor.append(pixelBuffer, withPresentationTime: pts) {
            framesAppended += 1
            lastPTS = pts
        }
    }
}

extension ScreenRecorder: SCStreamDelegate {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        finish(with: .failure(error))
    }
}
