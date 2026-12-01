import Foundation
import NovaCore
import NovaDomain

/// Hands the live conversation to another persona (or back to Nova).
/// Wired so voice can switch even when Listen has wake-word gating off —
/// without this, the model often invents a "configuration" failure.
public struct SwitchAgentTool: Tool {
    public let name = "switch_agent"
    public let description = """
    Hand the conversation to a specialist (Claude, Max, Sage, Remy, Ivy, Scholar) or back to Nova. \
    Call this whenever the user asks to talk to / switch to another agent. \
    Include request when the user already gave the specialist a task so they do not have to repeat it. Use capture_photo only for Ivy and only when the user explicitly asks about the plant they are looking at or asks to take a photo.
    """
    public let requiresConfirmation = false
    public let parametersJSON = """
    {"type":"object","properties":{"agent":{"type":"string","description":"Agent name: Nova, Claude, Max, Sage, Remy, Ivy, or Scholar."},"request":{"type":"string","description":"The user’s actual request for this specialist, if already stated."},"capture_photo":{"type":"boolean","description":"Take one glasses photo for Ivy only when the user asks to look at a plant or take a photo."}},"required":["agent"],"additionalProperties":false}
    """

    private let perform: @Sendable (String, String?, Bool) async -> String

    public init(perform: @escaping @Sendable (String, String?, Bool) async -> String) {
        self.perform = perform
    }

    public init(perform: @escaping @Sendable (String) async -> String) {
        self.perform = { name, _, _ in await perform(name) }
    }

    public func invoke(argumentsJSON: String) async throws -> String {
        struct Args: Decodable {
            let agent: String
            let request: String?
            let capture_photo: Bool?
        }
        let args = try JSONDecoder().decode(Args.self, from: Data(argumentsJSON.utf8))
        return await perform(args.agent, args.request, args.capture_photo ?? false)
    }
}
