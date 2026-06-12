import Foundation

/// A question Claude asks during plan mode (the AskUserQuestion tool).
/// We learn about it from the PreToolUse hook, whose payload carries the
/// full tool input — question text, options, and whether it's multi-select.
struct PlanQuestion: Equatable {
    let text: String
    let options: [String]
    let multiSelect: Bool

    /// Pull the first question out of a PreToolUse hook payload.
    /// The shape is: {"tool_input": {"questions": [{"question", "options":
    /// [{"label", …}], "multiSelect"}, …]}}
    static func parse(fromHookPayload data: Data) -> PlanQuestion? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let input = obj["tool_input"] as? [String: Any],
              let questions = input["questions"] as? [[String: Any]],
              let first = questions.first,
              let text = first["question"] as? String,
              let rawOptions = first["options"] as? [[String: Any]]
        else { return nil }

        let labels = rawOptions.compactMap { $0["label"] as? String }
        guard !labels.isEmpty else { return nil }

        return PlanQuestion(text: text,
                            options: labels,
                            multiSelect: first["multiSelect"] as? Bool ?? false)
    }
}
