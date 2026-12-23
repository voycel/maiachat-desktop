import MaiaCore
import SwiftUI

/// Renders inline interactive cards above the composer: structured AskUserQuestion cards
/// and masked Secret Request Vault cards.
struct ChatActiveCardsView: View {
    @Bindable var chat: ChatModel

    var body: some View {
        VStack(spacing: 10) {
            ForEach(chat.pendingSecrets) { request in
                SecretRequestCardView(request: request) { summary in
                    chat.removeSecretRequest(request.id)
                    if let summary { chat.sendDirect(summary) }
                }
            }
            ForEach(chat.pendingQuestions) { card in
                QuestionCardView(card: card) { reply in
                    chat.removeQuestionCard(card.id)
                    if let reply { chat.sendDirect(reply) }
                }
            }
        }
    }
}

struct QuestionCardView: View {
    let card: QuestionCard
    let onResolved: (String?) -> Void
    @Environment(AppModel.self) private var app
    @ViewState private var selected: [String: Set<String>] = [:]
    @ViewState private var otherText: [String: String] = [:]
    @ViewState private var busy = false
    @ViewState private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Quick choice needed", systemImage: "questionmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.accent)
                Spacer()
                Button("Let agent decide") { dismissCard() }
                    .buttonStyle(.borderless)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .disabled(busy)
            }

            ForEach(card.questions) { question in
                VStack(alignment: .leading, spacing: 6) {
                    Text(question.prompt).font(.subheadline).bold()
                    ForEach(question.options) { option in
                        let chosen = selected[question.id]?.contains(option.id) == true
                        Button {
                            toggle(question, option.id)
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: chosen
                                      ? (question.multiSelect ? "checkmark.square.fill" : "largecircle.fill.circle")
                                      : (question.multiSelect ? "square" : "circle"))
                                    .foregroundStyle(chosen ? Theme.accent : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.label).foregroundStyle(.primary)
                                    if let desc = option.description, !desc.isEmpty {
                                        Text(desc).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(chosen ? Theme.accent.opacity(0.14) : Color.secondary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: Theme.chipRadius))
                        }
                        .buttonStyle(.plain)
                    }
                    if question.allowOther {
                        TextField("Or type another answer…", text: Binding(
                            get: { otherText[question.id] ?? "" },
                            set: { value in
                                otherText[question.id] = value
                                if !question.multiSelect && !value.trimmingCharacters(in: .whitespaces).isEmpty {
                                    selected[question.id] = []
                                }
                            }
                        ))
                        .textFieldStyle(.roundedBorder)
                    }
                }
            }

            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button(busy ? "Sending…" : "Submit Choices") { submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).stroke(Theme.accent.opacity(0.35)))
    }

    private func toggle(_ question: QuestionCard.Item, _ optionId: String) {
        var current = selected[question.id] ?? []
        if question.multiSelect {
            if current.contains(optionId) { current.remove(optionId) } else { current.insert(optionId) }
        } else {
            otherText[question.id] = ""
            current = current.contains(optionId) ? [] : [optionId]
        }
        selected[question.id] = current
    }

    private func submit() {
        busy = true
        error = nil
        let answers: [[String: Any]] = card.questions.map { q in
            var entry: [String: Any] = [
                "questionId": q.id,
                "selectedOptionIds": Array(selected[q.id] ?? []),
            ]
            if let other = otherText[q.id]?.trimmingCharacters(in: .whitespacesAndNewlines), !other.isEmpty {
                entry["otherText"] = other
            }
            return entry
        }
        Task {
            do {
                let reply: QuestionCard.AnswerReply = try await app.api.send(
                    "POST", "/api/chat/questions/\(card.id)",
                    body: ["action": "answer", "answers": answers]
                )
                onResolved(reply.formattedReply)
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }

    private func dismissCard() {
        busy = true
        error = nil
        Task {
            do {
                let reply: QuestionCard.AnswerReply = try await app.api.send(
                    "POST", "/api/chat/questions/\(card.id)",
                    body: ["action": "dismiss"]
                )
                onResolved(reply.formattedReply)
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }
}

struct SecretRequestCardView: View {
    let request: SecretRequestItem
    let onResolved: (String?) -> Void
    @Environment(AppModel.self) private var app
    @ViewState private var values: [String: String] = [:]
    @ViewState private var busy = false
    @ViewState private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Secret requested", systemImage: "lock.shield.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.needsYou)
                Spacer()
                Text(request.destinationLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(request.purpose).font(.callout)
            Text("Values are sent directly to \(request.destinationLabel) and never appear in the chat transcript.")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(request.variables) { variable in
                VStack(alignment: .leading, spacing: 2) {
                    Text(variable.name).font(.system(.callout, design: .monospaced)).bold()
                    if let desc = variable.description, !desc.isEmpty {
                        Text(desc).font(.caption).foregroundStyle(.secondary)
                    }
                    SecureField("Enter value for \(variable.name)", text: Binding(
                        get: { values[variable.name] ?? "" },
                        set: { values[variable.name] = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                }
            }

            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
            }

            HStack {
                Button("Cancel Request") { cancel() }.disabled(busy)
                Spacer()
                Button(busy ? "Saving…" : "Save Securely") { submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.controlRadius))
        .overlay(RoundedRectangle(cornerRadius: Theme.controlRadius).stroke(Theme.needsYou.opacity(0.4)))
    }

    private func submit() {
        for v in request.variables {
            if (values[v.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                error = "Enter a value for \(v.name)."
                return
            }
        }
        busy = true
        error = nil
        let payload = values
        Task {
            do {
                let reply: SecretRequestItem.SubmitReply = try await app.api.send(
                    "POST", "/api/secrets/requests/\(request.id)",
                    body: ["action": "submit", "values": payload]
                )
                values = [:]
                var names: [String] = []
                if let outcome = reply.outcome {
                    names.append(contentsOf: outcome.added ?? [])
                    names.append(contentsOf: outcome.updated ?? [])
                    names.append(contentsOf: outcome.unchanged ?? [])
                }
                let list = names.isEmpty ? request.variables.map(\.name).joined(separator: ", ") : names.joined(separator: ", ")
                onResolved("Saved secrets (\(list)) securely to \(request.destinationLabel). Values were not added to the chat transcript.")
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }

    private func cancel() {
        busy = true
        error = nil
        Task {
            do {
                try await app.api.sendRaw("POST", "/api/secrets/requests/\(request.id)", body: ["action": "cancel"])
                values = [:]
                onResolved(nil)
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }
}
