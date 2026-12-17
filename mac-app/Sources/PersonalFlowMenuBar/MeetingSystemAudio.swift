import AVFoundation
import CoreGraphics
import ScreenCaptureKit
import CoreMedia
import PersonalFlowCore

/// ScreenCaptureKit provides the system mix. It cannot identify individual speakers.
final class MeetingSystemAudio: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    @MainActor private static var requestedPermission = false
    private let queue = DispatchQueue(label: "PersonalFlow.meeting.system-audio")
    private var stream: SCStream?
    private var file: AVAudioFile?
    private var fileURL: URL?
    private var frames: AVAudioFramePosition = 0
    private var rate: Double = 0
    private var nextStart: TimeInterval = 0
    private var firstPTS: CMTime?
    private var initialOffset: TimeInterval = 0
    private var directory: URL?
    private var accepting = false
    private var onChunk: (@Sendable (MeetingAudioChunk) -> Void)?
    private var onFailure: (@Sendable () -> Void)?

    @MainActor
    func start(directory: URL, offset: TimeInterval,
               onChunk: @escaping @Sendable (MeetingAudioChunk) -> Void,
               onFailure: @escaping @Sendable () -> Void) async throws {
        if !CGPreflightScreenCaptureAccess() {
            if !Self.requestedPermission {
                Self.requestedPermission = true
                _ = CGRequestScreenCaptureAccess()
            }
            guard CGPreflightScreenCaptureAccess() else { throw MeetingCaptureError.systemPermission }
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw MeetingCaptureError.noDisplay }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 16000
        config.channelCount = 1
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        queue.sync {
            self.directory = directory
            self.nextStart = offset
            self.initialOffset = offset
            self.firstPTS = nil
            self.onChunk = onChunk
            self.onFailure = onFailure
            self.accepting = true
        }
        do {
            try await stream.startCapture()
            self.stream = stream
        } catch {
            queue.sync { accepting = false; finishChunk() }
            throw error
        }
    }

    @MainActor
    func stop() async {
        if let stream { try? await stream.stopCapture() }
        stream = nil
        queue.sync { accepting = false; finishChunk(); onChunk = nil; onFailure = nil }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        queue.async { [self] in
            guard accepting else { return }
            accepting = false
            finishChunk()
            onFailure?()
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, accepting, sampleBuffer.isValid,
              let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let buffer = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(cmAudioFormatDescription: description),
                                            frameCapacity: AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))),
              let directory else { return }
        let format = buffer.format
        let count = CMSampleBufferGetNumSamples(sampleBuffer)
        guard count > 0, format.sampleRate > 0 else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if pts.isValid, pts.seconds.isFinite {
            if firstPTS == nil { firstPTS = pts }
            if let firstPTS {
                let position = initialOffset + CMTimeSubtract(pts, firstPTS).seconds
                if position.isFinite {
                    let expected = nextStart + (rate > 0 ? Double(frames) / rate : 0)
                    if abs(position - expected) > 0.25 || (file != nil && rate != format.sampleRate) {
                        finishChunk()
                        nextStart = max(initialOffset, position)
                    }
                }
            }
        }
        buffer.frameLength = AVAudioFrameCount(count)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr else { return }
        do {
            if file == nil {
                let url = directory.appendingPathComponent("system-\(UUID().uuidString).wav")
                file = try AVAudioFile(forWriting: url, settings: format.settings,
                                       commonFormat: format.commonFormat, interleaved: format.isInterleaved)
                fileURL = url
                rate = format.sampleRate
            }
            try file?.write(from: buffer)
            frames += AVAudioFramePosition(count)
            if Double(frames) / rate >= 20 { finishChunk() }
        } catch {
            accepting = false
            finishChunk()
            onFailure?()
        }
    }

    private func finishChunk() {
        let url = fileURL
        let duration = rate > 0 ? Double(frames) / rate : 0
        file = nil
        fileURL = nil
        frames = 0
        if let url, duration > 0 {
            onChunk?(MeetingAudioChunk(url: url, source: .systemAudio, start: nextStart, duration: duration))
        }
        nextStart += duration
    }
}
