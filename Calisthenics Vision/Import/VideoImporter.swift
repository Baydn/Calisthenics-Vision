//
//  VideoImporter.swift
//  Calisthenics Vision
//
//  Turns a video recorded outside the app into a saved set, through the same
//  measurement path a live set takes.
//
//  Two passes, split by actor. Detection is the slow part — MediaPipe runs
//  synchronously per frame in `.video` mode — so it runs off the main actor
//  and hands back plain landmark arrays. Everything that decides anything
//  (the detection gate, smoothing, the tracker, telemetry) then runs on the
//  main actor exactly as it does live, so an imported set and a recorded one
//  are judged by identical code. The second pass is cheap: it's arithmetic
//  over a few hundred frames.
//
//  Frames are read through the asset's own video composition, which applies
//  the track's rotation. A phone stores portrait video as landscape pixels
//  plus a transform; reading the raw track would hand MediaPipe a body lying
//  on its side, and the review overlay (drawn over the player, which does
//  honour the transform) would land beside the body.
//

@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import MediaPipeTasksVision
import SwiftData

enum VideoImportError: LocalizedError {
    case noVideoTrack
    case unreadable
    case nobodyFound

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: "That file doesn't contain a video track."
        case .unreadable:   "The video couldn't be read."
        case .nobodyFound:  "No one was detected in that video. Most of the body needs to be in frame."
        }
    }
}

/// One frame's landmarks, as plain values so they can cross actors.
nonisolated struct RawPoseFrame: Sendable {
    let timestampMs: Int
    let points: [CGPoint]
    let confidence: [Float]
    let world: [SIMD3<Double>]
}

nonisolated struct RawPoseTrack: Sendable {
    let frames: [RawPoseFrame?]
    let timestamps: [Int]
    let aspect: CGFloat
    let durationSeconds: Double
}

@MainActor
enum VideoImporter {

    /// Analyses `url` as a set of `movement` and saves it.
    ///
    /// The video is copied into the app's recordings first, so the saved set
    /// owns its media the same way a recorded one does and review works on it
    /// unchanged.
    static func importSet(
        from url: URL,
        movement: Movement,
        into context: ModelContext,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> WorkoutSession {
        let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
        let stored = MediaLibrary.recordingsDirectory
            .appending(path: "\(UUID().uuidString).\(ext)")
        try FileManager.default.copyItem(at: url, to: stored)

        do {
            let track = try await Task.detached(priority: .userInitiated) {
                try await detectPoses(in: stored, progress: progress)
            }.value

            guard track.frames.contains(where: { $0 != nil }) else {
                throw VideoImportError.nobodyFound
            }

            let session = replay(track, movement: movement, videoFileName: stored.lastPathComponent)
            context.insert(session)
            try? context.save()
            return session
        } catch {
            try? FileManager.default.removeItem(at: stored)
            throw error
        }
    }

    // MARK: - Pass 2: judge, on the main actor

    /// Runs the detections through the same gate, smoother and tracker the
    /// live pipeline uses, and builds the session record.
    private static func replay(
        _ track: RawPoseTrack,
        movement: Movement,
        videoFileName: String
    ) -> WorkoutSession {
        var tracker = TrackerFactory.make(for: movement)
        tracker?.reset()
        var smoother = PoseSmoother()
        let telemetry = try? TelemetryWriter(sessionID: UUID())

        // The live detection gate (PoseSession): a pose must persist a few
        // frames before it's believed, and must be gone a few before it's
        // dropped, so a single bad frame neither invents nor ends a set.
        let framesToConfirm = 3, framesToDrop = 6
        var plausible = 0, missing = 0, confirmed = false

        var repMarks: [Int] = []
        var breakMarks: [Int] = []

        func feed(_ pose: Pose?, _ timestampMs: Int) {
            if let pose {
                telemetry?.append(timestampMs: timestampMs, values: pose.telemetryValues)
            }
            guard var current = tracker else { return }
            switch current.update(pose: pose, timestampMs: timestampMs) {
            case .repCompleted: repMarks.append(timestampMs)
            case .formBreak:    breakMarks.append(timestampMs)
            default:            break
            }
            tracker = current
        }

        for (index, raw) in track.frames.enumerated() {
            let timestampMs = track.timestamps[index]

            let candidate = raw.map {
                Pose(points: $0.points, confidence: $0.confidence,
                     aspect: track.aspect, worldPoints: $0.world)
            }

            guard let candidate, candidate.isPlausibleBody else {
                plausible = 0
                missing += 1
                if !confirmed {
                    smoother.reset()
                } else if missing >= framesToDrop {
                    confirmed = false
                    smoother.reset()
                    feed(nil, timestampMs)
                }
                continue
            }

            missing = 0
            plausible += 1
            let smoothed = smoother.smooth(candidate)
            guard confirmed || plausible >= framesToConfirm else { continue }
            confirmed = true
            feed(smoothed, timestampMs)
        }

        tracker?.finish()
        telemetry?.finish()

        let result = tracker?.progress ?? MovementProgress()
        let holds = result.holds
        let firstMs = track.timestamps.first ?? 0

        return WorkoutSession(
            movement: movement,
            startedAt: Date(),
            duration: movement.isTimedHold ? result.holdDuration : track.durationSeconds,
            repCount: result.reps,
            formBreaks: result.formBreaks,
            videoFileName: videoFileName,
            telemetryFileName: telemetry?.fileName,
            videoStartMs: firstMs,
            repTimestampsMs: repMarks,
            formBreakTimestampsMs: breakMarks,
            formQuality: result.formQuality,
            holdDurationsSec: holds.map(\.duration),
            holdStartsMs: holds.map(\.startTimestampMs),
            holdQualities: holds.map { $0.quality ?? -1 },
            kickUpAttempts: result.kickUpAttempts
        )
    }

    // MARK: - Pass 1: detect, off the main actor

    nonisolated private static func detectPoses(
        in url: URL,
        progress: @Sendable (Double) -> Void
    ) async throws -> RawPoseTrack {
        let asset = AVURLAsset(url: url)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw VideoImportError.noVideoTrack
        }
        let duration = try await asset.load(.duration).seconds
        let composition = try await AVVideoComposition.videoComposition(withPropertiesOf: asset)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderVideoCompositionOutput(
            videoTracks: [videoTrack],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        output.videoComposition = composition
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw VideoImportError.unreadable }
        reader.add(output)
        guard reader.startReading() else { throw VideoImportError.unreadable }

        let landmarker = try PoseLandmarkerService.makeVideoLandmarker()
        let size = composition.renderSize
        let aspect = size.height > 0 ? size.width / size.height : 9.0 / 16.0

        var frames: [RawPoseFrame?] = []
        var timestamps: [Int] = []
        var lastMs = -1
        // The trackers are tuned at the camera's 30 FPS. A 60 or 120 FPS clip
        // is thinned to roughly that, which also halves the import time.
        let minimumStepMs = 30

        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let pts = buffer.presentationTimeStamp.seconds
            guard pts.isFinite else { continue }
            let timestampMs = Int(pts * 1000)
            guard timestampMs >= lastMs + minimumStepMs || lastMs < 0 else { continue }
            lastMs = timestampMs

            guard let pixels = CMSampleBufferGetImageBuffer(buffer),
                  let image = try? MPImage(pixelBuffer: pixels)
            else { continue }

            let result = try? landmarker.detect(videoFrame: image, timestampInMilliseconds: timestampMs)
            timestamps.append(timestampMs)
            frames.append(result.flatMap { RawPoseFrame(result: $0, timestampMs: timestampMs) })

            if duration > 0 { progress(min(pts / duration, 1)) }
        }
        reader.cancelReading()

        return RawPoseTrack(
            frames: frames, timestamps: timestamps,
            aspect: aspect, durationSeconds: duration
        )
    }
}

nonisolated private extension RawPoseFrame {
    init?(result: PoseLandmarkerResult, timestampMs: Int) {
        guard let landmarks = result.landmarks.first, !landmarks.isEmpty else { return nil }
        self.init(
            timestampMs: timestampMs,
            points: landmarks.map { CGPoint(x: Double($0.x), y: Double($0.y)) },
            confidence: landmarks.map { $0.visibility?.floatValue ?? 1 },
            world: (result.worldLandmarks.first ?? []).map {
                SIMD3<Double>(Double($0.x), Double($0.y), Double($0.z))
            }
        )
    }
}

extension Pose {
    /// Flattened `[x, y, wx, wy, wz]` per landmark — image space for drawing,
    /// world space for measuring. The telemetry file's frame layout.
    var telemetryValues: [Float] {
        (0..<Telemetry.landmarkCount).flatMap { index -> [Float] in
            let point = index < points.count ? points[index] : .zero
            let world = index < worldPoints.count ? worldPoints[index] : .zero
            return [
                Float(point.x), Float(point.y),
                Float(world.x), Float(world.y), Float(world.z),
            ]
        }
    }
}
