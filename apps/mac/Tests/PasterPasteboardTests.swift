import AppKit
import XCTest

/// What lands on the clipboard, asserted on a private pasteboard.
///
/// Nothing here posts a synthetic ⌘V: that would type into whatever app the
/// test runner happens to be in front of. The pasteboard write is the part
/// that has to be right whether or not the keystroke reaches anybody.
@MainActor
final class PasterPasteboardTests: XCTestCase {
    func testAPastedTranscriptIsMarkedTransientAndStillPastes() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        XCTAssertNotNil(
            Paster.writeTranscript("sounds good", to: pasteboard)
        )
        XCTAssertNotNil(Paster.markTransient(pasteboard))

        let types = pasteboard.types ?? []
        XCTAssertTrue(types.contains(.string), "\(types)")
        XCTAssertTrue(types.contains(Paster.transientType), "\(types)")
        XCTAssertEqual(pasteboard.string(forType: .string), "sounds good")
    }

    /// The transient marker must not cost us the ownership check the restore
    /// depends on: it is an additive write to the item we just wrote.
    func testMarkingTransientKeepsTheWriteOurs() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let written = Paster.writeTranscript("one more thing", to: pasteboard)
        let marked = Paster.markTransient(pasteboard)

        XCTAssertEqual(marked ?? written, pasteboard.changeCount)
    }

    func testASecureFieldTranscriptIsMarkedConcealed() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        XCTAssertNotNil(
            Paster.writeTranscript(
                "correct horse battery staple",
                to: pasteboard,
                concealed: true
            )
        )

        let types = pasteboard.types ?? []
        XCTAssertTrue(types.contains(Paster.concealedType), "\(types)")
        XCTAssertFalse(types.contains(Paster.transientType), "\(types)")
        XCTAssertEqual(
            pasteboard.string(forType: .string),
            "correct horse battery staple"
        )
    }

    // MARK: - the clipboard read ahead

    /// nothing copied since key-up: the clipboard read while the engine
    /// worked is the one put back.
    func testAReadAheadStillCurrentIsTheOneRestored() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("what you had", forType: .string)
        let early = try XCTUnwrap(Paster.snapshot(of: pasteboard))

        let restored = Paster.snapshotToRestore(early: early, on: pasteboard)

        XCTAssertEqual(restored?.changeCount, early.changeCount)
        XCTAssertEqual(text(in: restored), ["what you had"])
    }

    /// a ⌘C while the engine worked — or the menu's copy timings — moved
    /// the change count: the read ahead is stale, and the clipboard is read
    /// again at the paste.
    func testAReadAheadIsDroppedOnceAnythingIsCopiedOverIt() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("what you had", forType: .string)
        let early = try XCTUnwrap(Paster.snapshot(of: pasteboard))

        pasteboard.clearContents()
        pasteboard.setString("copied since", forType: .string)
        let restored = Paster.snapshotToRestore(early: early, on: pasteboard)

        XCTAssertEqual(restored?.changeCount, pasteboard.changeCount)
        XCTAssertEqual(text(in: restored), ["copied since"])
    }

    /// one flavour its owner can no longer hand over — an office copy, an
    /// app since quit — still leaves the rest of the clipboard to put back.
    func testAnUnreadableFlavourKeepsTheRestOfTheClipboard() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("what you had", forType: .string)
        item.setDataProvider(
            BrokenPromise(),
            forTypes: [NSPasteboard.PasteboardType("com.example.promised")]
        )
        pasteboard.writeObjects([item])

        let snapshot = try XCTUnwrap(Paster.snapshot(of: pasteboard))

        XCTAssertEqual(text(in: snapshot), ["what you had"])
    }

    // MARK: - a whole paste, with nothing typed anywhere

    func testAPastePostsTheKeyAndPutsTheClipboardBack() async throws {
        let pasteboard = clipboard(holding: "what you had")
        defer { pasteboard.releaseGlobally() }
        let keys = Keys()
        let paster = paster(on: pasteboard, keys)

        let outcome = await paster.paste(
            "the words", reasonForLeavingOnPasteboard: { nil })

        XCTAssertEqual(outcome.result, .pasted)
        XCTAssertEqual(pasteboard.string(forType: .string), "the words")
        // queued behind the restore, so by the time it writes, that is done.
        await paster.copy("next", to: .withUniqueName())
        XCTAssertEqual(keys.presses, [true, false])
        XCTAssertEqual(pasteboard.string(forType: .string), "what you had")
    }

    func testAReasonToStopShortLeavesTheWordsAndPostsNothing() async {
        let pasteboard = clipboard(holding: "what you had")
        defer { pasteboard.releaseGlobally() }
        let keys = Keys()

        let outcome = await paster(on: pasteboard, keys).paste(
            "the words", reasonForLeavingOnPasteboard: { .focusChanged })

        XCTAssertEqual(outcome.result, .leftOnPasteboard(.focusChanged))
        XCTAssertEqual(keys.presses, [])
        XCTAssertEqual(pasteboard.string(forType: .string), "the words")
    }

    /// the last look at where focus is can take a second in an app that is
    /// slow to answer. an esc in it is an esc: nothing is typed, and what
    /// you had copied is back.
    func testAnEscDuringTheLastCheckPostsNothing() async {
        let pasteboard = clipboard(holding: "what you had")
        defer { pasteboard.releaseGlobally() }
        let keys = Keys()
        let paster = paster(on: pasteboard, keys)
        let checks = Checks()

        let pasting = Task {
            await paster.paste("the words", reasonForLeavingOnPasteboard: {
                checks.count += 1
                if checks.count == 2 {
                    checks.pasting?.cancel()
                }
                return nil
            })
        }
        checks.pasting = pasting
        let outcome = await pasting.value

        XCTAssertEqual(checks.count, 2)
        XCTAssertEqual(outcome.result, .leftOnPasteboard(.cancelled))
        XCTAssertEqual(keys.presses, [])
        XCTAssertEqual(pasteboard.string(forType: .string), "what you had")
    }

    private func clipboard(holding text: String) -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return pasteboard
    }

    private func paster(on pasteboard: NSPasteboard, _ keys: Keys) -> Paster {
        Paster(
            pasteboard: pasteboard,
            mayPostKeys: { true },
            postKey: { _, isDown in
                keys.presses.append(isDown)
                return true
            })
    }

    // MARK: - a copy you asked for

    /// the menu's copy timings and copy diagnostics: a plain write you can
    /// paste and your clipboard manager can keep — not the paste's relay.
    func testACopyYouAskedForIsAPlainWrite() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("what you had", forType: .string)

        await Paster().copy("app 0.9.4 · mac 26.0", to: pasteboard)

        let types = pasteboard.types ?? []
        XCTAssertEqual(pasteboard.string(forType: .string), "app 0.9.4 · mac 26.0")
        XCTAssertFalse(types.contains(Paster.transientType), "\(types)")
        XCTAssertFalse(types.contains(Paster.concealedType), "\(types)")
    }

    /// two copies asked at once land one after the other, in order.
    func testCopiesTakeTheirTurn() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let paster = Paster()

        let first = Task { await paster.copy("timings", to: pasteboard) }
        let second = Task { await paster.copy("diagnostics", to: pasteboard) }
        await first.value
        await second.value

        XCTAssertEqual(pasteboard.string(forType: .string), "diagnostics")
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
    }

    private func text(in snapshot: Paster.Snapshot?) -> [String] {
        (snapshot?.items ?? []).flatMap { item in
            item.representations
                .filter { $0.type == NSPasteboard.PasteboardType.string.rawValue }
                .compactMap { String(data: $0.data, encoding: .utf8) }
        }
    }
}

/// a promised flavour whose owner never delivers.
private final class BrokenPromise: NSObject, NSPasteboardItemDataProvider {
    func pasteboard(
        _ pasteboard: NSPasteboard?,
        item: NSPasteboardItem,
        provideDataForType type: NSPasteboard.PasteboardType
    ) {}
}

/// how many times a paste has asked, and the paste itself.
@MainActor
private final class Checks {
    var count = 0
    var pasting: Task<PasteOutcome, Never>?
}

/// the ⌘V a paste would have posted: down, then up.
@MainActor
private final class Keys {
    var presses: [Bool] = []
}
