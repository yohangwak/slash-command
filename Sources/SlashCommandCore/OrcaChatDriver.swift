import Foundation

/// Changes the selected Orca chat's options for its next message.
struct OrcaChatDriver {
    typealias Call = (String, [String: Any]) -> Result<[String: Any], OrcaRuntime.Failure>

    struct Outcome: Equatable, Sendable {
        let modelLabel: String
        let effortLabel: String?

        var summary: String { [modelLabel, effortLabel].compactMap { $0 }.joined(separator: " · ") }
        var detail: String { loc("Takes effect from your next message in this chat.") }
        var confirmations: [String] { [summary, detail] }
    }

    let sessionID: String
    let call: Call
    let now: () -> Date
    let uuid: () -> UUID

    init(sessionID: String, call: @escaping Call = { OrcaRuntime.call($0, $1) },
         now: @escaping () -> Date = Date.init, uuid: @escaping () -> UUID = UUID.init) {
        self.sessionID = sessionID
        self.call = call
        self.now = now
        self.uuid = uuid
    }

    func apply(_ preset: AgentPreset) throws -> Outcome {
        let initial = try readOptions()
        let changeModel = !preset.model.trimmingCharacters(in: .whitespaces).isEmpty
        let model: OrcaChatOptions.Model
        if changeModel {
            switch initial.model(for: preset.model) {
            case .found(let offered):
                model = offered
            case .missing:
                throw SlashCommandError(loc("Not switched: this Orca chat does not offer the model %@.", preset.model), reason: .presetInvalid)
            case .ambiguous:
                throw SlashCommandError(loc("Not switched: this Orca chat has more than one model matching %@.", preset.model), reason: .presetInvalid)
            }
        } else {
            model = try currentModel(in: initial)
        }
        var effort: OrcaChatOptions.Effort?
        if !preset.effort.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let value = OrcaChatOptions.effort(preset.effort, in: model),
                  let offered = model.efforts.first(where: { $0.value == value }) else {
                throw SlashCommandError(loc("Not switched: this Orca chat model does not offer the effort %@.", preset.effort), reason: .presetInvalid)
            }
            effort = offered
        }
        return try change(initial, model: model, changeModel: changeModel, effort: effort)
    }

    func stepEffort(up: Bool) throws -> Outcome {
        let initial = try readOptions()
        let model = try currentModel(in: initial)
        guard initial.knows(key: "model", value: model.id) else { throw unknownEffort }
        let current: OrcaChatOptions.Effort
        if let value = initial.currentEffort {
            guard initial.knows(key: "effort", value: value) else { throw unknownEffort }
            let matches = model.efforts.filter { $0.value == value }
            guard matches.count == 1, let match = matches.first else { throw unknownEffort }
            current = match
        } else {
            // Orca's at-rest options omit `current.effort` until saved; when the model advertises an explicit
            // `default` stop, that stop represents the unset state. Models without one still refuse.
            let defaults = model.efforts.filter { OrcaChatOptions.isDefaultEffort($0.value) }
            guard defaults.count == 1, let unset = defaults.first else { throw unknownEffort }
            current = unset
        }
        guard let next = OrcaChatOptions.neighbor(of: current.value, up: up, in: model) else {
            var error = SlashCommandError(up ? loc("Already at the highest level (%@).", current.label)
                                             : loc("Already at the lowest level (%@).", current.label),
                                          reason: .agentRefused, disposition: .nothingToDo)
            error.nothingToDo = true
            throw error.quotingOutput([current.label])
        }
        let neighbors = model.efforts.filter { $0.value == next }
        guard neighbors.count == 1, let effort = neighbors.first else { throw unknownEffort }
        return try change(initial, model: model, changeModel: false, effort: effort)
    }

    private func options() -> OrcaChatOptions.Options? {
        guard case .success(let result) = call("agentSession.options", ["sessionId": sessionID]) else { return nil }
        return OrcaChatOptions.parse(result)
    }

    private func readOptions() throws -> OrcaChatOptions.Options {
        guard let options = options() else {
            throw SlashCommandError(loc("Not switched: could not read this Orca chat's options."), reason: .screenUnreadable)
        }
        return options
    }

    private func currentModel(in options: OrcaChatOptions.Options) throws -> OrcaChatOptions.Model {
        let matches = options.models.filter { $0.id == options.currentModel }
        guard matches.count == 1, let model = matches.first else {
            throw SlashCommandError(loc("Not switched: the current model of this Orca chat is unknown."), reason: .agentNotReady)
        }
        return model
    }

    private var unknownEffort: SlashCommandError {
        SlashCommandError(loc("Not switched: this Orca chat needs a saved model and effort. Choose both in the chat first."), reason: .agentNotReady)
    }

    private func change(_ initial: OrcaChatOptions.Options, model: OrcaChatOptions.Model,
                        changeModel: Bool, effort: OrcaChatOptions.Effort?) throws -> Outcome {
        let writeModel = changeModel && !initial.holds(key: "model", value: model.id)
        let writeEffort = effort.map { writeModel || !initial.holds(key: "effort", value: $0.value) } ?? false
        let unconfirmed = SlashCommandError(loc("Could not confirm the change to this Orca chat."), reason: .ioFailed, disposition: .stoppedMidway)
        let partial = SlashCommandError(loc("Orca set the chat model. The effort change could not be confirmed."), reason: .ioFailed, disposition: .stoppedMidway)
        if writeModel, try !set("model", to: model.id) { throw unconfirmed }
        if writeEffort, let effort, try !set("effort", to: effort.value) {
            throw writeModel ? partial : unconfirmed
        }
        if writeModel || writeEffort {
            let readback = options()
            let modelVerified = changeModel ? readback?.holds(key: "model", value: model.id) == true
                                            : readback?.currentModel == model.id
            let effortVerified = effort.map { readback?.holds(key: "effort", value: $0.value) == true } ?? true
            guard modelVerified, effortVerified else {
                if writeModel, modelVerified { throw partial }
                throw SlashCommandError(loc("Orca accepted the chat changes. The saved values could not be verified."), reason: .ioFailed, disposition: .stoppedMidway)
            }
        }
        return Outcome(modelLabel: model.label, effortLabel: effort?.label)
    }

    private func set(_ key: String, to value: String) throws -> Bool {
        #if canImport(CryptoKit)
        let operationID = OrcaChatOptions.operationID(now: now(), entropy: uuid())
        let params = OrcaChatOptions.setOptionParams(sessionID: sessionID, key: key, value: value, operationID: operationID)
        guard case .success(let result) = call("agentSession.setOption", params) else { return false }
        return OrcaChatOptions.accepted(result)
        #else
        throw SlashCommandError(loc("This is not supported on this operating system yet."), reason: .unsupportedApp)
        #endif
    }
}
