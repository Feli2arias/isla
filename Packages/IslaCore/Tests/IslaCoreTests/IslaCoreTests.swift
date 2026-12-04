import Foundation
import Testing
@testable import IslaCore

@Suite struct LRCParserTests {
    @Test func parsesTimedLinesAndSkipsMetadata() {
        let lrc = """
        [ar:Artista]
        [ti:Tema]
        [00:12.50] Primera línea
        [01:02.00]Segunda
        [00:05.00][00:30.00] Repetida
        """
        let lines = LRCParser.parse(lrc)
        #expect(lines.map(\.time) == [5, 12.5, 30, 62])
        #expect(lines[1].text == "Primera línea")
        #expect(lines[0].text == "Repetida")
    }

    @Test func emptyInputGivesNoLines() {
        #expect(LRCParser.parse("").isEmpty)
        #expect(LRCParser.parse("sin tiempos").isEmpty)
    }

    @Test func findsCurrentLine() {
        let lines = [LyricLine(time: 1, text: "a"), LyricLine(time: 5, text: "b"), LyricLine(time: 9, text: "c")]
        #expect(LRCParser.currentIndex(at: 0.5, in: lines) == nil)
        #expect(LRCParser.currentIndex(at: 1, in: lines) == 0)
        #expect(LRCParser.currentIndex(at: 7, in: lines) == 1)
        #expect(LRCParser.currentIndex(at: 100, in: lines) == 2)
        #expect(LRCParser.currentIndex(at: 3, in: []) == nil)
    }
}

@Suite struct UsageParserTests {
    @Test func parsesClaudeUsage() throws {
        let json = """
        {"five_hour":{"utilization":62.4,"resets_at":"2026-12-03T05:00:00.123456+00:00"},
         "seven_day":{"utilization":34,"resets_at":"2026-12-08T10:00:00Z"},
         "seven_day_opus":null}
        """
        let usage = try ClaudeUsageParser.parse(Data(json.utf8))
        #expect(usage.windows.count == 2)
        #expect(usage.windows[0].label == "5 h")
        #expect(usage.windows[0].usedPercent == 62.4)
        #expect(usage.windows[0].resetsAt != nil)
        #expect(usage.windows[1].label == "Semana")
    }

    @Test func claudeWeeklyFallsBackToOAuthApps() throws {
        let json = #"{"five_hour":null,"seven_day":null,"seven_day_oauth_apps":{"utilization":150,"resets_at":null}}"#
        let usage = try ClaudeUsageParser.parse(Data(json.utf8))
        #expect(usage.windows.count == 1)
        #expect(usage.windows[0].usedPercent == 100)
    }

    @Test func parsesClaudeCredentials() {
        let json = #"{"claudeAiOauth":{"accessToken":"abc","refreshToken":"r","expiresAt":1796287454000,"subscriptionType":"max"}}"#
        let creds = ClaudeCredentials.parse(Data(json.utf8))
        #expect(creds?.accessToken == "abc")
        #expect(creds?.subscriptionType == "max")
        #expect(creds?.expiresAt == Date(timeIntervalSince1970: 1_796_287_454))
        #expect(ClaudeCredentials.parse(Data("{}".utf8)) == nil)
    }

    @Test func parsesCodexRateLimits() {
        let line = #"{"id":2,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":18,"windowDurationMins":300,"resetsAt":1796287454},"secondary":{"usedPercent":47,"windowDurationMins":10080,"resetsAt":1796874254},"planType":"plus"}}}"#
        let usage = CodexRateLimitParser.parse(line: Data(line.utf8), expectedID: 2)
        #expect(usage?.plan == "plus")
        #expect(usage?.windows.map(\.label) == ["5 h", "Semana"])
        #expect(usage?.windows.first?.usedPercent == 18)
        #expect(usage?.windows.first?.resetsAt == Date(timeIntervalSince1970: 1_796_287_454))
    }

    @Test func codexIgnoresOtherMessages() {
        #expect(CodexRateLimitParser.parse(line: Data(#"{"id":1,"result":{"userAgent":"x"}}"#.utf8), expectedID: 2) == nil)
        #expect(CodexRateLimitParser.parse(line: Data(#"{"method":"account/updated"}"#.utf8), expectedID: 2) == nil)
        #expect(CodexRateLimitParser.errorMessage(line: Data(#"{"id":2,"error":{"message":"no auth"}}"#.utf8), expectedID: 2) == "no auth")
    }

    @Test func windowLabels() {
        #expect(UsageWindow.label(forMinutes: 300) == "5 h")
        #expect(UsageWindow.label(forMinutes: 10080) == "Semana")
        #expect(UsageWindow.label(forMinutes: 120) == "2 h")
        #expect(UsageWindow.label(forMinutes: nil) == "Uso")
    }
}

@Suite struct FormatterTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func countdown() {
        #expect(Formatters.countdown(to: now.addingTimeInterval(-5), from: now) == "ahora")
        #expect(Formatters.countdown(to: now.addingTimeInterval(30), from: now) == "1 min")
        #expect(Formatters.countdown(to: now.addingTimeInterval(7_800), from: now) == "2 h 10 min")
        #expect(Formatters.countdown(to: now.addingTimeInterval(3 * 86_400 + 4 * 3_600), from: now) == "3 d 4 h")
    }

    @Test func clock() {
        #expect(Formatters.clock(185) == "3:05")
        #expect(Formatters.clock(-3) == "0:00")
        #expect(Formatters.clock(.nan) == "0:00")
        #expect(Formatters.clock(3_725) == "1:02:05")
    }

    @Test func elapsed() {
        #expect(Formatters.elapsed(20) == "recién")
        #expect(Formatters.elapsed(300) == "5 min")
        #expect(Formatters.elapsed(3_900) == "1 h 5 min")
    }
}

@Suite struct AgentClassifierTests {
    @Test func detectsKinds() {
        #expect(AgentClassifier.kind(name: "claude", path: "/Users/x/.local/share/claude/versions/2.1.0") == .claude)
        #expect(AgentClassifier.kind(name: "codex", path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/codex") == .codex)
        #expect(AgentClassifier.kind(name: "Claude Helper", path: "/Applications/Claude.app/Contents/Frameworks/x") == nil)
        #expect(AgentClassifier.kind(name: "claude", path: "/Applications/Claude.app/Contents/MacOS/Claude") == nil)
        #expect(AgentClassifier.kind(name: "zsh", path: "/bin/zsh") == nil)
    }

    @Test func detectsOtherAgents() {
        #expect(AgentClassifier.kind(name: "opencode", path: "/opt/homebrew/bin/opencode") == .opencode)
        #expect(AgentClassifier.kind(name: "goose", path: "/Users/x/.local/bin/goose") == .goose)
        #expect(AgentClassifier.kind(name: "crush", path: "/opt/homebrew/bin/crush") == .crush)
        #expect(AgentClassifier.kind(name: "node", path: "/opt/homebrew/bin/node",
                                     arguments: ["node", "--no-warnings", "/opt/homebrew/bin/gemini"]) == .gemini)
        #expect(AgentClassifier.kind(name: "node", path: "/usr/local/bin/node",
                                     arguments: ["node", "/usr/local/lib/node_modules/@github/copilot/index.js"]) == .copilot)
        #expect(AgentClassifier.kind(name: "node", path: "/usr/local/bin/node",
                                     arguments: ["node", "/Users/x/.local/share/cursor-agent/versions/1/index.js"]) == .cursor)
        #expect(AgentClassifier.kind(name: "Python", path: "/usr/bin/python3",
                                     arguments: ["python3", "/Users/x/.local/bin/aider", "--model", "x"]) == .aider)
        #expect(AgentClassifier.kind(name: "node", path: "/opt/homebrew/bin/node",
                                     arguments: ["node", "/Users/x/app/server.js"]) == nil)
        #expect(AgentClassifier.kind(name: "node", path: "/opt/homebrew/bin/node", arguments: ["node"]) == nil)
        #expect(AgentClassifier.kind(name: "Cursor", path: "/Applications/Cursor.app/Contents/MacOS/Cursor") == nil)
    }

    @Test func mightBeAgent() {
        #expect(AgentClassifier.mightBeAgent("2.1.12"))
        #expect(AgentClassifier.mightBeAgent("node"))
        #expect(AgentClassifier.mightBeAgent("python3.12"))
        #expect(AgentClassifier.mightBeAgent("amp"))
        #expect(!AgentClassifier.mightBeAgent("Safari"))
    }

    @Test func priorities() {
        #expect(AgentKind.claude.priority < AgentKind.codex.priority)
        #expect(AgentKind.codex.priority < AgentKind.gemini.priority)
        #expect(!AgentKind.gemini.readsTranscript)
    }

    @Test func activity() {
        #expect(AgentClassifier.activity(cpuPercent: 5, secondsSinceWrite: nil) == .working)
        #expect(AgentClassifier.activity(cpuPercent: 0.2, secondsSinceWrite: 5) == .working)
        #expect(AgentClassifier.activity(cpuPercent: 0.2, secondsSinceWrite: 120) == .idle)
        #expect(AgentClassifier.activity(cpuPercent: 0, secondsSinceWrite: nil) == .idle)
    }

    @Test func claudeProjectFolderName() {
        #expect(AgentClassifier.claudeProjectFolder(for: "/Users/ana/.t3/projects/isla") == "-Users-ana--t3-projects-isla")
    }

    @Test func projectName() {
        #expect(AgentClassifier.projectName(cwd: "/Users/x/proyectos/tienda") == "tienda")
        #expect(AgentClassifier.projectName(cwd: "/") == nil)
        #expect(AgentClassifier.projectName(cwd: nil) == nil)
        #expect(AgentClassifier.projectName(cwd: "/Users/x", home: "/Users/x") == nil, "home folder is not a project")
    }
}

@Suite struct GeometryAndLyricsTests {
    @Test func notchFromAuxiliaryAreas() {
        let size = NotchGeometry.notchSize(screenWidth: 1512, leftAuxWidth: 663, rightAuxWidth: 663, safeTop: 32, menuBarHeight: 24)
        #expect(size == CGSize(width: 186, height: 32))
    }

    @Test func fakeNotchWithoutHardware() {
        let size = NotchGeometry.notchSize(screenWidth: 1920, leftAuxWidth: nil, rightAuxWidth: nil, safeTop: 0, menuBarHeight: 25)
        #expect(size == CGSize(width: NotchGeometry.fallbackWidth, height: 25))
    }

    @Test func lyricsURL() throws {
        let url = try #require(LyricsQuery.getURL(title: "Señorita", artist: "Shawn Mendes", album: "", duration: 190.6))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(url.host == "lrclib.net")
        #expect(items.contains(URLQueryItem(name: "track_name", value: "Señorita")))
        #expect(items.contains(URLQueryItem(name: "duration", value: "191")))
        #expect(!items.contains { $0.name == "album_name" })
    }

    @Test func lyricsResponses() {
        #expect(LyricsQuery.syncedLyrics(fromGet: Data(#"{"syncedLyrics":"[00:01.00]hola","plainLyrics":"hola"}"#.utf8)) == "[00:01.00]hola")
        #expect(LyricsQuery.syncedLyrics(fromGet: Data(#"{"syncedLyrics":null}"#.utf8)) == nil)
        #expect(LyricsQuery.syncedLyrics(fromSearch: Data(#"[{"syncedLyrics":null},{"syncedLyrics":"[00:02.00]b"}]"#.utf8)) == "[00:02.00]b")
    }
}

@Suite struct HeadphonesTests {
    @Test func shortNames() {
        #expect(Headphones.shortName("Ana’s AirPods Max") == "AirPods Max")
        #expect(Headphones.shortName("Ana's AirPods Pro") == "AirPods Pro")
        #expect(Headphones.shortName("WH-1000XM5") == "WH-1000XM5")
    }

    @Test func symbols() {
        #expect(Headphones.symbol(for: "AirPods Max") == "airpodsmax")
        #expect(Headphones.symbol(for: "AirPods Pro") == "airpods.pro")
        #expect(Headphones.symbol(for: "AirPods") == "airpods")
        #expect(Headphones.symbol(for: "WH-1000XM5") == "headphones")
    }

    @Test func detectsCase() {
        #expect(Headphones.isCase("Ana’s AirPods Case", part: nil))
        #expect(Headphones.isCase("AirPods", part: "Case"))
        #expect(!Headphones.isCase("AirPods Max", part: "Single"))
    }
}

@Suite struct TranscriptStateTests {
    private func lines(_ items: String...) -> [Data] { items.map { Data($0.utf8) } }

    @Test func claudeWorkingWhileWaitingForModel() {
        let state = TranscriptState.claude(tail: lines(
            #"{"type":"user","message":{"role":"user","content":"hacé esto"}}"#,
            #"{"type":"api-request"}"#,
            #"{"type":"cost-state"}"#
        ))
        #expect(state == .working)
    }

    @Test func claudeWorkingWhileRunningTools() {
        #expect(TranscriptState.claude(tail: lines(
            #"{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use"}]}}"#
        )) == .working)
        #expect(TranscriptState.claude(tail: lines(
            #"{"type":"user","message":{"content":[{"type":"tool_result","content":"ok"}]}}"#
        )) == .working)
    }

    @Test func claudeIdleAfterEndTurnEvenWithTrailingNoise() {
        let state = TranscriptState.claude(tail: lines(
            #"{"type":"assistant","message":{"stop_reason":"end_turn","content":[{"type":"text","text":"listo"}]}}"#,
            #"{"type":"system","subtype":"stop_hook_summary"}"#,
            #"{"type":"cost-state"}"#
        ))
        #expect(state == .idle)
    }

    @Test func claudeIdleAfterInterruptOrLocalCommand() {
        #expect(TranscriptState.claude(tail: lines(
            #"{"type":"user","message":{"content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#
        )) == .idle)
        #expect(TranscriptState.claude(tail: lines(
            #"{"type":"user","message":{"content":"<local-command-stdout>Set model</local-command-stdout>"}}"#
        )) == .idle)
    }

    @Test func claudeUnknownWithoutConversation() {
        #expect(TranscriptState.claude(tail: lines(#"{"type":"cost-state"}"#, "not json")) == nil)
    }

    @Test func codexTaskEvents() {
        #expect(TranscriptState.codex(tail: lines(
            #"{"type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"type":"response_item","payload":{"type":"message"}}"#
        )) == .working)
        #expect(TranscriptState.codex(tail: lines(
            #"{"type":"event_msg","payload":{"type":"task_started"}}"#,
            #"{"type":"event_msg","payload":{"type":"task_complete"}}"#
        )) == .idle)
        #expect(TranscriptState.codex(tail: lines(#"{"type":"event_msg","payload":{"type":"turn_aborted"}}"#)) == .idle)
        #expect(TranscriptState.codex(tail: lines(#"{"type":"session_meta"}"#)) == nil)
    }

    @Test func sessionIDFromArguments() {
        #expect(TranscriptState.sessionID(arguments: ["claude", "--resume=0ba1c50b-1edd-4cb6-bfe0-fc1a52137652"]) == "0ba1c50b-1edd-4cb6-bfe0-fc1a52137652")
        #expect(TranscriptState.sessionID(arguments: ["claude", "--session-id", "4288ac3b-08fc-484b-8e9a-5591166a3835"]) == "4288ac3b-08fc-484b-8e9a-5591166a3835")
        #expect(TranscriptState.sessionID(arguments: ["claude", "--resume", "--verbose"]) == nil)
        #expect(TranscriptState.sessionID(arguments: ["claude"]) == nil)
    }
}

@Suite struct HeadphonesInUseTests {
    @Test func budsChargingInCaseAreNotInUse() {
        #expect(!Headphones.isInUse(part: "Right", isCharging: true))
        #expect(Headphones.isInUse(part: "Left", isCharging: false))
        #expect(Headphones.isInUse(part: "Single", isCharging: true), "AirPods Max can be used while charging")
        #expect(Headphones.isInUse(part: nil, isCharging: false))
        #expect(!Headphones.isInUse(part: "Right", isCharging: false, onExternalPower: true), "full bud resting in the case")
    }
}

@Suite struct BluetoothConnectedTests {
    @Test func readsConnectedNames() {
        let json = #"{"SPBluetoothDataType":[{"device_connected":[{"Ana’s AirPods Max":{"device_minorType":"Headphones"}}],"device_not_connected":[{"Ana’s AirPods":{}}]}]}"#
        #expect(Headphones.connectedNames(fromSystemProfiler: Data(json.utf8)) == ["Ana’s AirPods Max"])
        #expect(Headphones.connectedNames(fromSystemProfiler: Data(#"{"SPBluetoothDataType":[{}]}"#.utf8)) == [])
        #expect(Headphones.connectedNames(fromSystemProfiler: Data("nope".utf8)) == nil)
    }
}

@Suite struct TranscriptTitleTests {
    @Test func prefersTitleOverPrompt() {
        let tail = [#"{"type":"custom-title","customTitle":"Mac de productividad"}"#, #"{"type":"last-prompt","lastPrompt":"arreglá esto"}"#].map { Data($0.utf8) }
        #expect(TranscriptState.claudeTitle(tail: tail) == "Mac de productividad")
    }

    @Test func fallsBackToLastPrompt() {
        let tail = [#"{"type":"last-prompt","lastPrompt":"haz mas,\nno sirvieron"}"#, #"{"type":"cost-state"}"#].map { Data($0.utf8) }
        #expect(TranscriptState.claudeTitle(tail: tail) == "haz mas,")
        #expect(TranscriptState.claudeTitle(tail: [Data(#"{"type":"last-prompt","lastPrompt":"<command-name>/model</command-name>"}"#.utf8)]) == nil)
    }
}

@Suite("Lyric timing")
struct LyricTimingTests {
    let anchor = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test("Dates fall just after each upcoming line start, shifted by the lead")
    func upcomingLines() {
        let dates = LyricTiming.changeDates(lineTimes: [0, 5, 10, 20], elapsed: 4, anchor: anchor, isPlaying: true,
                                            duration: 30, lead: 0.35, from: anchor)
        let offsets = dates.map { $0.timeIntervalSince(anchor) }
        #expect(offsets.count == 3)
        #expect(abs(offsets[0] - (5 - 0.35 - 4 + 0.01)) < 0.0001)
        #expect(abs(offsets[2] - (20 - 0.35 - 4 + 0.01)) < 0.0001)
    }

    @Test("Paused songs never change line")
    func paused() {
        #expect(LyricTiming.changeDates(lineTimes: [0, 5], elapsed: 1, anchor: anchor, isPlaying: false,
                                        duration: 30, lead: 0.35, from: anchor).isEmpty)
    }

    @Test("At each date the current line index has really moved")
    func indexMovesAtDates() {
        let lines = [0.0, 5, 10].map { LyricLine(time: $0, text: "x") }
        let dates = LyricTiming.changeDates(lineTimes: lines.map(\.time), elapsed: 0, anchor: anchor, isPlaying: true,
                                            duration: 30, lead: 0.35, from: anchor)
        for (offset, date) in dates.enumerated() {
            let position = date.timeIntervalSince(anchor) + 0.35
            #expect(LRCParser.currentIndex(at: position, in: lines) == offset + 1)
        }
    }
}

@Suite struct AgentInsightTests {
    private func lines(_ items: String...) -> [Data] { items.map { Data($0.utf8) } }

    @Test func claudePendingEditIsTheCurrentAction() {
        let insight = AgentInsight.claude(tail: lines(
            #"{"type":"user","permissionMode":"default","message":{"content":"arreglá el bug"}}"#,
            #"{"type":"assistant","message":{"stop_reason":"tool_use","content":[{"type":"tool_use","id":"t1","name":"Edit","input":{"file_path":"/repo/Sources/AppState.swift"}}]}}"#
        ))
        #expect(insight.action == AgentAction(kind: .editing, detail: "AppState.swift"))
        #expect(insight.pendingTool == "Edit")
        #expect(insight.permissionMode == "default")
        #expect(!insight.asksPerson)
    }

    @Test func claudeAnsweredToolIsNotPending() {
        let insight = AgentInsight.claude(tail: lines(
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"npm test","description":"Run tests"}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}"#,
            #"{"type":"attachment"}"#
        ))
        #expect(insight.action == AgentAction(kind: .running, detail: "Run tests"))
        #expect(insight.pendingTool == nil)
    }

    @Test func claudeQuestionAsksThePerson() {
        let insight = AgentInsight.claude(tail: lines(
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Una duda"},{"type":"tool_use","id":"q","name":"AskUserQuestion","input":{}}]}}"#
        ))
        #expect(insight.asksPerson)
        #expect(insight.action?.kind == .asking)
        #expect(AgentInsight.needsPerson(insight, secondsSinceWrite: 2, cpuPercent: 3, hasShellChild: false))
    }

    @Test func mcpToolNameIsShortened() {
        #expect(AgentInsight.claudeAction(name: "mcp__github__create_issue", input: nil) == AgentAction(kind: .tool, detail: "issue"))
    }

    @Test func codexExecScriptCommand() {
        let call = #"{"type":"response_item","payload":{"type":"custom_tool_call","call_id":"c1","name":"exec","input":"text((await tools.exec_command({cmd:\"swift test --parallel\"})));"}}"#
        let insight = AgentInsight.codex(tail: lines(#"{"type":"turn_context","payload":{"approval_policy":"on-request"}}"#, call))
        #expect(insight.action == AgentAction(kind: .running, detail: "swift test --parallel"))
        #expect(insight.pendingTool == "exec")
        #expect(insight.permissionMode == "on-request")
    }

    @Test func codexPatchAndShell() {
        #expect(AgentInsight.codexAction(name: "apply_patch", arguments: nil, input: "*** Begin Patch\n*** Update File: src/app.ts\n@@", command: nil)
            == AgentAction(kind: .editing, detail: "app.ts"))
        #expect(AgentInsight.codexAction(name: "shell", arguments: #"{"command":["bash","-lc","ls -la"]}"#, input: nil, command: nil)
            == AgentAction(kind: .running, detail: "ls -la"))
    }

    @Test func codexFinishedTurnHasNoAction() {
        let insight = AgentInsight.codex(tail: lines(
            #"{"type":"response_item","payload":{"type":"function_call","call_id":"c","name":"shell","arguments":"{}"}}"#,
            #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"c"}}"#,
            #"{"type":"event_msg","payload":{"type":"task_complete"}}"#
        ))
        #expect(insight.action == nil)
        #expect(insight.pendingTool == nil)
    }

    @Test func needsPersonRules() {
        let pending = TranscriptInsight(action: nil, pendingTool: "Edit", permissionMode: "default")
        #expect(AgentInsight.needsPerson(pending, secondsSinceWrite: 12, cpuPercent: 0.2, hasShellChild: false))
        #expect(!AgentInsight.needsPerson(pending, secondsSinceWrite: 4, cpuPercent: 0.2, hasShellChild: false))
        #expect(!AgentInsight.needsPerson(pending, secondsSinceWrite: 30, cpuPercent: 8, hasShellChild: false))
        var bypass = pending
        bypass.permissionMode = "bypassPermissions"
        #expect(!AgentInsight.needsPerson(bypass, secondsSinceWrite: 60, cpuPercent: 0, hasShellChild: false))
        var accept = pending
        accept.permissionMode = "acceptEdits"
        #expect(!AgentInsight.needsPerson(accept, secondsSinceWrite: 60, cpuPercent: 0, hasShellChild: false))
        let bash = TranscriptInsight(action: nil, pendingTool: "Bash", permissionMode: "default")
        #expect(!AgentInsight.needsPerson(bash, secondsSinceWrite: 60, cpuPercent: 0, hasShellChild: true))
        #expect(AgentInsight.needsPerson(bash, secondsSinceWrite: 60, cpuPercent: 0, hasShellChild: false))
        let fetch = TranscriptInsight(action: nil, pendingTool: "WebFetch", permissionMode: "default")
        #expect(!AgentInsight.needsPerson(fetch, secondsSinceWrite: 60, cpuPercent: 0, hasShellChild: false))
        let mcp = TranscriptInsight(action: nil, pendingTool: "mcp__browser__navigate", permissionMode: "default")
        #expect(!AgentInsight.needsPerson(mcp, secondsSinceWrite: 15, cpuPercent: 0, hasShellChild: false))
        #expect(AgentInsight.needsPerson(mcp, secondsSinceWrite: 45, cpuPercent: 0, hasShellChild: false))
    }
}

@Suite struct UsageAlertTests {
    private func usage(_ five: Double, _ week: Double) -> ProviderUsage {
        ProviderUsage(windows: [
            UsageWindow(label: "5 h", usedPercent: five, resetsAt: nil),
            UsageWindow(label: "Semana", usedPercent: week, resetsAt: nil),
        ], plan: nil)
    }

    @Test func crossingsAlertOnceAndOnlyUpward() {
        #expect(UsageAlerts.changes(from: nil, to: usage(90, 10)).isEmpty)
        #expect(UsageAlerts.changes(from: usage(70, 10), to: usage(82, 10)) == [.nearLimit(window: "5 h", percent: 80)])
        #expect(UsageAlerts.changes(from: usage(70, 10), to: usage(97, 10)) == [.nearLimit(window: "5 h", percent: 95)])
        #expect(UsageAlerts.changes(from: usage(82, 10), to: usage(85, 10)).isEmpty)
    }

    @Test func renewalAfterNearLimit() {
        #expect(UsageAlerts.changes(from: usage(91, 50), to: usage(3, 50)) == [.renewed(window: "5 h")])
        let midWindow = ProviderUsage(windows: [UsageWindow(label: "5 h", usedPercent: 91, resetsAt: Date().addingTimeInterval(7_200))], plan: nil)
        let glitch = ProviderUsage(windows: [UsageWindow(label: "5 h", usedPercent: 0, resetsAt: Date().addingTimeInterval(7_200))], plan: nil)
        #expect(UsageAlerts.changes(from: midWindow, to: glitch).isEmpty)
        #expect(UsageAlerts.changes(from: usage(40, 50), to: usage(3, 50)).isEmpty)
    }
}
