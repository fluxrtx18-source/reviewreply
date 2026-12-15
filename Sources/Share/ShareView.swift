import SwiftUI
import UIKit

struct ShareView: View {
    @State var flow: ShareFlow
    let done: () -> Void
    let cancel: () -> Void
    @State private var copiedIndex: Int?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    if !flow.availability.isAvailable {
                        Label(flow.availability.message, systemImage: "sparkles").foregroundStyle(Theme.warning).card()
                    }
                    editor
                    Text("\(flow.text.count) / \(PromptBuilder.reviewTextLimit)")
                        .font(.footnote).foregroundStyle(Theme.secondaryText)
                        .accessibilityLabel("\(flow.text.count) of \(PromptBuilder.reviewTextLimit) characters")
                    Picker("Platform", selection: $flow.platform) {
                        ForEach(ReviewPlatform.allCases) { Text($0.displayName).tag($0) }
                    }
                    .frame(minHeight: Theme.minTapHeight)
                    .disabled(flow.isGenerating)
                    status
                    if flow.phase != .done && flow.phase != .limitReached && flow.phase != .draftSaved {
                        Button(action: flow.start) {
                            if flow.isGenerating { ProgressView() }
                            else if flow.availability.isAvailable { Text("Write replies") }
                            else { Text("Save for later") }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!flow.canGenerate)
                    }
                    ForEach(Array(flow.replies.enumerated()), id: \.offset) { card($0.element, index: $0.offset) }
                }
                .padding(Theme.Spacing.m)
                .readableContentWidth()
            }
            .background(Theme.background)
            .navigationTitle("ReviewReply")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { flow.cancel(); cancel() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: done).disabled(flow.isGenerating) }
            }
        }
    }

    private var editor: some View {
        TextEditor(text: $flow.text)
            .scrollContentBackground(.hidden)
            .padding(Theme.Spacing.s)
            .frame(minHeight: 140)
            .background(Theme.surface, in: .rect(cornerRadius: Theme.cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius).stroke(Theme.separator))
            .accessibilityLabel("Review text")
            .disabled(flow.isGenerating)
    }

    @ViewBuilder private var status: some View {
        switch flow.phase {
        case .generating(let n):
            Text("Writing \(n) replies…").foregroundStyle(Theme.secondaryText)
        case .failed(let error):
            Label(error.message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning).card()
        case .limitReached:
            if flow.persistenceFailed { Text("Today's free reply is used.").foregroundStyle(Theme.text).card() }
            else { Text("Today's free reply is used. Your review is saved in ReviewReply.").foregroundStyle(Theme.text).card() }
        case .draftSaved:
            if !flow.persistenceFailed { Text("Your review is saved in ReviewReply.").foregroundStyle(Theme.text).card() }
        case .done:
            if let lang = flow.replyLanguage, lang.isFallback {
                Text("Replied in \(lang.displayName)").font(.footnote).foregroundStyle(Theme.secondaryText)
            }
            if !flow.failedToneNames.isEmpty {
                Text("Some tones could not be written: \(flow.failedToneNames.formatted())")
                    .foregroundStyle(Theme.warning)
            }
        case .idle:
            EmptyView()
        }
        if flow.persistenceFailed {
            if flow.phase == .done {
                Label("These replies could not be saved to ReviewReply. Copy them before you close.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warning).card()
            } else {
                Label("Your review could not be saved. Copy the text before you close.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Theme.warning).card()
            }
        }
    }

    private func card(_ reply: InboxItem.Reply, index: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("\(reply.toneEmoji) \(reply.toneName)").font(.headline).foregroundStyle(Theme.text)
            Text(reply.text).foregroundStyle(Theme.text).textSelection(.enabled)
            Button(copiedIndex == index ? "Copied" : "Copy") {
                UIPasteboard.general.string = reply.text
                copiedIndex = index
            }
            .frame(minHeight: Theme.minTapHeight)
        }
        .card()
    }
}
