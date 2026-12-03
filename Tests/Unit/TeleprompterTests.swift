import AppKit
import XCTest
@testable import KatiKati

// Phase 37a — teleprompter pure rules.
final class TeleprompterTests: XCTestCase {
    func testTeleprompterDefaultMigrationRunsOnceAndDefaultsOff() {
        let suiteName = "TeleprompterDefaultMigrationTests.\(UUID())"
        let d = UserDefaults(suiteName: suiteName)!
        d.set(true, forKey: TeleprompterModel.enabledKey)
        NotchPage.migrateTeleprompterDefaultOff(in: d)
        XCTAssertFalse(d.bool(forKey: TeleprompterModel.enabledKey))
        XCTAssertTrue(d.bool(forKey: NotchPage.teleprompterDefaultMigrationKey))
        d.set(true, forKey: TeleprompterModel.enabledKey)
        NotchPage.migrateTeleprompterDefaultOff(in: d)
        XCTAssertTrue(d.bool(forKey: TeleprompterModel.enabledKey), "a later explicit opt-in survives")
    }
    @MainActor
    func testPlaybackHandsOffAndStopsWhenLastPresenterCloses() {
        let suite = "TeleprompterPlaybackTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("A saved script!!", forKey: "com.katikati.teleprompter.script")
        let model = TeleprompterModel(defaults: defaults)
        let notch = UUID()
        let floating = UUID()
        let inactiveNotch = UUID()

        model.present(notch)
        model.present(inactiveNotch)
        model.setReaderVisible(true, from: notch)
        model.setReaderVisible(true, from: inactiveNotch)
        model.nudge(12, from: inactiveNotch)
        model.nudge(4, from: notch)
        model.togglePlay(from: notch)
        model.present(floating, takeOver: true)
        model.setReaderVisible(true, from: floating)
        XCTAssertEqual(model.activePresenter, floating)
        XCTAssertTrue(model.isPlaying)
        XCTAssertEqual(model.progress, 0.25)

        model.dismiss(inactiveNotch)
        model.dismiss(floating)
        XCTAssertEqual(model.activePresenter, notch)
        XCTAssertTrue(model.isPlaying)
        model.dismiss(notch)
        XCTAssertNil(model.activePresenter)
        XCTAssertFalse(model.isPlaying)
        XCTAssertEqual(model.progress, 0.25)

        model.present(floating, takeOver: true)
        model.togglePlay(from: floating)
        model.script = "New script"
        XCTAssertEqual(model.progress, 0)
        XCTAssertFalse(model.isPlaying)
        XCTAssertEqual(defaults.string(forKey: "com.katikati.teleprompter.script"), "New script")
    }

    @MainActor
    func testManualModePausesAndPersistsWithoutRewinding() {
        let suite = "TeleprompterManualTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = TeleprompterModel(defaults: defaults)
        let notch = UUID()

        XCTAssertFalse(model.manual)
        model.script = "A saved script!!"
        model.present(notch)
        model.setReaderVisible(true, from: notch)
        model.nudge(4, from: notch)
        model.togglePlay(from: notch)
        XCTAssertTrue(model.isPlaying)

        model.manual = true
        XCTAssertFalse(model.isPlaying)
        XCTAssertEqual(model.progress, 0.25)
        model.togglePlay(from: notch)
        XCTAssertFalse(model.isPlaying)
        model.nudge(4, from: notch)
        XCTAssertEqual(model.progress, 0.5)
        XCTAssertTrue(TeleprompterModel(defaults: defaults).manual)

        model.manual = false
        XCTAssertFalse(model.isPlaying)
        model.togglePlay(from: notch)
        XCTAssertTrue(model.isPlaying)
        XCTAssertEqual(model.progress, 0.5)
        model.dismiss(notch)
    }

    func testVoiceGateHoldsBetweenSyllablesAndStopsInSilence() {
        var gate = TeleprompterVoiceGate()
        XCTAssertFalse(gate.allowsAdvance(at: 0))
        gate.observe(level: 0.02, at: 1)
        XCTAssertTrue(gate.allowsAdvance(at: 1.3))
        gate.observe(level: 0.001, at: 1.3)
        gate.observe(level: .infinity, at: 1.3)
        XCTAssertFalse(gate.allowsAdvance(at: 1.36))
        XCTAssertFalse(gate.allowsAdvance(at: 0.9))
        gate.observe(level: 0.01, at: 2, sensitivity: 0)
        XCTAssertFalse(gate.allowsAdvance(at: 2))
        gate.observe(level: 0.01, at: 2, sensitivity: 1)
        XCTAssertTrue(gate.allowsAdvance(at: 2))
    }

    @MainActor
    func testHidePausesTheActivePresenterAndPreservesTheCursor() {
        let suite = "TeleprompterHideTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = TeleprompterModel(defaults: defaults)
        let active = UUID()
        let inactive = UUID()
        model.script = "First cue. Second cue."
        model.present(active)
        model.present(inactive)
        model.jump(toCharacter: 11)
        model.togglePlay(from: active)
        model.hidePrompter(from: inactive)
        XCTAssertTrue(model.isPlaying)
        model.hidePrompter(from: active)
        XCTAssertFalse(model.isPlaying)
        XCTAssertFalse(model.isListening)
        XCTAssertEqual(model.cursor.character, 11)
    }

    func testCursorKeepsTheSameCharacterAcrossReflow() {
        let script = "One two three four five six seven"
        var cursor = TeleprompterCursor()
        cursor.shift(byCharacters: 14, in: script)   // inside "four" (index 13 is its leading space)
        XCTAssertEqual(cursor.character, 14)
        XCTAssertEqual(cursor.wordStart(in: script), 14)
        XCTAssertEqual(cursor.fraction(in: script), 14.0 / Double(script.count))
        // Re-laying out at another width does not change the anchor character.
        XCTAssertEqual(cursor.character, 14)
        XCTAssertEqual(TeleprompterCursor.character(forFraction: cursor.fraction(in: script), in: script), 14)
        // A cursor resting on the space before a word reports the previous word, not the next one.
        cursor.move(to: 13, in: script)
        XCTAssertEqual(cursor.wordStart(in: script), 8)
    }

    func testDocumentMapsTheSameRepeatedWordAfterMixedLanguageText() {
        let prefix = "A👩🏿‍💻e\u{301} 中文 العربية go "
        let document = TeleprompterDocument(prefix + "go")
        var cursor = TeleprompterCursor()
        cursor.move(to: prefix.count, limit: document.characterCount)
        XCTAssertEqual(cursor.character, prefix.count)
        XCTAssertEqual(document.utf16Offset(at: cursor.character), prefix.utf16.count)
        XCTAssertEqual(document.utf16Offset(at: 1), 1)
        XCTAssertEqual(document.utf16Offset(at: 2), "A👩🏿‍💻".utf16.count)
    }

    func testLongDocumentIndexesItsLastOccurrenceAndEnd() {
        let paragraph = "中文 e\u{301} 🌍 repeat\n"
        let text = String(repeating: paragraph, count: 10_000)
        let document = TeleprompterDocument(text)
        XCTAssertEqual(document.characterCount, text.count)
        XCTAssertEqual(document.utf16Offset(at: document.characterCount), text.utf16.count)
        XCTAssertEqual(document.utf16Offset(at: text.count - paragraph.count), text.utf16.count - paragraph.utf16.count)
    }

    func testVoicePaceAccumulatesShortTicksAndHoldsTheAnchorInSilence() {
        var gate = TeleprompterVoiceGate()
        var cursor = TeleprompterCursor()
        XCTAssertTrue(cursor.advance(elapsed: 1.0 / 30, wpm: 120, limit: 30, allowsAdvance: gate.allowsAdvance(at: 1)))
        XCTAssertEqual(cursor.character, 0)
        gate.observe(level: 0.03, at: 2)
        for frame in 1...9 {
            let elapsed = Double(frame) / 30
            XCTAssertTrue(cursor.advance(elapsed: 1.0 / 30, wpm: 120, limit: 30, allowsAdvance: gate.allowsAdvance(at: 2 + elapsed)))
        }
        XCTAssertEqual(cursor.character, 3)
        XCTAssertTrue(cursor.advance(elapsed: 1.0 / 30, wpm: 120, limit: 30, allowsAdvance: gate.allowsAdvance(at: 3)))
        XCTAssertEqual(cursor.character, 3)
        XCTAssertTrue(cursor.advance(elapsed: 2, wpm: 120, limit: 30, allowsAdvance: true))
        XCTAssertEqual(cursor.character, 3)
    }

    func testCursorWordStartFindsTheSameOccurrenceOnRepeatedWords() {
        let script = "go go go now"
        var cursor = TeleprompterCursor()
        cursor.move(to: 8, in: script)              // the third "go"
        XCTAssertEqual(cursor.wordStart(in: script), 6)
        cursor.move(to: 0, in: script)
        XCTAssertEqual(cursor.wordStart(in: script), 0)
    }

    func testCursorClampsAtBothEndsAndReportsEnd() {
        let script = "abc"
        var cursor = TeleprompterCursor()
        XCTAssertFalse(cursor.shift(byCharacters: 10, in: script))
        XCTAssertEqual(cursor.character, 3)
        XCTAssertFalse(cursor.shift(byCharacters: 1, in: script))
        cursor.move(to: -5, in: script)
        XCTAssertEqual(cursor.character, 0)
        XCTAssertEqual(TeleprompterCursor.character(forFraction: 0.5, in: script), 2)
    }

    func testSectionsParseHashHeadingsWithOffsets() {
        let script = "Intro line\n# First\nbody\n## Second\nend"
        let sections = TeleprompterSections.parse(script)
        XCTAssertEqual(sections.map(\.title), ["First", "Second"])
        XCTAssertEqual(sections.map(\.character), ["Intro line\n".count, "Intro line\n# First\nbody\n".count])
        let intro = "Intro 👋🏾\r\n\r\n"
        XCTAssertEqual(TeleprompterSections.parse(intro + "# Chapter").first?.character, intro.count)
    }

    func testCharacterPaceIsIndependentOfFontSize() {
        XCTAssertEqual(TeleprompterSpeed.charactersPerSecond(wpm: 140), 140.0 / 60 * 5.0)
        XCTAssertGreaterThan(TeleprompterSpeed.charactersPerSecond(wpm: 200), TeleprompterSpeed.charactersPerSecond(wpm: 100))
    }

    @MainActor
    func testHandoffKeepsTheCharacterAnchorAcrossPresentersAndReflow() throws {
        let suite = "TeleprompterAnchorTests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = TeleprompterModel(defaults: defaults)
        let notch = UUID()
        let floating = UUID()
        let prefix = String(repeating: "go 👩🏿‍💻 中文 العربية e\u{301} ", count: 40)
        model.script = prefix + "go again"
        model.present(notch)
        model.setReaderVisible(true, from: notch)
        model.jump(toCharacter: prefix.count)
        let offset = model.document.utf16Offset(at: model.cursor.character)
        let notchCanvas = TeleprompterTextCanvas(frame: .zero)
        notchCanvas.configure(document: model.document, fontSize: 24, width: 250, color: .white)
        let first = try XCTUnwrap(notchCanvas.line(forUTF16Offset: offset))
        XCTAssertTrue(NSLocationInRange(offset, first.range))

        model.present(floating, takeOver: true)
        model.setReaderVisible(true, from: floating)
        model.fontSize = 42
        model.wrapWidth = 0.6
        let floatingCanvas = TeleprompterTextCanvas(frame: .zero)
        floatingCanvas.configure(document: model.document, fontSize: model.fontSize, width: 500 * model.wrapWidth, color: .white)
        let second = try XCTUnwrap(floatingCanvas.line(forUTF16Offset: offset))
        XCTAssertNotEqual(first.center, second.center)
        XCTAssertTrue(NSLocationInRange(offset, second.range))
        XCTAssertEqual(model.cursor.character, prefix.count)
        XCTAssertEqual(model.document.utf16Offset(at: model.cursor.character), prefix.utf16.count)

        model.dismiss(floating)
        XCTAssertEqual(model.activePresenter, notch)
        XCTAssertEqual(model.cursor.character, prefix.count)

        model.script = "é go"
        let original = model.document.id
        model.script = "e\u{301} go"
        XCTAssertNotEqual(model.document.id, original)
        XCTAssertEqual(model.document.utf16Offset(at: 1), 2)
    }

    func testSpeedScalesWithWPMAndFont() {
        let slow = TeleprompterSpeed.pointsPerSecond(wpm: 100, fontSize: 30)
        XCTAssertGreaterThan(TeleprompterSpeed.pointsPerSecond(wpm: 200, fontSize: 30), slow)
        XCTAssertGreaterThan(TeleprompterSpeed.pointsPerSecond(wpm: 100, fontSize: 40), slow)
    }

    func testScrollStopsAtEndAndIgnoresStalledFrames() {
        var s = TeleprompterScroll()
        XCTAssertTrue(s.advance(dt: 0.5, wpm: 140, fontSize: 30, contentHeight: 1000))
        let before = s.offset
        XCTAssertTrue(s.advance(dt: 5, wpm: 140, fontSize: 30, contentHeight: 1000))   // stalled frame: no jump
        XCTAssertEqual(s.offset, before)
        XCTAssertFalse(s.advance(dt: 0.9, wpm: 260, fontSize: 64, contentHeight: before + 1))
        XCTAssertEqual(s.offset, before + 1)
        s.nudge(-99999, contentHeight: 1000); XCTAssertEqual(s.offset, 0)
    }

    func testLinksAreFoundOnceAndOnlyHTTP() {
        let urls = ScriptLinks.urls(in: "Read https://example.com/a and https://example.com/a, also mailto:me@x.com and http://b.org/x")
        XCTAssertEqual(urls.map(\.absoluteString), ["https://example.com/a", "http://b.org/x"])
    }

    func testFetchPolicyIsHTTPSAndPublicOnly() {
        XCTAssertEqual(LinkFetchPolicy.verdict(for: URL(string: "https://example.com/p")!), .allowed)
        XCTAssertEqual(LinkFetchPolicy.verdict(for: URL(string: "http://example.com")!), .insecure)
        for host in ["https://localhost/x", "https://127.0.0.1/", "https://192.168.1.5/", "https://10.0.0.2/", "https://172.20.1.1/", "https://printer.local/", "https://[::1]/"] {
            XCTAssertEqual(LinkFetchPolicy.verdict(for: URL(string: host)!), .privateHost, host)
        }
    }

    func testExtractKeepsArticleTextAndDropsChrome() {
        let body = String(repeating: "Real sentence &amp; more. ", count: 20)
        let html = "<html><head><title>My &quot;Title&quot;</title><style>p{}</style></head><body><nav>MENU</nav><script>var x=1</script><article><h1>Head</h1><p>\(body)</p><p>Second&nbsp;para &#8217;s &#x41;</p></article><footer>FOOT</footer></body></html>"
        let r = ReadableText.extract(html: html)
        XCTAssertEqual(r.title, "My \"Title\"")
        XCTAssertTrue(r.text.contains("Real sentence & more."))
        XCTAssertTrue(r.text.contains("Second para ’s A"))
        for junk in ["MENU", "FOOT", "var x", "<p>"] { XCTAssertFalse(r.text.contains(junk), junk) }
    }

    func testHostileOrEmptyHTMLYieldsShortText() {
        XCTAssertLessThan(ReadableText.extract(html: "<html><body><script>document.write('x')</script></body></html>").text.count, ReadableText.minimumUsefulLength)
        XCTAssertEqual(ReadableText.extract(html: "").text, "")
    }
}
