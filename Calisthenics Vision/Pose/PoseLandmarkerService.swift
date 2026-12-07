//
//  PoseLandmarkerService.swift
//  Calisthenics Vision
//
//  Thin wrapper around MediaPipe's pose landmarker. Owns model loading and
//  configuration; joint-angle math and the movement state machines live
//  above this layer (see SPEC.md §"Math & State Engine").
//

import Foundation
import MediaPipeTasksVision

enum PoseLandmarkerError: LocalizedError {
    case modelNotFound(String)

    var errorDescription: String? {
        switch self {
        case .modelNotFound(let name):
            "Could not find \(name) in the app bundle. Confirm it's included in the target's resources."
        }
    }
}

/// Loads `pose_landmarker_full.task` and runs pose detection on camera frames.
///
/// Configured for `.liveStream` so results arrive asynchronously via the
/// delegate as frames are delivered by the capture session at 30–60 FPS.
/// Imported files use a separate `.video`-mode landmarker built from the
/// same options.
final class PoseLandmarkerService {

    nonisolated private static let modelName = "pose_landmarker_full"
    nonisolated private static let modelExtension = "task"

    private let landmarker: PoseLandmarker

    /// - Parameter delegate: receives async results in `.liveStream` mode.
    init(delegate liveStreamDelegate: PoseLandmarkerLiveStreamDelegate) throws {
        let options = try Self.options(mode: .liveStream)
        options.poseLandmarkerLiveStreamDelegate = liveStreamDelegate

        landmarker = try PoseLandmarker(options: options)
    }

    /// A landmarker in `.video` mode, for analysing a file frame by frame.
    /// Synchronous per frame, so it's for use off the main actor — see
    /// `VideoImporter`. Same model and thresholds as live.
    nonisolated static func makeVideoLandmarker() throws -> PoseLandmarker {
        try PoseLandmarker(options: options(mode: .video))
    }

    nonisolated private static func options(mode: RunningMode) throws -> PoseLandmarkerOptions {
        guard let modelPath = Bundle.main.path(forResource: modelName, ofType: modelExtension) else {
            throw PoseLandmarkerError.modelNotFound("\(modelName).\(modelExtension)")
        }
        let options = PoseLandmarkerOptions()
        options.baseOptions.modelAssetPath = modelPath
        // Metal GPU delegate — see SPEC.md §"ML Engine".
        options.baseOptions.delegate = .GPU
        options.runningMode = mode
        options.numPoses = 1
        // Detection and presence are raised above the 0.5 default: the model
        // will happily emit a skeleton for a coat on a chair, and those
        // detections score lower than a real person. Tracking stays at 0.5,
        // so once a real body is locked on it isn't dropped the moment a limb
        // is occluded.
        options.minPoseDetectionConfidence = 0.6
        options.minPosePresenceConfidence = 0.6
        options.minTrackingConfidence = 0.5
        return options
    }

    /// Feed a camera frame. Results are delivered to the live-stream delegate.
    /// - Parameter timestampMs: monotonically increasing, in milliseconds.
    func detectAsync(image: MPImage, timestampMs: Int) throws {
        try landmarker.detectAsync(image: image, timestampInMilliseconds: timestampMs)
    }
}
