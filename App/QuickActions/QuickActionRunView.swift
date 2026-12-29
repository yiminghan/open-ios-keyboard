import KeyboardCore
import MessageUI
import SwiftUI

/// Shown when the keyboard hands an action to the app: a text to send, or a permission to ask for.
struct QuickActionRunView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    private var coordinator: QuickActionCoordinator { .shared }

    var body: some View {
        if let run = coordinator.run {
            switch run.step {
            case .composing(let recipient):
                MessageComposer(recipient: recipient, message: run.draft[text: .message]) { dismiss() }
                    .ignoresSafeArea()
            case .choosing(let contacts):
                NavigationStack {
                    List(contacts, id: \.self) { contact in
                        Button {
                            coordinator.choose(contact)
                        } label: {
                            LabeledContent(contact.name, value: contact.phoneLabel)
                        }
                        .foregroundStyle(.primary)
                    }
                    .navigationTitle("Which \(run.draft[text: .person])?")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                }
                .presentationDetents([.medium, .large])
            case .working:
                card(run, message: run.draft.action.name, systemImage: run.draft.action.kind.symbolName, tint: .blue) {
                    ProgressView()
                }
            case .finished(let outcome):
                card(
                    run,
                    message: outcome.message,
                    systemImage: outcome.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                    tint: outcome.isError ? .red : .green
                ) {
                    HStack(spacing: 10) {
                        if let undo = outcome.undo {
                            Button("Undo") { coordinator.undo(undo) }.buttonStyle(.bordered)
                        }
                        Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
                    }
                }
            case .needsPermission(let message):
                card(run, message: message, systemImage: "lock.fill", tint: .orange) {
                    HStack(spacing: 10) {
                        Button("Close") { dismiss() }.buttonStyle(.bordered)
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    private func card(
        _ run: QuickActionCoordinator.Run,
        message: String,
        systemImage: String,
        tint: Color,
        @ViewBuilder controls: () -> some View
    ) -> some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(message).font(.headline)
                    if let detail = detail(for: run.draft) {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            controls()
        }
        .controlSize(.large)
        .padding(20)
        .presentationDetents([.height(190)])
    }

    private func detail(for draft: QuickActionDraft) -> String? {
        let parts = draft.action.kind.fields.compactMap { draft.displayValue(for: $0) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct MessageComposer: UIViewControllerRepresentable {
    static var canSend: Bool { MFMessageComposeViewController.canSendText() }

    let recipient: String?
    let message: String
    let onFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let controller = MFMessageComposeViewController()
        controller.recipients = recipient.map { [$0] }
        controller.body = message
        controller.messageComposeDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, @preconcurrency MFMessageComposeViewControllerDelegate {
        private let onFinish: () -> Void

        init(onFinish: @escaping () -> Void) {
            self.onFinish = onFinish
        }

        @MainActor
        func messageComposeViewController(
            _ controller: MFMessageComposeViewController,
            didFinishWith result: MessageComposeResult
        ) {
            onFinish()
        }
    }
}
