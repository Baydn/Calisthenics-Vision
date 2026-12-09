//
//  CameraPreviewView.swift
//  Calisthenics Vision
//
//  SwiftUI wrapper around AVCaptureVideoPreviewLayer.
//
//  This view is also where rotation is decided. UIKit lays it out exactly
//  when the interface rotates, so reading the interface orientation here
//  needs no orientation notifications and can't miss one. The same angle is
//  handed to the capture connection, because the skeleton overlay is drawn
//  over this preview from landmarks measured in the capture buffers — if the
//  two rotations disagreed the skeleton would sit rotated off the body.
//

import AVFoundation
import SwiftUI

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    /// Which camera is feeding the session. The landscape angles differ
    /// between front and back, so a flip has to re-decide the rotation.
    var position: AVCaptureDevice.Position
    /// Receives the interface's rotation angle so captured frames match what
    /// is on screen.
    var onRotationChange: ((CGFloat) -> Void)?

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        // Fill: the live preview runs edge to edge.
        //
        // The recording keeps the full frame regardless — the crop here is
        // only what's shown while you train, and review plays back the whole
        // picture. A viewfinder with black bands in it is a worse thing to
        // train in front of than a slightly cropped one.
        view.previewLayer.videoGravity = .resizeAspectFill
        view.position = position
        view.onRotationChange = onRotationChange
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        uiView.onRotationChange = onRotationChange
        if uiView.position != position {
            uiView.position = position
            uiView.setNeedsLayout()
        }
    }

    /// Backing view whose layer *is* the preview layer, so it resizes with
    /// the view instead of needing manual frame bookkeeping.
    final class PreviewView: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }

        var onRotationChange: ((CGFloat) -> Void)?
        var position: AVCaptureDevice.Position = .front

        private var appliedAngle: CGFloat?

        override func layoutSubviews() {
            super.layoutSubviews()
            applyRotation()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyRotation()
        }

        private func applyRotation() {
            guard let orientation = window?.windowScene?.interfaceOrientation else { return }
            let angle = CameraController.rotationAngle(for: orientation, position: position)
            guard angle != appliedAngle else { return }
            appliedAngle = angle

            if let connection = previewLayer.connection,
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            onRotationChange?(angle)
        }
    }
}
