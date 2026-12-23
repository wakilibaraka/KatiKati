import Foundation
import SQLite3
import XCTest
@testable import KatiKati

final class AgentUsageTests: XCTestCase {

    func testStandaloneAISlotStartsHiddenInTheFreshPreset() {
        XCTAssertFalse(DockSlotLayout.default.visibleItems.contains(.aiTracking))
        XCTAssertEqual(DockSlotLayout.default.items.first { $0.item == .aiTracking }?.isHidden, true)
    }

    @MainActor
    func testAgentUsageStaysIdleWithoutDemandAndStopsCleanlyOnFinalRelease() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let hook = ClaudeHookConfig.logURL(home: home)
        try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: hook)
        defer { try? FileManager.default.removeItem(at: home) }

        let service = AgentUsageService(home: home)
        XCTAssertFalse(service.isMonitoring, "creating the service does no work")
        XCTAssertEqual(service.monitoringDemand, 0)
        XCTAssertEqual(service.watcherCount, 0)
        XCTAssertFalse(service.hasPendingWork)
        service.stopMonitoring()
        XCTAssertEqual(service.monitoringDemand, 0, "an unmatched stop changes nothing")

        service.startMonitoring()
        XCTAssertTrue(service.isMonitoring)
        XCTAssertEqual(service.monitoringDemand, 1)
        XCTAssertGreaterThanOrEqual(service.watcherCount, 1, "the visible consumer attaches the hook log watcher")
        service.startMonitoring()
        XCTAssertEqual(service.monitoringDemand, 2)
        XCTAssertTrue(service.isMonitoring)

        service.stopMonitoring()
        XCTAssertTrue(service.isMonitoring, "one consumer still needs the data")
        service.stopMonitoring()
        XCTAssertFalse(service.isMonitoring)
        XCTAssertEqual(service.monitoringDemand, 0)
        XCTAssertEqual(service.watcherCount, 0, "the final release closes every watcher")
        XCTAssertFalse(service.hasPendingWork)

        service.startMonitoring()
        XCTAssertTrue(service.isMonitoring, "re-enabling starts again")
        service.stopMonitoring()
        XCTAssertFalse(service.isMonitoring)
    }

    func testAIQuotaPrefersFreshGlobalWindowAndOrdersFutureResets() {
        let now = Date(timeIntervalSince1970: 1000)
        let limits = AgentLimits(provider: .claude, windows: [
            AgentLimitWindow(id: "past", kind: .session, minutes: nil, scope: nil,
                             usedPercent: 100, resetsAt: now),
            AgentLimitWindow(id: "weekly", kind: .weekly, minutes: nil, scope: nil,
                             usedPercent: 50, resetsAt: now.addingTimeInterval(400)),
            AgentLimitWindow(id: "scoped", kind: .weekly, minutes: nil, scope: "Model",
                             usedPercent: 100, resetsAt: nil, estimatedResetsAt: now.addingTimeInterval(200))
        ], observedAt: now)
        let accounts = AIQuotaAccount.local([.claude: limits], now: now)
        XCTAssertEqual(accounts.first?.headline?.id, "weekly")
        let resets = AIQuotaReset.upcoming(accounts, now: now)
        XCTAssertEqual(resets.map(\.quota.id), ["scoped", "weekly"])
        XCTAssertEqual(resets.map(\.quota.estimated), [true, false])
    }

    func testRecentActivityKeepsNewestObservationAndSeparatesProviders() {
        let start = Date(timeIntervalSince1970: 1000)
        let active = AgentLiveTurn(id: "same", provider: .codex, model: "model", project: "project",
                                   started: start, lastActivity: start, tokens: .init(), cost: 0, isActive: true)
        var finished = active
        finished.lastActivity = start.addingTimeInterval(10)
        finished.isActive = false
        let claude = AgentLiveTurn(id: active.id, provider: .claude, model: "model", project: "project",
                                   started: start, lastActivity: start, tokens: .init(), cost: 0, isActive: true)
        let snapshot = AgentUsageSnapshot(activeTurn: active, recentTurns: [finished, claude])
        XCTAssertEqual(snapshot.distinctRecentTurns, [claude, finished])
    }

    func testTokenAggregationAndHitRate() {
        var t1 = AgentTokens(input: 1000, cacheWrite: 200, cacheRead: 800, output: 500, reasoning: 100)
        let t2 = AgentTokens(input: 500, cacheWrite: 100, cacheRead: 400, output: 250, reasoning: 50)

        t1 += t2
        XCTAssertEqual(t1.input, 1500)
        XCTAssertEqual(t1.cacheWrite, 300)
        XCTAssertEqual(t1.cacheRead, 1200)
        XCTAssertEqual(t1.output, 750)
        XCTAssertEqual(t1.reasoning, 150)
        XCTAssertEqual(t1.total, 3750)
        XCTAssertEqual(t1.prompt, 3000)

        // Cache hit rate = cacheRead / prompt = 1200 / 3000 = 0.40 (40%)
        XCTAssertEqual(t1.cacheHitRate, 0.4, accuracy: 0.001)
    }

    func testPricingCalculationForClaude37Sonnet() {
        // 1,000,000 input ($3.00), 100,000 output ($1.50), 500,000 cache read ($0.15)
        let tokens = AgentTokens(input: 1_000_000, cacheWrite: 0, cacheRead: 500_000, output: 100_000, reasoning: 0)
        let (cost, savings) = AgentPricing.cost(tokens: tokens, model: "claude-3-7-sonnet-20250219")

        // Expected cost: $3.00 + $1.50 + $0.15 = $4.65
        XCTAssertEqual(cost, 4.65, accuracy: 0.01)
        // Savings on cache read: 500k * ($3.00 - $0.30) / 1M = 0.5 * $2.70 = $1.35
        XCTAssertEqual(savings, 1.35, accuracy: 0.01)
    }

    func testModelDisplayNameFormatting() {
        XCTAssertEqual(AgentPricing.displayName("claude-3-7-sonnet-20250219"), "Claude 3.7 Sonnet")
        XCTAssertEqual(AgentPricing.displayName("claude-3-5-haiku-20241022"), "Claude 3.5 Haiku")
        XCTAssertEqual(AgentPricing.displayName("claude-3-opus-20240229"), "Claude 3 Opus")
        XCTAssertEqual(AgentPricing.displayName("gpt-4o-2024-08-06"), "GPT-4o")
        XCTAssertEqual(AgentPricing.displayName("gpt-4o-mini"), "GPT-4o mini")
    }

    func testPlanUsageHistoryParsing() {
        let sampleJSON = """
        {
            "version": 2,
            "samples": [
                {
                    "t": 1791961064981,
                    "org": "f9512503-5c71-4dd0-b375-640a3129750a",
                    "u": {
                        "fh": 25.0,
                        "sd": 80.0
                    }
                }
            ]
        }
        """.data(using: .utf8)!

        let limits = AgentClaudeParser.parsePlanUsageHistory(data: sampleJSON, now: Date(timeIntervalSince1970: 1791961064.981))
        XCTAssertNotNil(limits)
        XCTAssertEqual(limits?.provider, .claude)
        XCTAssertEqual(limits?.windows.count, 2)

        guard let sessionWindow = limits?.windows.first(where: { $0.kind == .session }),
              let weeklyWindow = limits?.windows.first(where: { $0.kind == .weekly }) else {
            XCTFail("Expected session and weekly windows")
            return
        }
        XCTAssertEqual(sessionWindow.usedPercent, 25.0)
        XCTAssertEqual(sessionWindow.usedFraction, 0.25, accuracy: 0.001)
        XCTAssertEqual(sessionWindow.remainingFraction, 0.75, accuracy: 0.001)

        XCTAssertEqual(weeklyWindow.usedPercent, 80.0)
        XCTAssertEqual(weeklyWindow.usedFraction, 0.80, accuracy: 0.001)
    }

    func testJSONLTranscriptLineParsing() {
        let line = """
        {"type":"assistant","message":{"model":"claude-3-7-sonnet","usage":{"input_tokens":1200,"output_tokens":350,"cache_read_input_tokens":800,"cache_creation_input_tokens":100}},"timestamp":"2026-10-15T00:00:00Z"}
        """

        let result = AgentClaudeParser.parseJSONLLine(line)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.model, "claude-3-7-sonnet")
        XCTAssertEqual(result?.tokens.input, 1200)
        XCTAssertEqual(result?.tokens.output, 350)
        XCTAssertEqual(result?.tokens.cacheRead, 800)
        XCTAssertEqual(result?.tokens.cacheWrite, 100)
    }

    // Phase 48c — OpenCode session times are unix milliseconds, not seconds.
    func testOpenCodeMillisDayBoundary() {
        let now = Date()
        let todayMillis = Int64(now.timeIntervalSince1970 * 1000)
        XCTAssertTrue(AgentOpenCodeParser.isToday(millis: todayMillis, now: now))
        // The same digits read as seconds would land in 1970 — never today.
        XCTAssertFalse(AgentOpenCodeParser.isToday(millis: Int64(now.timeIntervalSince1970), now: now))
        let yesterdayMillis = todayMillis - 86_400_000
        XCTAssertFalse(AgentOpenCodeParser.isToday(millis: yesterdayMillis, now: now))
    }

    func testOpenCodeModelBlobUnpacksToId() {
        XCTAssertEqual(
            AgentOpenCodeParser.modelName(from: #"{"id":"space-bunny-free","providerID":"opencode"}"#),
            "space-bunny-free"
        )
        XCTAssertEqual(AgentOpenCodeParser.modelName(from: "gpt-4o"), "gpt-4o")
        XCTAssertNil(AgentOpenCodeParser.modelName(from: nil))
        XCTAssertNil(AgentOpenCodeParser.modelName(from: ""))
    }

    // Phase 48c — the reader against a real (temporary) store: today's rows counted,
    // older rows ignored, explicit columns only.
    func testOpenCodeReaderCountsTodayOnly() throws {
        let dbPath = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".db").path
        defer { try? FileManager.default.removeItem(atPath: dbPath) }

        var setup: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &setup), SQLITE_OK)
        guard let db = setup else { XCTFail("could not create temp db"); return }
        defer { sqlite3_close(db) }
        let create = """
        CREATE TABLE session (cost REAL DEFAULT 0 NOT NULL, tokens_input INTEGER DEFAULT 0 NOT NULL,
        tokens_output INTEGER DEFAULT 0 NOT NULL, tokens_reasoning INTEGER DEFAULT 0 NOT NULL,
        tokens_cache_read INTEGER DEFAULT 0 NOT NULL, tokens_cache_write INTEGER DEFAULT 0 NOT NULL,
        model TEXT, title TEXT, directory TEXT, time_updated INTEGER NOT NULL)
        """
        XCTAssertEqual(sqlite3_exec(db, create, nil, nil, nil), SQLITE_OK)
        let now = Date()
        let todayMillis = Int64(now.timeIntervalSince1970 * 1000)
        let oldMillis = todayMillis - 3 * 86_400_000
        let insert = "INSERT INTO session VALUES (1.5, 100, 50, 0, 0, 0, 'm', 'Proj', '/tmp', \(todayMillis));" +
            "INSERT INTO session VALUES (9.0, 900, 900, 0, 0, 0, 'm', 'Old', '/tmp', \(oldMillis));"
        XCTAssertEqual(sqlite3_exec(db, insert, nil, nil, nil), SQLITE_OK)

        let result = AgentOpenCodeReader.read(dbPath: dbPath, now: now)
        XCTAssertTrue(result.read)
        XCTAssertEqual(result.rows.count, 1)
        XCTAssertEqual(result.rows.first?.tokens.input, 100)
        XCTAssertEqual(result.rows.first?.storeCost ?? -1, 1.5, accuracy: 0.001)
        XCTAssertEqual(result.rows.first?.project, "Proj")
    }

    func testOpenCodeReaderReportsUnreadableStore() {
        let result = AgentOpenCodeReader.read(dbPath: "/nonexistent-\(UUID().uuidString)/opencode.db")
        XCTAssertFalse(result.read)
        XCTAssertTrue(result.rows.isEmpty)
    }

    // Phase 48c — Copilot's sessions/turns carry ids and message text, no token or cost
    // columns: checked, never counted. A schema that actually records accounting flips the gate.
    func testCopilotGateRejectsMessageTextSchema() {
        XCTAssertFalse(AgentCopilotParser.hasAccounting(columns: [
            "id", "cwd", "repository", "summary", "session_id", "turn_index",
            "user_message", "assistant_response", "timestamp"
        ]))
        XCTAssertTrue(AgentCopilotParser.hasAccounting(columns: ["session_id", "input_tokens", "output_tokens"]))
    }

    func testCopilotReaderYieldsNothingForCurrentStore() throws {
        let dbPath = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".db").path
        defer { try? FileManager.default.removeItem(atPath: dbPath) }
        var setup: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbPath, &setup), SQLITE_OK)
        guard let db = setup else { XCTFail("could not create temp db"); return }
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE turns (id INTEGER PRIMARY KEY, session_id TEXT, user_message TEXT)", nil, nil, nil), SQLITE_OK)
        let result = AgentCopilotReader.read(dbPath: dbPath)
        XCTAssertFalse(result.read)
        XCTAssertTrue(result.rows.isEmpty)
    }

    // Phase 48c — Codex rollout scan is tolerant: the token_count envelope evolves,
    // so any nested usage object counts; a line without one does not.
    func testCodexTokenCountLine() {
        let line = #"{"timestamp":"2026-10-17T10:00:00Z","payload":{"type":"token_count","info":{"input_tokens":60,"output_tokens":40,"model":"gpt-5.6"}}}"#
        let parsed = AgentCodexParser.parseJSONLLine(line)
        XCTAssertEqual(parsed?.tokens.input, 60)
        XCTAssertEqual(parsed?.tokens.output, 40)
        XCTAssertEqual(parsed?.model, "gpt-5.6")
    }

    func testCodexLineWithoutUsageYieldsNothing() {
        XCTAssertNil(AgentCodexParser.parseJSONLLine(#"{"type":"session_meta","model":"gpt-5.6"}"#))
        XCTAssertNil(AgentCodexParser.parseJSONLLine("not json at all"))
    }

    // Phase 48c — the page names exactly the stores read and says which cost is whose.
    func testSnapshotSourceAttribution() {
        var snapshot = AgentUsageSnapshot()
        XCTAssertEqual(snapshot.sourceNames, "")
        XCTAssertEqual(snapshot.costBasisLine, "")
        XCTAssertNil(snapshot.lastMeasuredModel)

        snapshot.sourcesRead = [.claude, .opencode]
        snapshot.providerToday = [
            .claude: AgentProviderDay(tokens: AgentTokens(input: 10, output: 5), cost: 0.01, costIsStoreReported: false),
            .opencode: AgentProviderDay(tokens: AgentTokens(input: 20, output: 1), cost: 0.0, costIsStoreReported: true)
        ]
        snapshot.recentTurns = [AgentLiveTurn(id: "1", provider: .opencode, model: "space-bunny-free",
                                              project: "p", started: Date(), lastActivity: Date(),
                                              tokens: AgentTokens(), cost: 0, isActive: false)]
        XCTAssertEqual(snapshot.sourceNames, "Claude · OpenCode")
        XCTAssertEqual(snapshot.costBasisLine, "Claude estimated · OpenCode reported")
        XCTAssertEqual(snapshot.lastMeasuredModel, "space-bunny-free")
    }

    func testUsageMetricsMergeIntervalsAndBuildHeatmapAndStreak() {
        let calendar = Calendar(identifier: .gregorian)
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let intervals = [
            (start: end.addingTimeInterval(-240), end: end.addingTimeInterval(-120)),
            (start: end.addingTimeInterval(-180), end: end),
            (start: end.addingTimeInterval(-10_000), end: end.addingTimeInterval(-9_900))
        ]
        XCTAssertEqual(AgentUsageMetrics.activeDuration(intervals: intervals), 340, accuracy: 0.001)

        let today = ScreenTimeLedger.dayKey(end, calendar: calendar)
        let yesterday = ScreenTimeLedger.dayKey(end.addingTimeInterval(-86_400), calendar: calendar)
        let costs = [yesterday: 2.0, today: 1.0]
        XCTAssertEqual(Array(AgentUsageMetrics.heatmap(dailyCosts: costs, endingAt: end, calendar: calendar).suffix(2)), [2.0, 1.0])
        XCTAssertEqual(AgentUsageMetrics.streakDays(dailyCosts: costs, endingAt: end, calendar: calendar), 2)
        XCTAssertEqual(AgentUsageMetrics.streakDays(activeDays: [yesterday, today], endingAt: end, calendar: calendar), 2)
    }

    // Phase 52a — fixtures below follow the shapes actually on disk in October 2026
    // (Claude Code 2.1.300 transcripts, Codex 0.144 rollouts), not the shapes the parsers
    // were first written against. Values are synthetic; only the envelopes are real.
    func testClaudeCurrentTranscriptLineCountsCacheOnce() throws {
        // Real assistant lines nest cache_creation and output_tokens_details beside the
        // parent totals; the parent cache_creation_input_tokens already includes the breakdown.
        let line = #"""
        {"type":"assistant","uuid":"00000000-0000-0000-0000-000000000000","timestamp":"2026-10-20T09:15:00.000Z","sessionId":"fixture","cwd":"/tmp/project","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":12,"cache_creation_input_tokens":900,"cache_read_input_tokens":5400,"output_tokens":300,"cache_creation":{"ephemeral_1h_input_tokens":900,"ephemeral_5m_input_tokens":0},"output_tokens_details":{"thinking_tokens":120},"service_tier":"standard"}}}
        """#
        let parsed = try XCTUnwrap(AgentClaudeParser.parseJSONLLine(line))
        XCTAssertEqual(parsed.model, "claude-sonnet-5-5")
        XCTAssertEqual(parsed.tokens.input, 12)
        XCTAssertEqual(parsed.tokens.cacheWrite, 900)
        XCTAssertEqual(parsed.tokens.cacheRead, 5400)
        XCTAssertEqual(parsed.tokens.output, 300)
        // Thinking tokens stay inside output_tokens: adding them again would inflate cost.
        XCTAssertEqual(parsed.tokens.total, 6612)
        // Real timestamps carry milliseconds; the plain ISO8601 parse returns nil for them.
        let expected = try XCTUnwrap(Self.iso8601WithMillis.date(from: "2026-10-20T09:15:00.000Z"))
        XCTAssertEqual(parsed.timestamp?.timeIntervalSince1970, expected.timeIntervalSince1970)
    }

    func testClaudeCacheWriteFallsBackToBreakdown() {
        // 6 of 7,920 real lines carry cache_creation_input_tokens 0 beside a non-zero 1h
        // ephemeral count; reading only the parent silently drops those writes.
        let line = #"{"type":"assistant","message":{"model":"claude-sonnet-5-5","usage":{"input_tokens":5,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":1,"cache_creation":{"ephemeral_1h_input_tokens":1249,"ephemeral_5m_input_tokens":0}}}}"#
        let parsed = AgentClaudeParser.parseJSONLLine(line)
        XCTAssertEqual(parsed?.tokens.cacheWrite, 1249)
        XCTAssertEqual(parsed?.tokens.total, 1255)
    }

    func testClaudeSyntheticLineIsNotATurn() {
        // Claude Code writes `<synthetic>` assistant lines with an all-zero usage block;
        // they are not API turns and must not become zero-token entries.
        let line = #"{"type":"assistant","message":{"model":"<synthetic>","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0}},"timestamp":"2026-10-20T09:15:00.000Z"}"#
        XCTAssertNil(AgentClaudeParser.parseJSONLLine(line))
    }

    func testClaudePlanHistoryUsesTheLatestSample() throws {
        // The real file is append-ordered; the newest sample is last and wins.
        let json = #"""
        {"version":2,"samples":[
          {"t":1792397400000,"org":"org-a","u":{"fh":25,"sd":80}},
          {"t":1792487700000,"org":"org-b","u":{"fh":12,"sd":63}}
        ]}
        """#
        let now = Date(timeIntervalSince1970: 1792487700)
        let limits = try XCTUnwrap(AgentClaudeParser.parsePlanUsageHistory(data: Data(json.utf8), now: now))
        XCTAssertEqual(limits.observedAt, now)
        let session = try XCTUnwrap(limits.windows.first { $0.kind == .session })
        let weekly = try XCTUnwrap(limits.windows.first { $0.kind == .weekly })
        XCTAssertEqual(session.usedPercent, 12)
        XCTAssertEqual(weekly.usedPercent, 63)
        XCTAssertEqual(session.resetsAt?.timeIntervalSince1970, now.addingTimeInterval(300 * 60).timeIntervalSince1970)
        XCTAssertEqual(weekly.resetsAt?.timeIntervalSince1970, now.addingTimeInterval(7 * 86_400).timeIntervalSince1970)
    }

    // Codex's rollout envelope as written in 2026: ordinal + payload, usage only in token_count.
    func testCodexCurrentRolloutLinesWithoutTokensYieldNothing() {
        let lines = [
            #"{"ordinal":1,"type":"session_meta","payload":{"id":"fixture","cli_version":"0.144.1","context_window":272000}}"#,
            #"{"ordinal":2,"type":"event_msg","payload":{"type":"task_started","model_context_window":272000,"turn_id":"t1"}}"#,
            #"{"ordinal":3,"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"ok"}]}}"#,
            #"{"ordinal":4,"type":"event_msg","payload":{"type":"item_completed","thread_id":"th","turn_id":"t1","item":{"type":"reasoning"}}}"#,
            #"{"ordinal":5,"type":"event_msg","payload":{"type":"task_complete","turn_id":"t1","duration_ms":1000}}"#
        ]
        for line in lines {
            XCTAssertNil(AgentCodexParser.parseJSONLLine(line), line)
        }
    }

    func testCodexTokenCountCountsTheTurnNotTheSessionTotal() throws {
        // Current protocol: info.last_token_usage is this turn, info.total_token_usage is the
        // whole session. The service sums lines, so reading the total would multiply usage by
        // the turn index. Keys are the current `cached_input_tokens` / `reasoning_output_tokens`.
        let line = #"{"ordinal":42,"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":880000,"cached_input_tokens":640000,"cache_write_input_tokens":0,"output_tokens":52000,"reasoning_output_tokens":9000,"total_tokens":941000},"last_token_usage":{"input_tokens":120,"cached_input_tokens":20,"cache_write_input_tokens":7,"output_tokens":30,"reasoning_output_tokens":10,"total_tokens":177},"model_context_window":272000},"rate_limits":null}}"#
        let parsed = try XCTUnwrap(AgentCodexParser.parseJSONLLine(line))
        XCTAssertEqual(parsed.tokens.input, 120)
        XCTAssertEqual(parsed.tokens.cacheRead, 20)
        XCTAssertEqual(parsed.tokens.cacheWrite, 7)
        XCTAssertEqual(parsed.tokens.reasoning, 10)
        XCTAssertEqual(parsed.tokens.total, 177)
    }

    func testCodexTokenCountIsIndependentOfKeyOrder() throws {
        // The two usage objects used to be picked by dictionary order, so the same event could
        // read as the session total or as one turn depending on how JSONSerialization ordered it.
        let last = #"{"input_tokens":120,"output_tokens":30}"#
        let total = #"{"input_tokens":880000,"output_tokens":52000}"#
        for info in ["{\"last_token_usage\":\(last),\"total_token_usage\":\(total)}",
                     "{\"total_token_usage\":\(total),\"last_token_usage\":\(last)}"] {
            let line = "{\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"info\":\(info)}}"
            let parsed = try XCTUnwrap(AgentCodexParser.parseJSONLLine(line))
            XCTAssertEqual(parsed.tokens.input, 120, line)
            XCTAssertEqual(parsed.tokens.output, 30, line)
        }
    }

    func testCodexTokenCountWithoutInfoYieldsNothing() {
        // Rate-limit-only updates carry no usable info block.
        let line = #"{"type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"primary_used_percent":12}}}"#
        XCTAssertNil(AgentCodexParser.parseJSONLLine(line))
    }

    // Phase 52c — the hook is written into a file the user owns, so install has to be exact:
    // other settings and hooks survive, a second install changes nothing, removal is narrow.
    func testClaudeHookInstallKeepsUnknownKeysAndIsIdempotent() throws {
        let original: [String: Any] = [
            "model": "opus",
            "permissions": ["allow": ["Bash(ls)"]],
            "hooks": ["PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": "echo keep"]]]]]
        ]
        let once = try ClaudeHookConfig.install(into: try json(original))
        XCTAssertEqual(try ClaudeHookConfig.install(into: once), once)

        let installed = try object(once)
        XCTAssertEqual(installed["model"] as? String, "opus")
        XCTAssertEqual((installed["permissions"] as? [String: Any])?["allow"] as? [String], ["Bash(ls)"])
        let hooks = try XCTUnwrap(installed["hooks"] as? [String: Any])
        XCTAssertEqual((hooks["PreToolUse"] as? [[String: Any]])?.count, 1)
        for event in ClaudeHookEvent.allCases {
            let groups = try XCTUnwrap(hooks[event.rawValue] as? [[String: Any]], event.rawValue)
            XCTAssertEqual(groups.count, 1, event.rawValue)
            let entries = try XCTUnwrap(groups.first?["hooks"] as? [[String: Any]])
            XCTAssertEqual(entries.count, 1)
            let command = try XCTUnwrap(entries.first?["command"] as? String)
            XCTAssertTrue(command.contains(ClaudeHookConfig.marker))
            XCTAssertTrue(command.contains(event.rawValue))
        }

        // Uninstall takes ours and nothing else.
        let removed = try object(try ClaudeHookConfig.remove(from: once))
        let remaining = try XCTUnwrap(removed["hooks"] as? [String: Any])
        XCTAssertNil(remaining["UserPromptSubmit"])
        XCTAssertNil(remaining["Stop"])
        XCTAssertEqual((remaining["PreToolUse"] as? [[String: Any]])?.count, 1)
        XCTAssertEqual(removed["model"] as? String, "opus")
    }

    func testClaudeHookRemovalKeepsAnotherCommandSharingTheGroup() throws {
        let ours = ClaudeHookConfig.command(for: .idle)
        let root: [String: Any] = ["hooks": ["Stop": [["hooks": [
            ["type": "command", "command": "echo keep"],
            ["type": "command", "command": ours]
        ]]]]]
        let cleaned = try object(try ClaudeHookConfig.remove(from: try json(root)))
        let groups = try XCTUnwrap((cleaned["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual((groups[0]["hooks"] as? [[String: Any]])?.compactMap { $0["command"] as? String }, ["echo keep"])
    }

    func testClaudeHookRefusesMalformedSettings() {
        XCTAssertThrowsError(try ClaudeHookConfig.install(into: Data("not json".utf8)))
        XCTAssertThrowsError(try ClaudeHookConfig.install(into: Data("[1]".utf8)))
        XCTAssertThrowsError(try ClaudeHookConfig.remove(from: Data("".utf8)))
    }

    func testClaudeHookStatusTable() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func line(_ secondsAgo: TimeInterval, _ event: String) -> String {
            "\(Int(now.timeIntervalSince1970 - secondsAgo)) \(event)\n"
        }
        XCTAssertEqual(ClaudeHookStatus.workingOverride(log: line(5, "UserPromptSubmit"), now: now), true)
        XCTAssertEqual(ClaudeHookStatus.workingOverride(log: line(5, "Stop"), now: now), false)
        // Older than the 5-minute window: no override, the transcript mtime decides again.
        XCTAssertNil(ClaudeHookStatus.workingOverride(log: line(301, "Stop"), now: now))
        XCTAssertNil(ClaudeHookStatus.workingOverride(log: "", now: now))
        XCTAssertNil(ClaudeHookStatus.workingOverride(log: "garbage\n\n", now: now))
        XCTAssertNil(ClaudeHookStatus.workingOverride(log: line(5, "SessionEnd"), now: now))
        // The newest line wins, and a half-written tail is skipped rather than fatal.
        XCTAssertEqual(ClaudeHookStatus.workingOverride(log: line(60, "UserPromptSubmit") + line(5, "Stop"), now: now), false)
        XCTAssertEqual(ClaudeHookStatus.workingOverride(log: line(10, "Stop") + "partial", now: now), false)
        XCTAssertEqual(ClaudeHookStatus.workingOverride(log: line(10, "Stop") + line(2, "UserPromptSubmit"), now: now), true)
    }

    // The file write itself: one backup of the first real file, and an invalid file is never replaced.
    @MainActor
    func testClaudeHookInstallerBacksUpOnceAndRefusesInvalidFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = directory.appendingPathComponent("settings.json")
        try json(["model": "opus"]).write(to: settings)

        try ClaudeHookInstaller.setEnabled(true, settingsURL: settings)
        try ClaudeHookInstaller.setEnabled(false, settingsURL: settings)
        try ClaudeHookInstaller.setEnabled(true, settingsURL: settings)

        let backup = try object(try Data(contentsOf: directory.appendingPathComponent("settings.json.katikati-backup")))
        XCTAssertEqual(backup["model"] as? String, "opus")
        XCTAssertNil(backup["hooks"])

        let broken = Data("nope".utf8)
        try broken.write(to: settings)
        XCTAssertThrowsError(try ClaudeHookInstaller.setEnabled(true, settingsURL: settings))
        XCTAssertEqual(try Data(contentsOf: settings), broken)
    }

    private func json(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static let iso8601WithMillis: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    func testSnapshotFormatting() {
        var snapshot = AgentUsageSnapshot()
        snapshot.todayTokens = AgentTokens(input: 120_000, cacheWrite: 10_000, cacheRead: 50_000, output: 25_000, reasoning: 0)
        snapshot.todayCost = 1.42

        XCTAssertEqual(snapshot.formattedTodayCost, "$1.42")
        XCTAssertEqual(snapshot.formattedTodayTokens, "205.0k")
    }

    func testAgentBudgetPresetFractionAndCycling() {
        XCTAssertNil(AgentBudgetPreset.off.usedFraction(todayCost: 3.0))
        XCTAssertEqual(AgentBudgetPreset.light5.usedFraction(todayCost: 2.5) ?? -1, 0.5, accuracy: 1e-6)
        XCTAssertEqual(AgentBudgetPreset.light5.usedFraction(todayCost: 9.0) ?? -1, 1.0, accuracy: 1e-6)
        XCTAssertEqual(AgentBudgetPreset.off.next, .light5)
        XCTAssertEqual(AgentBudgetPreset.light5.next, .standard15)
        XCTAssertEqual(AgentBudgetPreset.standard15.next, .heavy50)
        XCTAssertEqual(AgentBudgetPreset.heavy50.next, .off)
    }

    // MARK: - Live Tool Call & AI Receipt Tests (Slice D-AgentLive)

    func testAgentToolCallFormattingAndParsing() {
        // Direct tool_use JSON
        let editJSON = """
        {"type":"tool_use","name":"Edit","input":{"file_path":"/Users/test/Code/File.swift","old_string":"let x = 1\\nlet y = 2","new_string":"let x = 10\\nlet y = 20\\nlet z = 30"}}
        """
        let toolCall = AgentClaudeParser.parseToolCallLine(editJSON)
        XCTAssertNotNil(toolCall)
        XCTAssertEqual(toolCall?.toolName, "Edit")
        XCTAssertEqual(toolCall?.targetPath, "/Users/test/Code/File.swift")
        XCTAssertEqual(toolCall?.addedLines, 3)
        XCTAssertEqual(toolCall?.deletedLines, 2)
        XCTAssertEqual(toolCall?.summary, "Edit · File.swift · +3/-2")

        // Bash command JSON
        let bashJSON = """
        {"type":"tool_use","name":"Bash","input":{"command":"git status"}}
        """
        let bashCall = AgentClaudeParser.parseToolCallLine(bashJSON)
        XCTAssertNotNil(bashCall)
        XCTAssertEqual(bashCall?.toolName, "Bash")
        XCTAssertEqual(bashCall?.summary, "Bash · git status")
    }

    func testAIStatsReceiptCalculator() {
        let tokens = AgentTokens(input: 10_000, cacheWrite: 2_000, cacheRead: 5_000, output: 4_000, reasoning: 500)
        let receipt = AIStatsReceiptCalculator.calculate(
            tokens: tokens,
            costUSD: 3.45,
            activeDuration: 7500, // 2h 5m
            linesAdded: 150,
            linesDeleted: 40,
            streakDays: 5
        )

        XCTAssertEqual(receipt.formattedDuration, "2h 5m")
        XCTAssertEqual(receipt.formattedCost, "$3.45")
        XCTAssertEqual(receipt.estimatedWords, 3000) // 4000 * 0.75
        XCTAssertEqual(receipt.formattedNetLines, "+150 / -40")
        XCTAssertEqual(receipt.streakDays, 5)
        XCTAssertEqual(receipt.items.count, 5)
        XCTAssertEqual(receipt.items[0].id, "time")
        XCTAssertEqual(receipt.items[1].id, "cost")
    }

    // MARK: - Slice 4.4: Lumabar Dual-Bar AI Limit Tile Tests

    func testAILimitBarTileSummary() {
        XCTAssertEqual(AILimitBarTileSummary.formatTokens(38_200_000, model: "Opus 4.5"), "Opus 4.5 • 38.2M")
        XCTAssertEqual(AILimitBarTileSummary.formatTokens(45_000, model: "Sonnet 3.7"), "Sonnet 3.7 • 45K")

        XCTAssertEqual(AILimitBarTileSummary.formatCountdown(seconds: 5940), "1h 39m") // 5940s = 1h 39m
        XCTAssertEqual(AILimitBarTileSummary.formatCountdown(seconds: 45), "1m")
        XCTAssertEqual(AILimitBarTileSummary.formatCountdown(seconds: 0), "0m")

        let summary = AILimitBarTileSummary(
            providerName: "Claude",
            sessionPercent: 74,
            sessionResetCountdown: "1h 39m",
            weeklyPercent: 45,
            weeklyResetDay: "Fri",
            tokenFormatted: "Opus 4.5 • 38.2M"
        )
        XCTAssertEqual(summary.providerName, "Claude")
        XCTAssertEqual(summary.sessionPercent, 74)
        XCTAssertEqual(summary.weeklyPercent, 45)
    }
}

/// MB-9: the hub's one-line agent summary.
final class AgentLoadoutSummaryTests: XCTestCase {
    func testCostIsCompactAndNeverShowsAFreeReadingForSpend() {
        XCTAssertEqual(AgentLoadoutSummary.compactCost(0), "$0.00")
        XCTAssertEqual(AgentLoadoutSummary.compactCost(0.004), "<$0.01")
        XCTAssertEqual(AgentLoadoutSummary.compactCost(1.234), "$1.23")
        XCTAssertEqual(AgentLoadoutSummary.compactCost(.nan), "$0.00")
    }

    func testBadgeCountsEnabledItems() {
        let items = [
            LoadoutItem(id: "a", name: "A", kind: .mcpServer, provider: .claudeCode, scope: .global, isEnabled: true, estimatedTokens: 10),
            LoadoutItem(id: "b", name: "B", kind: .skill, provider: .claudeCode, scope: .global, isEnabled: false, estimatedTokens: 10),
        ]
        XCTAssertEqual(AgentLoadoutSummary.enabledCount(items), 1)
        XCTAssertEqual(AgentLoadoutSummary.badge(cost: 0.5, enabled: 1, total: 2), "$0.50 · 1/2")
    }

    func testProfileCycleWraps() {
        XCTAssertEqual(AgentLoadoutSummary.nextProfile(after: .allOn), .leanCoding)
        XCTAssertEqual(AgentLoadoutSummary.nextProfile(after: .offlineLocal), .allOn)
    }

    func testCodexAppServerAndClaudeStatusLineParsers() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let codexJSON = Data("""
        {"result":{"rateLimits":{"primary":{"usedPercent":42.5,"windowDurationMins":300,"resetsAt":1700003600},"secondary":{"usedPercent":15,"windowDurationMins":10080,"resetsAt":1700500000}}}}
        """.utf8)
        let codex = try XCTUnwrap(CodexAppServerParser.parseRateLimits(data: codexJSON, now: now))
        XCTAssertEqual(codex.provider, .codex)
        XCTAssertEqual(codex.windows.count, 2)
        XCTAssertEqual(codex.windows[0].usedPercent, 42.5, accuracy: 0.001)
        XCTAssertEqual(codex.windows[1].kind, .weekly)

        // Independently optional window: only five_hour present, seven_day omitted (never fabricated as 0%).
        let claudeJSON = Data("""
        {"rate_limits":{"five_hour":{"used_percentage":68,"resets_at":"2026-12-18T18:00:00Z"}}}
        """.utf8)
        let claude = try XCTUnwrap(ClaudeStatusLineParser.parse(data: claudeJSON, now: now))
        XCTAssertEqual(claude.provider, .claude)
        XCTAssertEqual(claude.windows.count, 1)
        XCTAssertEqual(claude.windows[0].usedPercent, 68, accuracy: 0.001)

        let turn = AgentLiveTurn(
            id: "abc-123.jsonl-1700", provider: .claude, model: "Sonnet", project: "/tmp/KatiKati",
            started: now, lastActivity: now, tokens: AgentTokens(), cost: 0, isActive: false, isReady: true
        )
        XCTAssertTrue(turn.isReady)
        XCTAssertEqual(turn.resumeCommand, "claude --resume abc-123")
    }
}
