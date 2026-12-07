//
//  CoachView.swift
//  Calisthenics Vision
//
//  The Coach tab: ask about your training and get answers built from your
//  own recorded sets.
//
//  The suggestions on the empty screen are there because a blank chat box
//  asks people to guess what it can do. Each one exercises a different tool —
//  overview, progress, one set's analysis, form, resources — so tapping
//  through them is also the fastest tour of what the coach knows.
//

import SwiftData
import SwiftUI

struct CoachView: View {
    let conversation: CoachConversation

    @Environment(\.modelContext) private var modelContext
    @State private var draft = ""
    @State private var hasKey = CoachKeyStore.key != nil
    @State private var showKeySheet = false
    @FocusState private var inputFocused: Bool

    static let suggestions = [
        "How has my training been going?",
        "Am I getting better at push-ups?",
        "Break down my last set",
        "How do I fix a banana-back handstand?",
        "Plan my next week",
        "Good resources for learning the planche?",
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Theme.Metric.screenPadding)
                .padding(.top, 8)
                .padding(.bottom, 10)

            if hasKey {
                messageList
                inputBar
            } else {
                keySetup
                Spacer(minLength: 0)
            }
        }
        .padding(.bottom, Theme.Metric.tabBarClearance)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.Color.background)
        .sheet(isPresented: $showKeySheet) {
            KeyEntrySheet { hasKey = CoachKeyStore.key != nil }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Coach")
                    .font(Theme.Font.header())
                    .foregroundStyle(Theme.Color.primaryText)
                Text("AI · READS YOUR RECORDED SETS")
                    .font(Theme.Font.cardLabel())
                    .tracking(Theme.Metric.labelTracking)
                    .foregroundStyle(Theme.Color.secondaryText)
            }
            Spacer(minLength: 0)
            if hasKey {
                Menu {
                    Button { conversation.reset() } label: {
                        Label("New conversation", systemImage: "square.and.pencil")
                    }
                    .disabled(conversation.messages.isEmpty || conversation.isThinking)
                    Button { showKeySheet = true } label: {
                        Label("Change API key", systemImage: "key")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.Color.secondaryText)
                        .frame(width: 36, height: 36)
                        .background(Theme.Color.card, in: .circle)
                }
            }
        }
    }

    // MARK: - Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if conversation.messages.isEmpty {
                        emptyState
                    }
                    ForEach(conversation.messages) { message in
                        bubble(message).id(message.id)
                    }
                    if let activity = conversation.activity {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(activity)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.Color.secondaryText)
                        }
                        .id("activity")
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, Theme.Metric.screenPadding)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: conversation.messages.count) { _, _ in
                withAnimation(Theme.Motion.content) {
                    proxy.scrollTo(conversation.messages.last?.id, anchor: .bottom)
                }
            }
            .onChange(of: conversation.activity) { _, activity in
                guard activity != nil else { return }
                withAnimation(Theme.Motion.content) { proxy.scrollTo("activity", anchor: .bottom) }
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ask about your progress, a set you just did, or how to fix your form. Answers come from the reps, holds and form scores the camera measured.")
                .font(Theme.Font.body())
                .foregroundStyle(Theme.Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Self.suggestions, id: \.self) { suggestion in
                    Button { submit(suggestion) } label: {
                        HStack {
                            Text(suggestion)
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.Color.primaryText)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.Color.tertiaryText)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(Theme.Color.card, in: .rect(cornerRadius: Theme.Metric.cardRadius))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func bubble(_ message: CoachConversation.Message) -> some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 48)
                Text(message.text)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.Color.background)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.Color.primaryText, in: .rect(cornerRadius: 18))
            }
        case .coach:
            Text(Self.markdown(message.text))
                .font(.system(size: 15))
                .foregroundStyle(Theme.Color.primaryText)
                .tint(Theme.Color.valid)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.Color.card, in: .rect(cornerRadius: 18))
        case .error:
            Label(message.text, systemImage: "exclamationmark.triangle")
                .font(.system(size: 13))
                .foregroundStyle(Theme.Color.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Bold, italics and links render; block markdown (bullets) stays as the
    /// plain lines it already reads as.
    private static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }

    // MARK: - Input

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask your coach…", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .font(.system(size: 15))
                .foregroundStyle(Theme.Color.primaryText)
                .focused($inputFocused)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.Color.card, in: .rect(cornerRadius: 20))
                .submitLabel(.send)
                .onSubmit { submit(draft) }

            Button { submit(draft) } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.Color.background)
                    .frame(width: 38, height: 38)
                    .background(Theme.Color.primaryText, in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || conversation.isThinking)
            .opacity(draft.trimmingCharacters(in: .whitespaces).isEmpty || conversation.isThinking ? 0.4 : 1)
        }
        .padding(.horizontal, Theme.Metric.screenPadding)
        .padding(.vertical, 8)
    }

    private func submit(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !conversation.isThinking else { return }
        draft = ""
        Task { await conversation.send(text, context: modelContext) }
    }

    // MARK: - Key setup

    private var keySetup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("The coach runs on Google's Gemini. Add a free API key to start — it stays in this phone's Keychain.")
                .font(Theme.Font.body())
                .foregroundStyle(Theme.Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Link(destination: URL(string: "https://aistudio.google.com/apikey")!) {
                Label("Get a free key from Google AI Studio", systemImage: "arrow.up.right.square")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.Color.primaryText)
            }

            PrimaryButton(title: "Add API key") { showKeySheet = true }
        }
        .padding(16)
        .background(Theme.Color.card, in: .rect(cornerRadius: Theme.Metric.cardRadius))
        .padding(.horizontal, Theme.Metric.screenPadding)
        .padding(.top, 8)
    }
}

/// Where the key is pasted. A sheet so the field isn't sitting on the chat.
private struct KeyEntrySheet: View {
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                SecureField("Gemini API key", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(14)
                    .background(Theme.Color.card, in: .rect(cornerRadius: Theme.Metric.cardRadius))

                Text("Stored only in this device's Keychain. Free-tier requests may be used by Google to improve its products, so don't ask the coach anything private.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if CoachKeyStore.key != nil {
                    Button("Remove saved key", role: .destructive) {
                        CoachKeyStore.clear()
                        onSaved()
                        dismiss()
                    }
                    .font(.system(size: 15))
                }
                Spacer()
            }
            .padding(Theme.Metric.screenPadding)
            .background(Theme.Color.background)
            .navigationTitle("API key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        CoachKeyStore.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
                        onSaved()
                        dismiss()
                    }
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium])
    }
}
