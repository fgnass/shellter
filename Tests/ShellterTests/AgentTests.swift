import XCTest

final class AgentTests: XCTestCase {
    func testClaudeNativeBinary() {
        XCTAssertEqual(Agent.detect(path: "/Users/me/.local/share/claude/versions/2.1.330", args: ["claude"]), .claude)
    }

    func testClaudeFromNpm() {
        XCTAssertEqual(Agent.detect(path: "/usr/local/bin/node",
                                    args: ["node", "/usr/local/lib/node_modules/@anthropic-ai/claude-code/cli.js"]), .claude)
    }

    func testCodexNodeWrapperAndNativeChild() {
        XCTAssertEqual(Agent.detect(path: "/opt/node/bin/node",
                                    args: ["node", "/opt/node/lib/node_modules/@openai/codex/bin/codex.js"]), .codex)
        XCTAssertEqual(Agent.detect(path: "/opt/codex/vendor/codex", args: ["codex"]), .codex)
    }

    func testPiFromManagedInstall() {
        XCTAssertEqual(Agent.detect(path: "/Users/me/.local/share/pi-node/current/bin/node",
                                    args: ["node", "/Users/me/.pi/agent/install/releases/1.6.0/node_modules/.bin/pi"]), .pi)
    }

    func testOpenCode() {
        XCTAssertEqual(Agent.detect(path: "/opt/homebrew/bin/opencode", args: ["opencode"]), .opencode)
    }

    func testAntigravity() {
        XCTAssertEqual(Agent.detect(path: "/Users/me/.local/bin/agy", args: ["agy"]), .antigravity)
    }

    func testOtherProgramsAreNoAgents() {
        XCTAssertNil(Agent.detect(path: "/bin/zsh", args: ["-zsh"]))
        XCTAssertNil(Agent.detect(path: "/opt/node/bin/node", args: ["node", "/app/node_modules/.bin/vite", "--host"]))
        XCTAssertNil(Agent.detect(path: "/usr/bin/pip3", args: ["pip3", "install", "pi"]), "only argv 0 and 1 count")
    }

    private let wizard = CustomAgent(id: "w1", name: "Wizard", programs: "wizard, wiz", color: "#112233")

    func testCustomAgentByProgramName() {
        XCTAssertEqual(Agent.detect(path: "/opt/homebrew/bin/wiz", args: ["wiz"], custom: [wizard]), .custom(wizard))
        XCTAssertEqual(Agent.detect(path: "/opt/node/bin/node",
                                    args: ["node", "/opt/lib/node_modules/.bin/wizard.js"], custom: [wizard]),
                       .custom(wizard))
        XCTAssertNil(Agent.detect(path: "/bin/zsh", args: ["-zsh"], custom: [wizard]))
        XCTAssertNil(Agent.detect(path: "/bin/echo", args: ["echo", "hi", "wizard"], custom: [wizard]),
                     "only argv 0 and 1 count")
    }

    func testBuiltinAgentsComeFirst() {
        let greedy = CustomAgent(id: "g", programs: "claude")
        XCTAssertEqual(Agent.detect(path: "/usr/local/bin/claude", args: ["claude"], custom: [greedy]), .claude)
    }

    func testAgentIDsRoundTrip() {
        for agent in Agent.builtins { XCTAssertEqual(Agent(id: agent.id, custom: []), agent) }
        XCTAssertEqual(Agent(id: "custom:w1", custom: [wizard]), .custom(wizard))
        XCTAssertNil(Agent(id: "custom:w1", custom: []), "a removed agent is gone")
        XCTAssertNil(Agent(id: "w1", custom: [wizard]))
    }

    func testCustomAgentDefaults() {
        let bare = CustomAgent(programs: "wiz")
        XCTAssertEqual(bare.displayName, "wiz")
        XCTAssertEqual(bare.startCommand, "wiz")
        XCTAssertEqual(bare.resumeCommand, "wiz")
        let full = CustomAgent(name: "Wizard", programs: "wiz", command: "wiz --fast", resume: "wiz --continue")
        XCTAssertEqual(AgentSession.resumeCommand(.custom(full), session: nil), "wiz --continue")
        XCTAssertNil(AgentSession.forkCommand(.custom(full), session: "x"))
        XCTAssertEqual(Agent.custom(full).command, "wiz --fast")
    }

    func testColorHex() {
        XCTAssertEqual(CustomAgent.hex(CustomAgent.color(hex: "#112233")!), "#112233")
        XCTAssertNil(CustomAgent.color(hex: "nope"))
    }
}
