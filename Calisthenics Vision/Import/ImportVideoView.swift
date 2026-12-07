//
//  ImportVideoView.swift
//  Calisthenics Vision
//
//  Pick a video from Photos, say what movement it is, and get the same
//  verdict a live set gets.
//
//  The movement is asked for rather than guessed. Every tracker gates on its
//  own position, so a wrong guess wouldn't fail loudly — it would count
//  nothing, which reads as "the app is broken" rather than "wrong movement".
//

import PhotosUI
import SwiftData
import SwiftUI

/// A movie handed over by the Photos picker, copied somewhere we own.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = URL.temporaryDirectory
                .appending(path: "\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

struct ImportVideoView: View {
    let onImported: (WorkoutSession) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var movement: Movement
    @State private var pickerItem: PhotosPickerItem?
    @State private var phase: Phase = .choosing

    private enum Phase: Equatable {
        case choosing
        case loading
        case analysing(Double)
        case failed(String)
    }

    init(initialMovement: Movement, onImported: @escaping (WorkoutSession) -> Void) {
        _movement = State(initialValue: Movement.available.contains(initialMovement)
                          ? initialMovement : (Movement.available.first ?? .pushUps))
        self.onImported = onImported
    }

    private var isBusy: Bool {
        switch phase {
        case .loading, .analysing: true
        default: false
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Analyse a set you filmed earlier. It's measured by the same tracker as a live set, and saved to your history with its video.")
                        .font(Theme.Font.body())
                        .foregroundStyle(Theme.Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("MOVEMENT").sectionHeaderStyle()
                        movementGrid
                    }

                    status

                    PhotosPicker(selection: $pickerItem, matching: .videos, photoLibrary: .shared()) {
                        HStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle.angled")
                            Text(isBusy ? "Analysing…" : "Choose video")
                        }
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.Color.background)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Theme.Color.primaryText, in: .capsule)
                    }
                    .disabled(isBusy)
                    .opacity(isBusy ? 0.5 : 1)
                }
                .padding(.horizontal, Theme.Metric.screenPadding)
                .padding(.vertical, 12)
            }
            .background(Theme.Color.background)
            .navigationTitle("Import video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(isBusy)
                }
            }
            .interactiveDismissDisabled(isBusy)
        }
        .preferredColorScheme(.dark)
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await run(item) }
        }
    }

    private var movementGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
            ForEach(Movement.available) { option in
                FilterChip(title: option.displayName, isActive: option == movement) {
                    movement = option
                }
                .disabled(isBusy)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch phase {
        case .choosing:
            EmptyView()
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Loading video…").foregroundStyle(Theme.Color.secondaryText)
            }
        case .analysing(let fraction):
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: fraction).tint(Theme.Color.primaryText)
                Text("Finding your pose in every frame — \(Int(fraction * 100))%")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.Color.secondaryText)
            }
        case .failed(let message):
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(Theme.Color.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func run(_ item: PhotosPickerItem) async {
        phase = .loading
        defer { pickerItem = nil }
        do {
            guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                phase = .failed(VideoImportError.unreadable.localizedDescription)
                return
            }
            defer { try? FileManager.default.removeItem(at: movie.url) }

            phase = .analysing(0)
            let session = try await VideoImporter.importSet(
                from: movie.url,
                movement: movement,
                into: modelContext
            ) { fraction in
                Task { @MainActor in
                    if case .analysing = phase { phase = .analysing(fraction) }
                }
            }
            dismiss()
            onImported(session)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}
