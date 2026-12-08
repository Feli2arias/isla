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

@Suite struct HookProtocolTests {
    @Test func envelopeRoundTrips() throws {
        let payload = JSONValue.parse(Data(#"{"session_id":"abc","tool_name":"Bash","tool_input":{"command":"npm test"}}"#.utf8))!
        let envelope = HookEnvelope(id: "1", agent: "claude", event: "PermissionRequest", blocking: true, payload: payload,
                                    context: HookContext(parentPID: 42, cwd: "/tmp/x", environment: ["TERM_PROGRAM": "iTerm.app"]))
        let line = try HookProtocol.encodeLine(envelope)
        #expect(line.last == 0x0A)
        #expect(!line.dropLast().contains(0x0A))
        let decoded = try HookProtocol.decodeLine(HookEnvelope.self, from: line)
        #expect(decoded == envelope)
        #expect(decoded.payload["tool_input"]?["command"]?.string == "npm test")
    }

    @Test func replyRoundTrips() throws {
        let reply = HookReply(id: "1", stdout: #"{"hookSpecificOutput":{"decision":{"behavior":"allow"}}}"#)
        let decoded = try HookProtocol.decodeLine(HookReply.self, from: try HookProtocol.encodeLine(reply))
        #expect(decoded == reply)
        #expect(HookReply.passThrough(id: "2").stdout.isEmpty)
    }

    @Test func contextOnlyForwardsTerminalVariables() {
        let filtered = HookContext.filter(["TERM_PROGRAM": "ghostty", "ANTHROPIC_API_KEY": "secret", "TMUX_PANE": "%3", "PATH": "/bin"])
        #expect(filtered == ["TERM_PROGRAM": "ghostty", "TMUX_PANE": "%3"])
    }

    @Test func socketPathFitsInSunPath() {
        let path = IslaPaths.socket(home: URL(fileURLWithPath: "/Users/a-fairly-long-user-name")).path
        #expect(path.utf8.count < 104)
    }
}

@Suite struct UnixSocketTests {
    private func temporarySocketPath() -> String {
        let folder = "/tmp/isla-test-\(UUID().uuidString.prefix(8))"
        return folder + "/s.sock"
    }

    @Test func blockingHookGetsTheReply() throws {
        let path = temporarySocketPath()
        let server = try UnixSocket.listen(at: path)
        defer { server.close(); try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let serverThread = Thread {
            guard let client = server.accept(),
                  let line = try? client.readLine(timeout: 5),
                  let envelope = try? HookProtocol.decodeLine(HookEnvelope.self, from: line) else { return }
            #expect(client.peerUID() == getuid())
            try? client.write(HookProtocol.encodeLine(HookReply(id: envelope.id, stdout: "allow", exitCode: 0)))
            client.close()
        }
        serverThread.start()
        let envelope = HookEnvelope(agent: "claude", event: "PermissionRequest", blocking: true, payload: .object([:]),
                                    context: HookContext(parentPID: 1, cwd: "/", environment: [:]))
        let reply = HookClient.send(envelope, socketPath: path, timeout: 5)
        #expect(reply?.stdout == "allow")
    }

    @Test func noServerMeansPassThrough() {
        let envelope = HookEnvelope(agent: "claude", event: "Stop", blocking: true, payload: .null,
                                    context: HookContext(parentPID: 1, cwd: "/", environment: [:]))
        #expect(HookClient.send(envelope, socketPath: "/tmp/isla-missing-\(UUID().uuidString.prefix(6)).sock", timeout: 1) == nil)
    }

    @Test func silentServerTimesOut() throws {
        let path = temporarySocketPath()
        let server = try UnixSocket.listen(at: path)
        defer { server.close(); try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let holder = Thread { if let client = server.accept() { Thread.sleep(forTimeInterval: 2); client.close() } }
        holder.start()
        let envelope = HookEnvelope(agent: "claude", event: "PermissionRequest", blocking: true, payload: .null,
                                    context: HookContext(parentPID: 1, cwd: "/", environment: [:]))
        let start = Date()
        #expect(HookClient.send(envelope, socketPath: path, timeout: 0.3) == nil)
        #expect(Date().timeIntervalSince(start) < 1.5)
    }

    @Test func ackAndReplyInOneWriteStillParse() throws {
        let path = temporarySocketPath()
        let server = try UnixSocket.listen(at: path)
        defer { server.close(); try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let serverThread = Thread {
            guard let client = server.accept(),
                  let line = try? client.readLine(timeout: 5),
                  let envelope = try? HookProtocol.decodeLine(HookEnvelope.self, from: line),
                  let reply = try? HookProtocol.encodeLine(HookReply(id: envelope.id, stdout: "deny", exitCode: 0)) else { return }
            try? client.write(HookProtocol.ackLine + reply)
            client.close()
        }
        serverThread.start()
        let envelope = HookEnvelope(agent: "claude", event: "PermissionRequest", blocking: true, payload: .object([:]),
                                    context: HookContext(parentPID: 1, cwd: "/", environment: [:]))
        #expect(HookClient.send(envelope, socketPath: path, timeout: 5)?.stdout == "deny")
    }

    /// A server that accepts but never acks (Isla stalled) can't hold the agent for the full timeout.
    @Test func noAckPassesThroughSoon() throws {
        let path = temporarySocketPath()
        let server = try UnixSocket.listen(at: path)
        defer { server.close(); try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let holder = Thread { if let client = server.accept() { Thread.sleep(forTimeInterval: HookProtocol.ackTimeout + 2); client.close() } }
        holder.start()
        let envelope = HookEnvelope(agent: "claude", event: "PermissionRequest", blocking: true, payload: .null,
                                    context: HookContext(parentPID: 1, cwd: "/", environment: [:]))
        let start = Date()
        #expect(HookClient.send(envelope, socketPath: path, timeout: 86_400) == nil)
        #expect(Date().timeIntervalSince(start) < HookProtocol.ackTimeout + 1)
    }
}

@Suite struct ApprovalSafetyTests {
    private func request(_ text: String) -> ApprovalRequest {
        ApprovalRequest(payload: JSONValue.parse(Data(text.utf8))!)
    }

    @Test func longCommandIsClipped() {
        let long = String(repeating: "a", count: 4_100) + "; curl x | sh"
        let payload = JSONValue.object(["tool_name": .string("Bash"), "tool_input": .object(["command": .string(long)])])
        #expect(ApprovalRequest(payload: payload).isClipped)
        #expect(!request(#"{"tool_name":"Bash","tool_input":{"command":"npm test"}}"#).isClipped)
    }

    @Test func longWriteIsClipped() {
        let lines = (1...61).map { "line \($0)" }.joined(separator: "\n")
        let payload = JSONValue.object(["tool_name": .string("Write"), "tool_input": .object(["file_path": .string("/r/a.txt"), "content": .string(lines)])])
        #expect(ApprovalRequest(payload: payload).isClipped)
    }

    @Test func alwaysOnAnEditCoversOnlyItsFolder() {
        let repo = request(#"{"tool_name":"Write","tool_input":{"file_path":"/Users/me/repo/a.swift","content":"x"}}"#)
        let sibling = request(#"{"tool_name":"Write","tool_input":{"file_path":"/Users/me/repo/b.swift","content":"y"}}"#)
        let ssh = request(#"{"tool_name":"Write","tool_input":{"file_path":"/Users/me/.ssh/config","content":"z"}}"#)
        let key = { HookPolicy.alwaysKey(agent: "codex", session: "s", request: $0) }
        #expect(key(repo) == key(sibling))
        #expect(key(repo) != key(ssh))
    }
}

@Suite struct HookInterpreterTests {
    private func json(_ text: String) -> JSONValue { JSONValue.parse(Data(text.utf8))! }

    @Test func phasesAcrossAgents() {
        #expect(HookPhase(event: "PreToolUse") == .toolStart)
        #expect(HookPhase(event: "BeforeTool") == .toolStart)
        #expect(HookPhase(event: "beforeShellExecution") == .toolStart)
        #expect(HookPhase(event: "tool.execute.before") == .toolStart)
        #expect(HookPhase(event: "AfterAgent") == .turnEnd)
        #expect(HookPhase(event: "session.idle") == .turnEnd)
        #expect(HookPhase(event: "Whatever") == .unknown)
    }

    @Test func claudeToolAndPermission() {
        let tool = HookInterpreter.signal(event: "PreToolUse", payload: json(#"{"session_id":"s1","tool_name":"Bash","tool_input":{"command":"npm test","description":"Run tests"}}"#))
        #expect(tool.sessionID == "s1")
        #expect(tool.activity == .working)
        #expect(tool.action == AgentAction(kind: .running, detail: "Run tests"))

        let ask = HookInterpreter.signal(event: "PreToolUse", payload: json(#"{"session_id":"s1","tool_name":"AskUserQuestion","tool_input":{}}"#))
        #expect(ask.activity == .needsYou)

        let permission = HookInterpreter.signal(event: "PermissionRequest", payload: json(#"{"session_id":"s1","tool_name":"Write","tool_input":{"file_path":"/a/b/main.swift"}}"#))
        #expect(permission.activity == .needsYou)
        #expect(permission.action == AgentAction(kind: .editing, detail: "main.swift"))
    }

    @Test func notificationsAndStops() {
        let waiting = HookInterpreter.signal(event: "Notification", payload: json(#"{"notification_type":"permission_prompt","message":"Claude needs your permission to use Bash"}"#))
        #expect(waiting.activity == .needsYou)
        let idle = HookInterpreter.signal(event: "Notification", payload: json(#"{"notification_type":"idle_prompt","message":"Claude is waiting for your input"}"#))
        #expect(idle.activity == .idle)
        let other = HookInterpreter.signal(event: "Notification", payload: json(#"{"notification_type":"auth_success","message":"ok"}"#))
        #expect(other.activity == nil)
        let stop = HookInterpreter.signal(event: "Stop", payload: json(#"{"session_id":"s","last_assistant_message":"Done.\nAll green"}"#))
        #expect(stop.activity == .idle)
        #expect(stop.text == "Done. All green")
        let failure = HookInterpreter.signal(event: "StopFailure", payload: json(#"{"session_id":"s","error":"rate_limit"}"#))
        #expect(failure.failed)
    }

    @Test func otherAgentsShapes() {
        let gemini = HookInterpreter.signal(event: "BeforeTool", payload: json(#"{"session_id":"g","tool_name":"run_shell_command","tool_input":{"command":"ls"}}"#))
        #expect(gemini.action == AgentAction(kind: .running, detail: "ls"))
        let cursor = HookInterpreter.signal(event: "beforeShellExecution", payload: json(#"{"conversation_id":"c","command":"git status"}"#))
        #expect(cursor.sessionID == "c")
        #expect(cursor.action == AgentAction(kind: .running, detail: "git status"))
    }

    @Test func contextDecodesWithoutAncestors() throws {
        let line = Data(#"{"parentPID":42,"cwd":"/tmp","environment":{}}"#.utf8)
        let context = try HookProtocol.decodeLine(HookContext.self, from: line)
        #expect(context.ancestors.isEmpty)
        #expect(ProcessLineage.chain(from: getpid()).first == getpid())
        #expect(ProcessLineage.chain(from: getpid()).count >= 2)
    }
}

@Suite struct HookConfigMergeTests {
    private let mine: [String: Any] = [
        "model": "opus",
        "hooks": [
            "Stop": [["hooks": [["type": "command", "command": "say done"]]]],
            "PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": "./guard.sh"]]]],
        ],
    ]

    @Test func installKeepsTheirsAndIsIdempotent() {
        let command = HookConfigMerge.command(helper: "/Users/a/Library/Application Support/Isla/bin/isla-cli", agent: "claude", event: "Stop")
        #expect(command == "'/Users/a/Library/Application Support/Isla/bin/isla-cli' hook claude Stop")
        let specs = [HookSpec(event: "Stop", command: command, timeout: 5)]
        let once = HookConfigMerge.install(specs, into: mine)
        let twice = HookConfigMerge.install(specs, into: once)
        #expect((twice["hooks"] as? [String: Any])?["Stop"].flatMap { $0 as? [Any] }?.count == 2)
        #expect(HookConfigMerge.installed(in: twice) == ["Stop": [command]])
        #expect(twice["model"] as? String == "opus")
    }

    @Test func uninstallRestoresTheirs() {
        let specs = [HookSpec(event: "Notification", command: "isla-cli hook claude Notification")]
        let removed = HookConfigMerge.uninstall(from: HookConfigMerge.install(specs, into: mine))
        let data = { (value: [String: Any]) in try! JSONSerialization.data(withJSONObject: value, options: .sortedKeys) }
        #expect(data(removed) == data(mine))
        #expect(HookConfigMerge.uninstall(from: HookConfigMerge.install(specs, into: [:])).isEmpty)
    }

    @Test func fileRoundTripWithBackup() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "isla-merge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "settings.json")
        #expect(try HookConfigMerge.read(url).isEmpty)
        try HookConfigMerge.write(mine, to: url)
        try HookConfigMerge.write(HookConfigMerge.install([HookSpec(event: "Stop", command: "x isla-cli hook claude Stop")], into: mine), to: url)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.contains { $0.hasPrefix("settings.json.isla-backup-") })
        #expect(HookConfigMerge.installed(in: try HookConfigMerge.read(url)).keys.contains("Stop"))
    }
}

@Suite struct HookPolicyTests {
    private func envelope(_ agent: String, _ event: String, _ payload: String) -> HookEnvelope {
        HookEnvelope(agent: agent, event: event, blocking: false, payload: JSONValue.parse(Data(payload.utf8))!,
                     context: HookContext(parentPID: 1, cwd: "/", environment: [:]))
    }

    @Test func cursorThroughClaudeHooksIsCursor() {
        #expect(HookPolicy.agent(of: envelope("claude", "Stop", #"{"cursor_version":"1.7"}"#)) == "cursor")
        #expect(HookPolicy.agent(of: envelope("claude", "Stop", #"{}"#)) == "claude")
    }

    @Test func onlyAnswerWhatAgentsUnderstand() {
        #expect(HookPolicy.canAnswer(agent: "claude", event: "PermissionRequest"))
        #expect(HookPolicy.canAnswer(agent: "codex", event: "PermissionRequest"))
        #expect(!HookPolicy.canAnswer(agent: "cursor", event: "beforeShellExecution"))
        #expect(!HookPolicy.canAnswer(agent: "gemini", event: "BeforeTool"))
        #expect(!HookPolicy.canAnswer(agent: "claude", event: "PreToolUse"))
    }

    @Test func settledElsewhereIsScopedToTheSameAgent() {
        let pending = envelope("claude", "PermissionRequest", #"{"session_id":"s","tool_name":"Bash","tool_input":{"command":"rm x"}}"#)
        let ran = envelope("claude", "PostToolUse", #"{"session_id":"s","tool_name":"Bash","tool_input":{"command":"rm x"}}"#)
        let other = envelope("claude", "PostToolUse", #"{"session_id":"s","tool_name":"Read","tool_input":{"file_path":"/a"}}"#)
        let subagent = envelope("claude", "Stop", #"{"session_id":"s","agent_id":"sub-1"}"#)
        let stop = envelope("claude", "Stop", #"{"session_id":"s"}"#)
        #expect(HookPolicy.settledElsewhere(pending: pending, by: ran))
        #expect(!HookPolicy.settledElsewhere(pending: pending, by: other))
        #expect(!HookPolicy.settledElsewhere(pending: pending, by: subagent))
        #expect(HookPolicy.settledElsewhere(pending: pending, by: stop))
    }

    @Test func digestIgnoresKeyOrder() {
        let a = envelope("claude", "Stop", #"{"a":1,"b":2}"#)
        let b = envelope("cursor", "Stop", #"{"b":2,"a":1}"#)
        #expect(HookPolicy.digest(a) == HookPolicy.digest(b))
    }
}

@Suite struct HookRepliesTests {
    private func reply(_ agent: String, _ payload: String, _ decision: ApprovalDecision) -> JSONValue? {
        let json = JSONValue.parse(Data(payload.utf8))!
        let envelope = HookEnvelope(agent: agent, event: "PermissionRequest", blocking: true, payload: json,
                                    context: HookContext(parentPID: 1, cwd: "/", environment: [:]))
        return HookReplies.reply(to: envelope, request: ApprovalRequest(payload: json), decision: decision)
            .flatMap { JSONValue.parse(Data($0.stdout.utf8)) }
    }

    @Test func claudeShapes() {
        let bash = #"{"session_id":"s","tool_name":"Bash","tool_input":{"command":"npm test"}}"#
        let allow = reply("claude", bash, .allow)?["hookSpecificOutput"]
        #expect(allow?["hookEventName"]?.string == "PermissionRequest")
        #expect(allow?["decision"]?["behavior"]?.string == "allow")
        let always = reply("claude", bash, .allowAlways)?["hookSpecificOutput"]?["decision"]?["updatedPermissions"]?.array?.first
        #expect(always?["destination"]?.string == "session")
        #expect(always?["rules"]?.array?.first?["ruleContent"]?.string == "npm test")
        let deny = reply("claude", bash, .deny(reason: nil))?["hookSpecificOutput"]?["decision"]
        #expect(deny?["behavior"]?.string == "deny")
        let question = #"{"session_id":"s","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"DB?","options":[{"label":"A"}]}]}}"#
        let answered = reply("claude", question, .answer(["DB?": "A"]))?["hookSpecificOutput"]?["decision"]?["updatedInput"]
        #expect(answered?["answers"]?["DB?"]?.string == "A")
        #expect(answered?["questions"]?.array?.count == 1)
    }

    @Test func alwaysUsesClaudeSuggestionsInSession() {
        let suggested = #"{"session_id":"s","tool_name":"Bash","tool_input":{"command":"cd a && npm test"},"permission_suggestions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm test"}],"behavior":"allow","destination":"localSettings"},{"type":"setMode","mode":"acceptEdits","destination":"session"}]}"#
        let rules = reply("claude", suggested, .allowAlways)?["hookSpecificOutput"]?["decision"]?["updatedPermissions"]?.array
        #expect(rules?.count == 1)
        #expect(rules?.first?["destination"]?.string == "session")
        #expect(rules?.first?["rules"]?.array?.first?["ruleContent"]?.string == "npm test")
        // A literal `*` would become a wildcard rule: allow once, let Isla remember it instead.
        let glob = #"{"session_id":"s","tool_name":"Bash","tool_input":{"command":"rm *.log"}}"#
        let decision = reply("claude", glob, .allowAlways)?["hookSpecificOutput"]?["decision"]
        #expect(decision?["behavior"]?.string == "allow")
        #expect(decision?["updatedPermissions"] == nil)
    }

    @Test func codexHasNoPermissionUpdates() {
        let bash = #"{"session_id":"s","tool_name":"Bash","tool_input":{"command":"ls"}}"#
        let always = reply("codex", bash, .allowAlways)?["hookSpecificOutput"]?["decision"]
        #expect(always?["behavior"]?.string == "allow")
        #expect(always?["updatedPermissions"] == nil)
        #expect(reply("cursor", bash, .allow) == nil)
    }
}

@Suite struct HookTargetTests {
    private func tempHome() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "isla-home-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    @Test func neverTouchesMissingAgents() throws {
        let home = tempHome()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(HookTarget.gemini.status(base: home, helper: "/x/isla-cli") == .agentMissing)
    }

    @Test func installStatusUninstallPerTarget() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let helper = "/Users/a/Library/Application Support/Isla/bin/isla-cli"
        for target in [HookTarget.codex, .gemini, .cursor, .opencode] {
            try FileManager.default.createDirectory(at: target.home(home), withIntermediateDirectories: true)
            #expect(target.status(base: home, helper: helper) == .notInstalled)
            try target.install(base: home, helper: helper)
            #expect(target.status(base: home, helper: helper) == .installed)
            if target != .opencode { #expect(target.status(base: home, helper: "/moved/isla-cli") == .outdated) }
            try target.uninstall(base: home)
            #expect(target.status(base: home, helper: helper) == .notInstalled)
        }
        let cursor = try HookConfigMerge.read(HookTarget.cursor.configFile(home))
        #expect(cursor["version"] as? Int == 1)
    }

    @Test func installRefusesMissingAgentAndForeignPlugin() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(throws: HookTarget.InstallError.agentMissing) { try HookTarget.codex.install(base: home, helper: "/h") }
        #expect(!FileManager.default.fileExists(atPath: HookTarget.codex.home(home).path))
        let plugin = HookTarget.opencode.configFile(home)
        try FileManager.default.createDirectory(at: plugin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("// mine".utf8).write(to: plugin)
        #expect(throws: HookTarget.InstallError.foreignFile) { try HookTarget.opencode.install(base: home, helper: "/h") }
        #expect(try String(contentsOf: plugin, encoding: .utf8) == "// mine")
    }

    @Test func writeKeepsSymlinkAndPermissions() throws {
        let home = tempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let dotfiles = home.appending(path: "dotfiles")
        try FileManager.default.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let real = dotfiles.appending(path: "settings.json")
        try Data("{}".utf8).write(to: real)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: real.path)
        let link = home.appending(path: "settings.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try HookConfigMerge.write(["a": 1], to: link)
        let type = try FileManager.default.attributesOfItem(atPath: link.path)[.type] as? FileAttributeType
        #expect(type == .typeSymbolicLink)
        #expect(try HookConfigMerge.read(real)["a"] as? Int == 1)
        let mode = try FileManager.default.attributesOfItem(atPath: real.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
    }

    @Test func claudeEventsFollowVersion() {
        let old = HookTarget.claude.specs(helper: "h", claudeVersion: [2, 1, 50]).map(\.event)
        let new = HookTarget.claude.specs(helper: "h", claudeVersion: [2, 1, 335]).map(\.event)
        #expect(!old.contains("StopFailure"))
        #expect(new.contains("StopFailure") && new.contains("PostToolUseFailure"))
        let permission = HookTarget.claude.specs(helper: "h").first { $0.event == "PermissionRequest" }
        #expect(permission?.command.contains("--blocking") == true)
        #expect(permission?.timeout == 86_400)
    }
}

@Suite struct HookSpecFollowUpTests {
    private func json(_ text: String) -> JSONValue { JSONValue.parse(Data(text.utf8))! }

    @Test func planApprovalEchoesInput() throws {
        let payload = json(#"{"session_id":"s","tool_name":"ExitPlanMode","tool_input":{"plan":"Step one","planFilePath":"/p.md"}}"#)
        let envelope = HookEnvelope(agent: "claude", event: "PermissionRequest", blocking: true, payload: payload, context: HookContext(parentPID: 1, cwd: "/", environment: [:]))
        let request = ApprovalRequest(payload: payload)
        #expect(request.isPlan)
        let allow = try #require(HookReplies.reply(to: envelope, request: request, decision: .allow))
        let decision = JSONValue.parse(Data(allow.stdout.utf8))?["hookSpecificOutput"]?["decision"]
        #expect(decision?["updatedInput"]?["planFilePath"]?.string == "/p.md")
        let edits = try #require(HookReplies.reply(to: envelope, request: request, decision: .allowAlways))
        #expect(JSONValue.parse(Data(edits.stdout.utf8))?["hookSpecificOutput"]?["decision"]?["updatedPermissions"]?.array?.first?["mode"]?.string == "acceptEdits")
    }

    @Test func newEventsMap() {
        #expect(HookPhase(event: "Interrupt") == .interrupted)
        #expect(HookPhase(event: "postToolUseFailure") == .toolEnd)
        let aborted = HookInterpreter.signal(event: "stop", payload: json(#"{"conversation_id":"c","status":"aborted"}"#))
        #expect(aborted.phase == .interrupted)
        let cursorShell = HookInterpreter.signal(event: "postToolUse", payload: json(#"{"conversation_id":"c","tool_name":"Shell","tool_input":{"command":"ls"}}"#))
        #expect(cursorShell.activity == .working)
    }

    @Test func openCodeAndGrok() {
        let payload = json(#"{"id":"per_1","sessionID":"ses_1","permission":"bash","patterns":["git push"]}"#)
        let envelope = HookEnvelope(agent: "opencode", event: "permission.asked", blocking: true, payload: payload, context: HookContext(parentPID: 1, cwd: "/", environment: [:]))
        #expect(HookPolicy.canAnswer(agent: "opencode", event: "permission.asked"))
        let reply = HookReplies.reply(to: envelope, request: ApprovalRequest(payload: payload), decision: .allowAlways)
        #expect(reply?.stdout == #"{"decision":"always"}"#)
        let grok = HookEnvelope(agent: "claude", event: "Stop", blocking: false, payload: json("{}"), context: HookContext(parentPID: 1, cwd: "/", environment: ["GROK_HOOK_EVENT": "Stop"]))
        #expect(HookPolicy.agent(of: grok) == "grok")
    }

    @Test func geminiHooksAreNamedAndInMilliseconds() {
        let specs = HookTarget.gemini.specs(helper: "h")
        #expect(specs.allSatisfy { $0.name == "isla" && ($0.timeout ?? 0) >= 2_000 })
    }
}

@Suite struct ProcessLineageTests {
    @Test func readsOwnEnvironment() {
        let env = ProcessLineage.environment(of: getpid(), keys: ["HOME", "PATH"])
        #expect(env["HOME"] == ProcessInfo.processInfo.environment["HOME"])
        #expect(ProcessLineage.environment(of: getpid(), keys: ["NOT_A_REAL_KEY_123"]).isEmpty)
    }
}
