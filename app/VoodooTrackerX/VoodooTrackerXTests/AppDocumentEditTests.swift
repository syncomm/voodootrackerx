import AppKit
import XCTest

#if DEBUG
@MainActor
final class AppDocumentEditTests: XCTestCase {
    func testSpaceColdReplaysExactRepeatedOrderInLoadedLinearAndAmiga() async throws {
        for linear in [true, false] {
            let app = try AppEditHarness()
            defer { app.close() }
            var data = try EditableXMWriter().data(from: spaceReplayFixture())
            if !linear { data[74] = 0 }
            let source = try writeTimingFixture(data)
            app.delegate.loadModuleForTesting(from: source)
            XCTAssertEqual(app.engine.song?.usesLinearFrequencyTable, linear)
            let revision = app.delegate.contentRevisionForTesting
            try selectReplayOrder(2, in: app)
            try app.focusTracker()
            try app.windowKey(125, "")
            for modifiers: NSEvent.ModifierFlags in [.command, .control, .option, .shift, .function] {
                try app.windowKey(49, " ", modifiers: modifiers)
                XCTAssertEqual(app.engine.state.mode, .stopped)
            }
            try app.windowKey(49, " ", repeatKey: true)
            XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 02/000/00")
            try app.windowKey(49, " ")
            try await app.waitUntil { app.engine.state.isPlaying }
            try app.windowKey(49, " ", repeatKey: true)
            XCTAssertEqual(app.engine.currentPosition, .init(orderIndex: 2, patternIndex: 0, rowIndex: 0))
            _ = app.renderThrough(2880, from: 0) // The next unrendered sample belongs to row 01.
            XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 0)
            try app.windowKey(49, " ")
            XCTAssertEqual(app.engine.currentPosition, .init(orderIndex: 2, patternIndex: 0, rowIndex: 1))
            XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 1)
            try app.windowKey(49, " ", repeatKey: true)
            XCTAssertEqual(app.engine.state.mode, .stopped)

            try selectReplayOrder(0, in: app)
            try app.windowKey(125, "")
            try app.windowKey(125, "")
            XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 02/000/01")
            try app.windowKey(49, " ")
            try await app.waitUntil { app.engine.state.isPlaying }
            let pcm = app.output.renderForTesting(frameCount: 256)
            let head = try XCTUnwrap(app.output.runtimePlaybackHead())
            XCTAssertEqual(head.follow.position, .init(orderIndex: 2, patternIndex: 0, rowIndex: 1))
            XCTAssertEqual(head.follow.tickInRow, 0)
            XCTAssertEqual(head.timing, .init(speed: 3, bpm: 150))
            XCTAssertTrue(pcm.suffix(64).allSatisfy { $0 < 0 })
            try app.send(ApplicationMenuBuilder.Actions.stop)
            XCTAssertTrue(app.window.window?.firstResponder === app.text)
            XCTAssertNil(app.delegate.editableDocumentForTesting)
            XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
            XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
            XCTAssertEqual(try Data(contentsOf: source), data)
        }
    }

    func testEditableSpaceRetainsStopAcrossEditsAndFiniteAndReentrantLoopCancellation() async throws {
        let queue = DispatchQueue(label: "public.space.replay.cancel")
        let app = try AppEditHarness(queue: queue)
        defer { app.close() }
        let source = try writeTimingFixture(EditableXMWriter().data(from: spaceReplayFixture()))
        app.delegate.loadModuleForTesting(from: source)
        app.controls.playButton.performClick(nil)
        try await app.waitUntil { app.engine.state.isPlaying }
        _ = app.renderThrough(3000, from: 0)
        app.controls.stopButton.performClick(nil)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 00/000/01")
        try app.send(ApplicationMenuBuilder.Actions.makeEditableCopy)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 00/000/00")
        try await app.dismissSheet("OK")
        try selectReplayOrder(2, in: app)
        app.controls.loopButton.performClick(nil)
        try app.focusTracker()
        try app.windowKey(125, "")
        try app.windowKey(49, " ")
        XCTAssertEqual(app.engine.currentPosition, .init(orderIndex: 2, patternIndex: 0, rowIndex: 0))
        _ = app.renderThrough(3000, from: 0)
        app.controls.stopButton.performClick(nil)
        XCTAssertEqual(try app.document().currentPosition, 2)
        try selectReplayOrder(0, in: app)
        try app.windowKey(125, "")
        try app.windowKey(125, "")
        app.controls.editModeButton.performClick(nil)
        let beforeEntry = app.delegate.contentRevisionForTesting
        try app.windowKey(7, "x")
        let revision = app.delegate.contentRevisionForTesting
        XCTAssertEqual(revision, beforeEntry + 1)
        let editCursor = app.delegate.trackerCursorForTesting
        try app.checkHistory(undo: "Enter Note")
        app.controls.loopButton.performClick(nil)

        let resume = DispatchSemaphore(value: 0)
        queue.async { _ = resume.wait(timeout: .now() + 5) }
        defer { resume.signal() }
        try app.windowKey(49, " ")
        XCTAssertTrue(app.engine.isPreparingPlayback)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Starting Song 02/000/01")
        try app.windowKey(49, " ", repeatKey: true)
        XCTAssertTrue(app.engine.isPreparingPlayback)
        try app.windowKey(49, " ")
        XCTAssertFalse(app.engine.isPreparingPlayback)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 02/000/01")
        app.controls.loopButton.performClick(nil)
        let cancelled = expectation(description: "Space cancels the synchronous Loop wait")
        let timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: false) { _ in
            MainActor.assumeIsolated {
                defer { cancelled.fulfill() }
                XCTAssertFalse(app.engine.isPreparingPlayback)
                XCTAssertFalse(app.controls.playButton.isEnabled)
                XCTAssertTrue(app.controls.stopButton.isEnabled)
                XCTAssertEqual(app.controls.transportStartsButton.title, "Starting Loop 02/000/01")
                do {
                    try app.send(ApplicationMenuBuilder.Actions.play, validate: false)
                    try app.windowKey(49, " ")
                    try app.windowKey(49, " ", repeatKey: true)
                } catch { XCTFail(error.localizedDescription) }
            }
        }
        try app.windowKey(49, " ")
        timer.invalidate()
        await fulfillment(of: [cancelled], timeout: 1)
        XCTAssertEqual(app.engine.state.mode, .stopped)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, editCursor)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        XCTAssertEqual(try app.document().currentPosition, 0)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Loop 02/000/01")

        resume.signal()
        try app.windowKey(49, " ")
        XCTAssertEqual(app.engine.currentPosition, .init(orderIndex: 2, patternIndex: 0, rowIndex: 1))
        let pcm = app.output.renderForTesting(frameCount: 256)
        XCTAssertEqual(app.output.runtimePlaybackHead()?.follow.tickInRow, 0)
        XCTAssertTrue(pcm.suffix(64).allSatisfy { $0 < 0 })
        queue.sync {}
        _ = app.renderThrough(7200, from: 256)
        XCTAssertEqual(app.output.runtimePlaybackHead()?.follow.position, .init(orderIndex: 2, patternIndex: 0, rowIndex: 0))
        app.controls.stopButton.performClick(nil)
        try app.checkHistory(undo: "Enter Note")
        try app.send(ApplicationMenuBuilder.Actions.showSongOrderEditor)
        try app.orderButton("duplicateSelectedOrder:").performClick(nil)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Arrangement changed")
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Arrangement changed")
    }

    func testManualStopReplaysAnInRangeCoordinateAfterRetiringAnUnreportedFault() async throws {
        let app = try AppEditHarness()
        defer { app.close() }
        app.delegate.loadModuleForTesting(from: try writeTimingFixture(EditableXMWriter().data(from: spaceReplayFixture())))
        func startAndLatchFault() async throws {
            try selectReplayOrder(0, in: app)
            try await app.waitUntil { app.engine.runtimeAdapterPlanDurationSeconds != nil }
            try sendTrackerStart("Restart Selected Order", in: app)
            XCTAssertTrue(app.engine.state.isPlaying)
            XCTAssertFalse(app.output.hasRuntimeUserLoop, "This exercises the compatible full-plan route")
            _ = app.renderThrough(3000, from: 0)
            let sample = try XCTUnwrap(app.engine.song?.instrumentsByIndex[1]?.samples.first)
            for channel in 1...256 {
                app.output.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: channel))
            }
            XCTAssertEqual(app.output.snapshotForTesting().loadedVoiceCount, 256)
            XCTAssertTrue(app.output.renderForTesting(frameCount: 64).allSatisfy { $0 == 0 })
            XCTAssertEqual(app.output.runtimePlaybackHead()?.follow.sampleTimeStatus, "in_range")
        }
        try await startAndLatchFault()
        try app.send(ApplicationMenuBuilder.Actions.stop)
        XCTAssertEqual(app.engine.currentPublishedFollowPosition?.sampleTimeStatus, "in_range")
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 00/000/01")
        XCTAssertNil(app.window.window?.attachedSheet)
        XCTAssertEqual(app.engine.state.mode, .stopped)
        try app.focusTracker()
        try app.windowKey(49, " ")
        try await app.waitUntil { app.engine.state.isPlaying }
        XCTAssertEqual(app.engine.currentPosition?.rowIndex, 1)
        XCTAssertTrue(app.output.renderForTesting(frameCount: 256).suffix(64).allSatisfy { $0 < 0 })
        app.controls.stopButton.performClick(nil)

        try await startAndLatchFault()
        app.engine.advanceOneTick()
        XCTAssertEqual(app.controls.transportStartsButton.title, "Replay unavailable")
        try await app.dismissSheet("OK")
        try app.focusTracker()
        try app.windowKey(49, " ")
        XCTAssertEqual(app.engine.state.mode, .stopped)
        try sendTrackerStart("Restart Selected Order", in: app)
        try await app.waitUntil { app.engine.state.isPlaying }
        XCTAssertEqual(app.engine.currentPosition?.rowIndex, 0)
    }

    func testTrackerStartChoicesPreserveIsolationAndResetAfterNaturalCompletion() async throws {
        let app = try AppEditHarness()
        defer { app.close() }
        app.delegate.installEditableCopyForTesting(spaceReplayFixture())
        try selectReplayOrder(2, in: app)
        let selector = app.controls.patternSelector
        selector.selectItem(withTitle: "002")
        XCTAssertTrue(selector.sendAction(try XCTUnwrap(selector.action), to: selector.target))
        try sendTrackerStart("Play from Cursor", in: app)
        let sheet = try XCTUnwrap(app.window.window?.attachedSheet)
        XCTAssertTrue(app.views(in: sheet.contentView).compactMap { $0 as? NSTextField }
            .contains { $0.stringValue.contains("POS 02 uses PTN 000") })
        try await app.dismissSheet("OK")
        XCTAssertEqual(app.engine.state.mode, .stopped)
        XCTAssertEqual(try app.document().currentPosition, 2)
        XCTAssertEqual(try app.document().currentPatternIndex, 2)

        try sendTrackerStart("Play Current Pattern at 00", in: app)
        _ = app.output.renderForTesting(frameCount: 256)
        app.controls.stopButton.performClick(nil)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Pattern 02/002/00")
        try selectReplayOrder(0, in: app)
        try app.focusTracker()
        try app.windowKey(49, " ")
        XCTAssertEqual(app.engine.currentPosition, .init(orderIndex: 2, patternIndex: 2, rowIndex: 0))
        _ = app.renderThrough(3000, from: 0)
        try app.windowKey(49, " ")
        XCTAssertEqual(app.controls.transportStartsButton.title, "Isolated replay: 00 only")
        try app.windowKey(49, " ")
        XCTAssertEqual(app.engine.state.mode, .stopped)
        XCTAssertEqual(try app.document().orderTable, [0, 1, 0])

        try selectReplayOrder(2, in: app)
        try app.windowKey(125, "")
        try sendTrackerStart("Play from Cursor", in: app)
        try await app.waitUntil { app.engine.state.isPlaying }
        XCTAssertEqual(app.engine.currentPosition, .init(orderIndex: 2, patternIndex: 0, rowIndex: 1))
        let tail = RuntimeCMixerSongEndTailPolicy.resolve(environment: [:]).tailFrames(sampleRate: 48_000)
        _ = app.renderThrough(7200 + tail + 512, from: 0)
        app.engine.advanceOneTick()
        if app.engine.state.isPlaying { app.engine.finishRuntimeCMixerSongEndTailForTesting() }
        XCTAssertEqual(app.engine.state.mode, .stopped)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 02/000/00")
        try sendTrackerStart("Restart Song", in: app)
        try await app.waitUntil { app.engine.state.isPlaying }
        XCTAssertEqual(app.engine.currentPosition, .init(orderIndex: 0, patternIndex: 0, rowIndex: 0))
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
    }

    func testSpaceDiscardsReplayOnSuccessfulReplacementButKeepsItOnFailure() async throws {
        let app = try AppEditHarness()
        defer { app.close() }
        let fixture = spaceReplayFixture()
        app.delegate.installEditableCopyForTesting(fixture)
        try app.focusTracker()
        try app.windowKey(49, " ")
        try await app.waitUntil { app.engine.state.isPlaying }
        _ = app.renderThrough(3000, from: 0)
        app.controls.stopButton.performClick(nil)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 00/000/01")
        let missing = URL(fileURLWithPath: "/private/tmp/vtx-c17-05-missing-\(UUID().uuidString).xm")
        app.delegate.loadModuleForTesting(from: missing)
        try await app.dismissSheet("OK")
        try app.send(ApplicationMenuBuilder.Actions.newTrackerDocument)
        try await app.dismissSheet("Cancel")
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 00/000/01")
        XCTAssertTrue(try app.document().hasSameContent(as: fixture))

        try app.focusTracker()
        try app.windowKey(49, " ")
        XCTAssertTrue(app.engine.isPreparingPlayback)
        app.delegate.loadModuleForTesting(from: try writeTimingFixture(EditableXMWriter().data(from: fixture)))
        XCTAssertFalse(app.engine.isPreparingPlayback)
        XCTAssertEqual(app.engine.state.mode, .stopped)
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 00/000/00")
        try app.send(ApplicationMenuBuilder.Actions.newTrackerDocument)
        XCTAssertTrue(try app.document().hasSameContent(as: .makeDefault()))
        XCTAssertEqual(app.controls.transportStartsButton.title, "Space Song 00/000/00")
    }

    func testSpaceRequiresADeliberateStartAfterUnrenderedOrUnmappedStop() async throws {
        let app = try AppEditHarness()
        defer { app.close() }
        app.controls.loopButton.performClick(nil)
        try app.focusTracker()
        try app.windowKey(49, " ")
        XCTAssertTrue(app.engine.state.isPlaying)
        try app.windowKey(49, " ")
        XCTAssertEqual(app.controls.transportStartsButton.title, "Replay unavailable")
        try app.windowKey(49, " ")
        XCTAssertEqual(app.engine.state.mode, .stopped)

        var data = try EditableXMWriter().data(from: spaceReplayFixture())
        data[81] = 255 // The second order references a missing pattern in the source XM.
        app.delegate.loadModuleForTesting(from: try writeTimingFixture(data))
        XCTAssertEqual(app.engine.song?.orders.map(\.patternIndex), [0, 0])
        app.controls.playButton.performClick(nil)
        try await app.waitUntil { app.engine.state.isPlaying }
        _ = app.renderThrough(10336, from: 0)
        XCTAssertEqual(app.output.runtimePlaybackHead()?.follow.position, .init(orderIndex: 1, patternIndex: 0, rowIndex: 0))
        app.controls.stopButton.performClick(nil)
        XCTAssertEqual(app.engine.currentPublishedFollowPosition?.sampleTimeStatus, "in_range")
        XCTAssertEqual(app.controls.transportStartsButton.title, "Replay unavailable")
        try app.focusTracker()
        try app.windowKey(49, " ")
        XCTAssertEqual(app.engine.state.mode, .stopped)
        try sendTrackerStart("Restart Song", in: app)
        try await app.waitUntil { app.engine.state.isPlaying }
        XCTAssertEqual(app.engine.currentPosition, .init(orderIndex: 0, patternIndex: 0, rowIndex: 0))
    }

    private func selectReplayOrder(_ order: Int, in app: AppEditHarness) throws {
        let stepper = app.controls.songPositionStepper
        stepper.integerValue = order
        XCTAssertTrue(stepper.sendAction(try XCTUnwrap(stepper.action), to: stepper.target))
    }

    private func sendTrackerStart(_ title: String, in app: AppEditHarness) throws {
        let item = try XCTUnwrap(app.controls.transportStartsMenu.items.first { $0.title == title })
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
    }

    private func spaceReplayFixture() -> BlankTrackerDocument {
        let samples = [Float(0.25), -0.5].enumerated().map { index, amplitude in
            makePlaybackSample(sampleIndex: index, pcm: Array(repeating: amplitude, count: 8), baseSampleRate: 8363,
                loopStart: 0, loopLength: 8, loopType: 1, sourceBitDepthBits: 16,
                sourceIsSignedPCM: true, sourceIsDeltaEncoded: true)
        }
        let rows: [[XMPatternEventCell]] = [
            [.init(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)],
            [.init(note: 51, instrument: 1, volumeColumn: 0, effectType: 15, effectParam: 150)],
            [.empty], [.empty]
        ]
        return BlankTrackerDocument(title: "VTX Space replay", songLength: 3, currentPosition: 0, restartPosition: 1,
            currentPatternIndex: 0, tempo: 125, speed: 3, orderTable: [0, 1, 0], selection: .default,
            instrumentPalette: [1: .init(index: 1, samples: samples, noteSampleMap: makeNoteSampleMap(overrides: [51: 1]))],
            patterns: (0..<3).map { .init(index: $0, rowCount: rows.count, channels: 1, rows: rows) })
    }

    func testFirstNoteBurstKeepsFreshTrackerHighlightAtItsInitialY() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        let overlay = app.window.trackerEditorView.trackerChromeOverlayView
        let notes: [(UInt16, String, UInt8)] = [(6, "z", 49), (7, "x", 51), (8, "c", 53)]

        for bpm in [125, 32] {
            var fixture = BlankTrackerDocument.makeDefault()
            if bpm != fixture.tempo {
                XCTAssertTrue(fixture.changeInitialTiming(.init(speed: 6, bpm: bpm)))
            }
            app.delegate.installEditableCopyForTesting(fixture)
            if app.controls.editModeButton.state != .on {
                app.controls.editModeButton.performClick(nil)
            }
            try app.focusTracker()
            app.checkTiming(6, bpm, editable: true)
            let initial = try XCTUnwrap(overlay.viewportState)
            let initialEntry = overlay.rowEntries[initial.anchorRowIndex]
            XCTAssertEqual(initialEntry.rowIndex, 0)
            XCTAssertEqual(initial.rowHeight, initialEntry.rect.height)
            XCTAssertTrue(initial.slotRows.prefix(initial.anchorRowIndex).allSatisfy { $0 == nil })
            let revision = app.delegate.contentRevisionForTesting
            var expected = fixture.pattern

            for (row, note) in notes.enumerated() {
                try app.windowKey(note.0, note.1)
                try app.windowKey(note.0, note.1, type: .keyUp)
                expected.rows[row][0] = .init(note: note.2, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)
                XCTAssertTrue(try app.document().pattern == expected, "BPM \(bpm), note \(note.1) changed unexpected cells")
                XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + UInt64(row + 1))
                XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: row + 1, channel: 0, field: .note))
                let state = try XCTUnwrap(overlay.viewportState)
                let entry = overlay.rowEntries[state.anchorRowIndex]
                XCTAssertEqual(entry.rowIndex, row + 1)
                XCTAssertEqual(entry.rect.minY, initialEntry.rect.minY, "BPM \(bpm), note \(note.1)")
            }

            for _ in notes {
                try app.checkHistory(undo: "Enter Note")
                try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
            }
            XCTAssertEqual(try app.document().pattern, fixture.pattern)
            XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        }
    }

    func testFirstEditableLoopFollowKeepsFreshTrackerHighlightAtItsInitialY() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        let overlay = app.window.trackerEditorView.trackerChromeOverlayView
        let initial = try XCTUnwrap(overlay.viewportState)
        let initialY = overlay.rowEntries[initial.anchorRowIndex].rect.minY
        app.controls.editModeButton.performClick(nil)
        try app.send(ApplicationMenuBuilder.Actions.playCurrentPattern)
        try app.focusTracker()
        XCTAssertTrue(app.engine.isPatternLoopPlaybackActive)
        let epoch = app.engine.timingTransportEpoch

        try app.windowKey(6, "z")
        try app.windowKey(6, "z", type: .keyUp)
        try app.windowKey(7, "x")
        try app.windowKey(7, "x", type: .keyUp)
        XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 2)
        let stepped = try XCTUnwrap(overlay.viewportState)
        XCTAssertEqual(overlay.rowEntries[stepped.anchorRowIndex].rowIndex, 2)
        XCTAssertEqual(overlay.rowEntries[stepped.anchorRowIndex].rect.minY, initialY)

        let frame = 6 * 960 + 128
        XCTAssertEqual(app.renderThrough(frame, from: 0), frame)
        app.engine.advanceOneTick()
        XCTAssertEqual(app.engine.currentPublishedFollowPosition?.source, .cMixerSampleTime)
        XCTAssertEqual(app.engine.currentPublishedFollowPosition?.position.rowIndex, 1)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 1, channel: 0, field: .note))
        let followed = try XCTUnwrap(overlay.viewportState)
        XCTAssertEqual(overlay.rowEntries[followed.anchorRowIndex].rowIndex, 1)
        XCTAssertEqual(overlay.rowEntries[followed.anchorRowIndex].rect.minY, initialY)
        XCTAssertEqual(app.engine.timingTransportEpoch, epoch)
        XCTAssertEqual(try app.document().pattern.rows.prefix(2).map { $0[0].note }, [49, 51])
        try app.windowKey(8, "c")
        try app.windowKey(8, "c", type: .keyUp)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 2, channel: 0, field: .note))
        XCTAssertEqual(try app.document().pattern.rows.prefix(2).map { $0[0].note }, [49, 53])
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        app.controls.stopButton.performClick(nil)
        try app.checkHistory(undo: "Enter Note")
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        XCTAssertEqual(try app.document().pattern.rows.prefix(2).map { $0[0].note }, [49, 51])
    }

    func testTrackerGutterFollowsMatrixGeometryThroughWindowResize() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        let window = try XCTUnwrap(app.window.window)
        let chrome = app.window.trackerEditorView.trackerChromeOverlayView
        app.controls.editModeButton.performClick(nil)
        try app.focusTracker()
        try app.windowKey(6, "z")
        try app.windowKey(6, "z", type: .keyUp)

        let originalFrame = window.frame
        var largerFrame = originalFrame
        largerFrame.origin.y -= 36
        largerFrame.size.width += 80
        largerFrame.size.height += 36

        let nextNotes: [(UInt16, String)] = [(7, "x"), (8, "c")]
        for (index, frame) in [largerFrame, originalFrame].enumerated() {
            window.setFrame(frame, display: true)
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let row = index + 1
            XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: row, channel: 0, field: .note))

            let state = try XCTUnwrap(chrome.viewportState)
            let gutter = chrome.rowEntries[state.anchorRowIndex]
            let layout = try XCTUnwrap(app.text.layoutManager)
            let field = try XCTUnwrap(app.text.activeFieldRange)
            let glyph = layout.glyphRange(forCharacterRange: field, actualCharacterRange: nil)
            let line = layout.lineFragmentUsedRect(forGlyphAt: glyph.location, effectiveRange: nil)
            let origin = app.text.textContainerOrigin
            let body = chrome.convert(line.offsetBy(dx: origin.x, dy: origin.y), from: app.text)
            XCTAssertEqual(gutter.rowIndex, row)
            XCTAssertEqual(gutter.rect.minY, body.minY, "window size \(frame.size)")
            XCTAssertEqual(gutter.rect.height, body.height)

            let note = nextNotes[index]
            try app.windowKey(note.0, note.1)
            try app.windowKey(note.0, note.1, type: .keyUp)
            let afterEntry = try XCTUnwrap(chrome.viewportState)
            let nextGutter = chrome.rowEntries[afterEntry.anchorRowIndex]
            XCTAssertEqual(nextGutter.rowIndex, row + 1)
            XCTAssertEqual(nextGutter.rect.minY, gutter.rect.minY,
                "window size \(frame.size), slots \(state.visibleRowCount) before and \(afterEntry.visibleRowCount) after entry")
        }
    }

    func testTrackerAndSongOrderActionsShareOneChronologicalHistory() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        try app.send(ApplicationMenuBuilder.Actions.showSongOrderEditor)
        app.controls.editModeButton.performClick(nil)
        var history: [(label: String, before: BlankTrackerDocument, after: BlankTrackerDocument)] = []
        func record(_ label: String, _ perform: () throws -> Void) throws {
            let before = try app.document()
            let revision = app.delegate.contentRevisionForTesting
            try perform()
            let after = try app.document()
            XCTAssertFalse(after.hasSameContent(as: before), label)
            XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + 1, label)
            try app.checkHistory(undo: label)
            history.append((label, before, after))
        }

        try record("Enter Note") { try app.key(6, "z") }
        XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 1)
        XCTAssertTrue(app.text.string.contains("C-4"))
        try record("New Instrument") { try app.send(ApplicationMenuBuilder.Actions.newInstrument) }
        try record("Enter Key-Off") { try app.key(50, String(UnicodeScalar(96))) }
        XCTAssertEqual(try app.document().pattern.rows[1][0].note, 97)
        try app.key(126)
        try record("Clear Field") { try app.key(51) }
        XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 2)

        try record("New Pattern") { try app.orderButton("createNewPattern:").performClick(nil) }
        let order = try XCTUnwrap(app.delegate.songOrderEditorForTesting?.window?.contentView as? SongOrderEditorContentView)
        XCTAssertEqual(order.displayState.orderRows[0].patternIndex, 0)
        XCTAssertEqual(try app.document().currentPatternIndex, 1)
        XCTAssertEqual(app.controls.patternSelector.indexOfSelectedItem, 1)
        try record("Assign Pattern") { try app.clickPattern(1, count: 2) }
        let assigned = app.delegate.contentRevisionForTesting
        try app.clickPattern(0, count: 1)
        XCTAssertEqual(try app.document().currentPatternIndex, 0)
        XCTAssertEqual(order.displayState.orderRows[0].patternIndex, 1)
        try app.clickPattern(1, count: 2)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, assigned)
        XCTAssertEqual(try app.document().currentPatternIndex, 1)
        XCTAssertFalse(try app.orderButton("moveSelectedOrderDown:", titled: "▼ MOVE DOWN").isEnabled)

        try record("Duplicate Pattern") { try app.orderButton("duplicateCurrentPattern:").performClick(nil) }
        XCTAssertEqual(try app.document().currentPatternIndex, 2)
        XCTAssertEqual(order.displayState.orderRows[0].patternIndex, 1)
        try record("Insert Order") { try app.orderButton("insertOrderAfterSelected:").performClick(nil) }
        try record("Duplicate Order") { try app.orderButton("duplicateSelectedOrder:").performClick(nil) }
        try app.send(ApplicationMenuBuilder.Actions.showSampleEditor)
        let sampleWindow = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.windowController is SampleEditorWindowController })
        defer { sampleWindow.close() }
        let sine = try XCTUnwrap(app.views(in: sampleWindow.contentView).compactMap { $0 as? NSButton }
            .first { $0.action == NSSelectorFromString("generateSine:") })
        try record("Generate Sine Sample") { sine.performClick(nil) }
        sampleWindow.orderOut(nil)
        try record("Change Speed") { try app.commitTiming(app.controls.speedField, "31") }
        try record("Change BPM") { try app.commitTiming(app.controls.tempoField, "255") }
        XCTAssertEqual(order.displayState.orderRows.map(\.patternIndex), [1, 1, 1])
        try record("Assign Pattern") { try app.orderButton("stepSelectedOrderPatternUp:").performClick(nil) }
        XCTAssertEqual(order.displayState.orderRows.map(\.patternIndex), [1, 1, 2])
        XCTAssertFalse(try app.orderButton("stepSelectedOrderPatternUp:", titled: "+").isEnabled)
        try record("Move Order Up") { try app.orderButton("moveSelectedOrderUp:").performClick(nil) }
        XCTAssertEqual(order.displayState.orderRows.map(\.patternIndex), [1, 2, 1])
        try record("Move Order Down") { try app.orderButton("moveSelectedOrderDown:").performClick(nil) }
        try record("Delete Order") { try app.orderButton("deleteSelectedOrder:").performClick(nil) }
        try record("Assign Pattern") { try app.orderButton("stepSelectedOrderPatternDown:").performClick(nil) }
        XCTAssertEqual(order.displayState.orderRows.map(\.patternIndex), [1, 0])
        XCTAssertTrue(app.text.string.contains("C-4"))
        try record("Clear Current Pattern") { try app.orderButton("clearCurrentPattern:").performClick(nil) }

        for edit in history.reversed() {
            try app.checkHistory(undo: edit.label)
            let revision = app.delegate.contentRevisionForTesting
            try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
            XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + 1, edit.label)
            XCTAssertTrue(try app.document().hasSameContent(as: edit.before), edit.label)
            XCTAssertEqual(order.displayState.selectedOrderPosition, try app.document().currentPosition)
            XCTAssertEqual(order.displayState.selectedPatternIndex, try app.document().currentPatternIndex)
            try app.checkHistory(redo: edit.label)
        }
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        for edit in history {
            try app.checkHistory(redo: edit.label)
            try app.send(ApplicationMenuBuilder.Actions.redoDocumentEdit)
            XCTAssertTrue(try app.document().hasSameContent(as: edit.after), edit.label)
        }
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.redoDocumentEdit))
    }

    func testTrackerNoOpsAndNavigationPreserveRedoAndTwentyLevelBound() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        try app.key(6, "z")
        XCTAssertEqual(app.delegate.contentRevisionForTesting, 0)
        app.controls.editModeButton.performClick(nil)
        try app.key(6, "z", repeatKey: true)
        try app.key(6, "z", type: .keyUp)
        try app.key(124)
        try app.key(18, "1")
        XCTAssertEqual(app.delegate.contentRevisionForTesting, 0)
        try app.key(123)
        for _ in 0..<22 { try app.key(6, "z") }
        XCTAssertEqual(app.delegate.contentRevisionForTesting, 22)
        for _ in 0..<20 { try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit) }
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        XCTAssertEqual(try app.document().pattern.rows.prefix(3).map { $0[0].note }, [49, 49, 0])

        try app.key(115)
        let revision = app.delegate.contentRevisionForTesting
        try app.key(6, "z")
        XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 1)
        try app.key(48)
        try app.key(51)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        try app.checkHistory(redo: "Enter Note")
        try app.key(7, "x")
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + 1)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.redoDocumentEdit))
    }

    func testTrackerModifiedChordPreservesHistoryAndPreviewThroughWindow() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        var fixture = BlankTrackerDocument.makeDefault()
        XCTAssertTrue(fixture.generateSineInSelectedEmptySample())
        app.delegate.installEditableCopyForTesting(fixture)
        app.audition.acceptsPreview = true
        app.controls.editModeButton.performClick(nil)
        try app.focusTracker()

        XCTAssertFalse(try app.windowKey(6, "z"))
        XCTAssertEqual(app.delegate.notePreviewTokenForTesting?.noteValue, 49)
        XCTAssertFalse(try app.windowKey(6, "z", type: .keyUp))
        XCTAssertNil(app.delegate.notePreviewTokenForTesting)
        let edited = try app.document()
        XCTAssertEqual(edited.pattern.rows[0][0].note, 49)
        XCTAssertEqual(app.audition.previewCount, 1)
        XCTAssertEqual(app.audition.releaseCount, 1)
        try app.checkHistory(undo: "Enter Note")
        XCTAssertTrue(try app.windowKey(6, "z", modifiers: .command))
        XCTAssertTrue(try app.document().hasSameContent(as: fixture))
        try app.checkHistory(redo: "Enter Note")
        XCTAssertTrue(try app.windowKey(6, "Z", modifiers: [.command, .shift]))
        XCTAssertTrue(try app.document().hasSameContent(as: edited))
        XCTAssertTrue(try app.windowKey(6, "z", modifiers: .command))
        try app.checkHistory(redo: "Enter Note")

        let before = try app.document()
        let revision = app.delegate.contentRevisionForTesting
        let cursor = app.delegate.trackerCursorForTesting
        let preparedRevision = app.delegate.preparedPlaybackRevisionForTesting
        let token = app.delegate.notePreviewTokenForTesting
        let previews = app.audition.previewCount
        let releases = app.audition.releaseCount
        let cancellations = app.audition.cancelCount

        let protected: [(UInt16, String, NSEvent.ModifierFlags)] = [
            (6, "z", [.command, .control]), (6, "z", .function),
            (7, "x", .control), (8, "c", .option),
            (50, "`", .command), (51, "\u{8}", .command), (117, "\u{7F}", .control),
            (47, ".", .option)
        ]
        for (code, character, modifiers) in protected {
            _ = try app.windowKey(code, character, modifiers: modifiers)
            _ = try app.windowKey(code, character, modifiers: modifiers, repeatKey: true)
            _ = try app.windowKey(code, character, modifiers: modifiers, type: .keyUp)
            XCTAssertTrue(try app.document() == before, "Protected chord changed the document: \(character)")
            XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
            XCTAssertEqual(app.delegate.trackerCursorForTesting, cursor)
            XCTAssertEqual(app.delegate.preparedPlaybackRevisionForTesting, preparedRevision)
            XCTAssertEqual(app.delegate.notePreviewTokenForTesting, token)
            XCTAssertEqual(app.audition.previewCount, previews)
            XCTAssertEqual(app.audition.releaseCount, releases)
            XCTAssertEqual(app.audition.cancelCount, cancellations)
            XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
            try app.checkHistory(redo: "Enter Note")
        }
        XCTAssertTrue(try app.windowKey(6, "Z", modifiers: [.command, .shift]))
        XCTAssertTrue(try app.document().hasSameContent(as: edited))
    }

    func testTrackerPreviewReleaseUsesAdmittedPhysicalKeyAndGeneration() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        var fixture = BlankTrackerDocument.makeDefault()
        XCTAssertTrue(fixture.generateSineInSelectedEmptySample())
        app.delegate.installEditableCopyForTesting(fixture)
        app.audition.acceptsPreview = true
        try app.focusTracker()
        let revision = app.delegate.contentRevisionForTesting

        try app.windowKey(6, "z")
        let first = try XCTUnwrap(app.delegate.notePreviewTokenForTesting)
        XCTAssertEqual(first.noteValue, 49)
        // A differently mapped physical key can report the same character after a layout or modifier change.
        try app.windowKey(7, "z", modifiers: [.control, .command])
        try app.windowKey(7, "Z", type: .keyUp)
        try app.windowKey(6, "Z", modifiers: [.control, .command], repeatKey: true)
        XCTAssertEqual(app.delegate.notePreviewTokenForTesting, first)
        XCTAssertEqual(app.audition.previewCount, 1)
        XCTAssertEqual(app.audition.releaseCount, 0)
        try app.windowKey(6, "Z", modifiers: [.control, .command], type: .keyUp)
        XCTAssertNil(app.delegate.notePreviewTokenForTesting)
        XCTAssertEqual(app.audition.releaseCount, 1)
        try app.windowKey(6, "z", type: .keyUp)
        XCTAssertEqual(app.audition.releaseCount, 1)

        try app.windowKey(6, "Z", modifiers: .shift)
        let shifted = try XCTUnwrap(app.delegate.notePreviewTokenForTesting)
        try app.windowKey(7, "z")
        let replacement = try XCTUnwrap(app.delegate.notePreviewTokenForTesting)
        XCTAssertNotEqual(replacement, shifted)
        XCTAssertEqual(replacement.keyIdentity, shifted.keyIdentity)
        try app.windowKey(6, "z", type: .keyUp)
        XCTAssertEqual(app.delegate.notePreviewTokenForTesting, replacement)
        XCTAssertEqual(app.audition.releaseCount, 1)
        try app.windowKey(7, "x", modifiers: .option, type: .keyUp)
        XCTAssertNil(app.delegate.notePreviewTokenForTesting)
        XCTAssertEqual(app.audition.releaseCount, 2)

        try app.windowKey(6, "z")
        XCTAssertNotNil(app.delegate.notePreviewTokenForTesting)
        // Space requests Play from stopped transport and cancels the existing editor audition.
        try app.windowKey(49, " ")
        XCTAssertNil(app.delegate.notePreviewTokenForTesting)
        if app.engine.state.isPlaying || app.engine.isPreparingPlayback { try app.windowKey(49, " ") }
        XCTAssertFalse(app.engine.state.isPlaying)
        XCTAssertFalse(app.engine.isPreparingPlayback)
        try app.focusTracker()
        try app.windowKey(7, "z")
        let fresh = try XCTUnwrap(app.delegate.notePreviewTokenForTesting)
        try app.windowKey(6, "z", type: .keyUp)
        XCTAssertEqual(app.delegate.notePreviewTokenForTesting, fresh)
        try app.windowKey(7, "z", type: .keyUp)
        XCTAssertNil(app.delegate.notePreviewTokenForTesting)
        XCTAssertEqual(app.audition.releaseCount, 3)
        XCTAssertTrue(try app.document() == fixture)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
    }

    func testTrackerProtectedChordPreservesLoadedAndActiveLoopState() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        app.delegate.loadModuleForTesting(from: repository.appendingPathComponent(
            "tests/reference-xm/generated/instrument-sustained-defaults.xm"))
        app.audition.acceptsPreview = true
        app.controls.editModeButton.performClick(nil)
        try app.focusTracker()
        let loadedSong = app.engine.song
        let loadedCursor = app.delegate.trackerCursorForTesting
        let loadedRevision = app.delegate.contentRevisionForTesting
        let loadedPreviews = app.audition.previewCount
        try app.windowKey(6, "z", modifiers: [.control, .command])
        try app.windowKey(6, "z", type: .keyUp)
        XCTAssertNil(app.delegate.editableDocumentForTesting)
        XCTAssertTrue(app.engine.song == loadedSong)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, loadedCursor)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, loadedRevision)
        XCTAssertEqual(app.audition.previewCount, loadedPreviews)
        XCTAssertNil(app.delegate.notePreviewTokenForTesting)
        try app.windowKey(6, "z")
        XCTAssertNotNil(app.delegate.notePreviewTokenForTesting)
        XCTAssertEqual(app.audition.previewCount, loadedPreviews + 1)
        try app.windowKey(6, "z", type: .keyUp)
        XCTAssertNil(app.delegate.notePreviewTokenForTesting)
        XCTAssertNil(app.delegate.editableDocumentForTesting)

        var fixture = BlankTrackerDocument.makeDefault()
        XCTAssertTrue(fixture.generateSineInSelectedEmptySample())
        app.delegate.installEditableCopyForTesting(fixture)
        if app.controls.editModeButton.state == .off { app.controls.editModeButton.performClick(nil) }
        try app.focusTracker()
        try app.windowKey(6, "z")
        try app.windowKey(6, "z", type: .keyUp)
        try app.send(ApplicationMenuBuilder.Actions.playCurrentPattern)
        XCTAssertTrue(app.engine.state.isPlaying)
        try app.focusTracker()
        let before = try app.document()
        let cursor = app.delegate.trackerCursorForTesting
        let revision = app.delegate.contentRevisionForTesting
        let prepared = app.delegate.preparedPlaybackRevisionForTesting
        let previews = app.audition.previewCount
        XCTAssertNotNil(prepared)
        XCTAssertNil(app.engine.userLoopRefreshStatusForTesting)
        XCTAssertFalse(app.engine.hasPendingEditablePatternLoopRefreshForTesting)
        try app.windowKey(6, "z", modifiers: [.control, .command])
        try app.windowKey(51, "\u{8}", modifiers: .command)
        try app.windowKey(6, "z", type: .keyUp)
        XCTAssertTrue(try app.document() == before)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, cursor)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        XCTAssertEqual(app.delegate.preparedPlaybackRevisionForTesting, prepared)
        XCTAssertNil(app.engine.userLoopRefreshStatusForTesting)
        XCTAssertFalse(app.engine.hasPendingEditablePatternLoopRefreshForTesting)
        XCTAssertEqual(app.audition.previewCount, previews)
        XCTAssertNil(app.delegate.notePreviewTokenForTesting)
        XCTAssertTrue(app.engine.state.isPlaying)
        try app.windowKey(49, " ")
        XCTAssertFalse(app.engine.state.isPlaying)
        try app.checkHistory(undo: "Enter Note")
    }

    func testTrackerShowsDecodedXMEffectLabelsInLoadedAndEditablePatterns() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tests/reference-xm/generated", isDirectory: true)
        let tracker = app.window.trackerEditorView
        let chrome = tracker.trackerChromeOverlayView

        let amigaURL = fixtures.appendingPathComponent("amiga-fine-extra-fine-finetune.xm")
        app.delegate.loadModuleForTesting(from: amigaURL)
        XCTAssertEqual(app.engine.song?.usesLinearFrequencyTable, false)
        let amigaContext = LoadedModuleEditableCopyContext.loadedReadOnly(
            metadata: try ModuleMetadataLoader().load(fromPath: amigaURL.path), playbackSong: app.engine.song,
            selection: .default, currentPatternIndex: 0, isPlaybackActive: false
        )
        XCTAssertEqual(LoadedModuleEditableCopyPlanner.plan(context: amigaContext), .unavailable(.nonLinearFrequencyTable))
        XCTAssertTrue(app.text.string.contains("... .. .. E10   ... .. .. E20   ... .. .. X10   ... .. .. X20"))
        for _ in 0..<19 { try app.key(48) }
        XCTAssertEqual(app.delegate.trackerCursorForTesting.channel, 19)
        XCTAssertGreaterThan(tracker.gridScrollView.contentView.bounds.minX, 0)

        let linearURL = fixtures.appendingPathComponent("tracker-effect-labels-v1.xm")
        let parsed = try ModuleMetadataLoader().load(fromPath: linearURL.path)
        app.delegate.loadModuleForTesting(from: linearURL)
        XCTAssertEqual(app.engine.song?.usesLinearFrequencyTable, true)
        XCTAssertNil(app.delegate.editableDocumentForTesting)
        XCTAssertFalse(app.text.isEditable)
        let loaded = try XCTUnwrap(app.engine.song?.patternsByIndex[0])
        XCTAssertEqual(loaded.rows[2].cells.map(\.effectType), [0x1D, 0x21, 0x21, 0x12])
        XCTAssertEqual(loaded.rows[2].cells.map(\.effectParam), [0x00, 0x10, 0x2F, 0xAB])
        XCTAssertEqual(loaded.rows[3].cells.map(\.effectType), [0x0E, 0x21, 0x23, 0x0F])
        XCTAssertEqual(loaded.rows[3].cells.map(\.effectParam), [0x9C, 0x50, 0x00, 0x20])

        let openingRows = [
            "C-4 01 30 G40   E-4 01 50 H00   ... .. .. F03   ... .. .. ...",
            "... .. .. K00   ... .. .. L00   ... .. .. P00   ... .. .. R00",
            "... .. .. T00   ... .. .. X10   ... .. .. X2F   ... .. .. ?AB",
            "... .. .. E9C   ... .. .. X50   ... .. .. ?00   ... .. .. F20",
            "... .. .. ?5A   ... .. .. ...   ... .. .. ...   ... .. .. ...",
        ].map { "    " + $0 }
        let state = try XCTUnwrap(chrome.viewportState)
        let lines = app.text.string.components(separatedBy: "\n")
        XCTAssertTrue(chrome.rowEntries.prefix(state.anchorRowIndex).allSatisfy { $0.rowIndex == nil })
        XCTAssertEqual(Array(lines.dropFirst(state.anchorRowIndex).prefix(openingRows.count)), openingRows)
        XCTAssertEqual(lines[state.anchorRowIndex].utf16.count, 65)
        let rowZero = try XCTUnwrap(chrome.rowEntries.first { $0.rowIndex == 0 })
        try app.key(126)
        XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 15)
        let lastRow = try XCTUnwrap(chrome.rowEntries.first { $0.rowIndex == 15 })
        XCTAssertEqual(lastRow.rect.midY, rowZero.rect.midY, accuracy: 0.5)
        XCTAssertTrue(chrome.rowEntries.suffix(from: state.anchorRowIndex + 1).allSatisfy { $0.rowIndex == nil })
        try app.key(125)
        XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 0)

        for _ in 0..<2 { try app.key(125) }
        for _ in 0..<3 { try app.key(124) }
        let command = try XCTUnwrap(app.text.activeFieldRange)
        let rendered = app.text.string as NSString
        XCTAssertEqual(rendered.substring(with: command), "T")
        XCTAssertEqual(app.text.textStorage?.attribute(.backgroundColor, at: command.location, effectiveRange: nil) as? NSColor,
                       app.text.theme.rowHighlight)
        try app.key(124)
        XCTAssertEqual(rendered.substring(with: try XCTUnwrap(app.text.activeFieldRange)), "00")

        let revision = app.delegate.contentRevisionForTesting
        app.controls.editModeButton.performClick(nil)
        try app.key(51)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        XCTAssertEqual(app.engine.song?.patternsByIndex[0], loaded)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))

        try app.send(ApplicationMenuBuilder.Actions.makeEditableCopy)
        XCTAssertEqual(try app.document().patterns, parsed.xmPatterns)
        try app.key(115)
        let copyState = try XCTUnwrap(chrome.viewportState)
        let copyLines = app.text.string.components(separatedBy: "\n")
        XCTAssertEqual(Array(copyLines.dropFirst(copyState.anchorRowIndex).prefix(openingRows.count)), openingRows)
    }

    func testTrackerFieldKeysCommitExactBytesThroughWindowAndRoundTripUndoAndXM() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        var fixture = BlankTrackerDocument.makeDefault()
        fixture.pattern = BlankTrackerDocument.makeEmptyPattern(index: 0, rowCount: 4, channels: 2)
        fixture.pattern.rows[0][0] = .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0x1A)
        let imported = XMPatternEventCell(note: 0, instrument: 0, volumeColumn: 0, effectType: 0x12, effectParam: 0xAB)
        fixture.pattern.rows[3][0] = imported
        fixture.pattern.rows[0][1] = imported
        XCTAssertTrue(fixture.generateSineInSelectedEmptySample())
        app.delegate.installEditableCopyForTesting(fixture)
        app.controls.editModeButton.performClick(nil)
        app.audition.acceptsPreview = true
        try app.focusTracker()
        let revision = app.delegate.contentRevisionForTesting
        var edits: [(String, BlankTrackerDocument)] = []
        func record(_ label: String) throws {
            try app.checkHistory(undo: label)
            edits.append((label, try app.document()))
            XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + UInt64(edits.count))
        }

        try app.windowKey(5, "g")
        XCTAssertEqual(app.delegate.notePreviewTokenForTesting?.noteValue, 55)
        try record("Enter Note")
        try app.key(115)
        try app.key(124)
        let canonicalText = app.text.string
        try app.windowKey(29, "0")
        try app.windowKey(29, "0", repeatKey: true)
        XCTAssertEqual(app.text.pendingFieldEntry?.text, "0_")
        XCTAssertEqual(app.text.string, canonicalText)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 0, channel: 0, field: .instrument))
        XCTAssertEqual(try app.document(), edits[0].1)
        try app.windowKey(5, "G", modifiers: .control, type: .keyUp)
        XCTAssertEqual(app.audition.releaseCount, 1)
        XCTAssertNil(app.delegate.notePreviewTokenForTesting)
        try app.windowKey(19, "2")
        try record("Enter Instrument Number")
        XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 1)
        try app.windowKey(3, "f")
        try app.windowKey(3, "F", modifiers: .shift)
        try record("Enter Instrument Number")
        try app.key(115)
        try app.key(124)
        try app.windowKey(21, "4")
        try app.windowKey(29, "0")
        try record("Enter Volume Byte")
        try app.key(115)
        try app.key(124)
        try app.windowKey(3, "f")
        try record("Enter Effect Command")
        XCTAssertEqual(try app.document().pattern.rows[0][0].effectParam, 0x1A)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 0, channel: 0, field: .effectParam))
        try app.windowKey(3, "f", repeatKey: true)
        XCTAssertNil(app.text.pendingFieldEntry)
        // Revisit the parameter to exercise standalone field entry in this round-trip.
        try app.key(123)
        try app.key(124)
        try app.windowKey(29, "0")
        try app.windowKey(22, "6")
        try record("Enter Effect Parameter")
        try app.key(123)
        try app.windowKey(5, "G", modifiers: .shift)
        try record("Enter Effect Command")
        try app.key(123)
        try app.key(124)
        try app.windowKey(21, "4")
        try app.windowKey(29, "0")
        try record("Enter Effect Parameter")
        try app.key(123)
        try app.windowKey(29, "0")
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 2, channel: 0, field: .effectParam))
        XCTAssertEqual(try app.document(), edits.last?.1)
        try app.windowKey(20, "3")
        try app.windowKey(3, "f")
        try record("Enter Effect Parameter")
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 3, channel: 0, field: .effectType))
        try app.key(124)
        try app.windowKey(20, "3")
        try app.windowKey(3, "f")
        try record("Enter Effect Parameter")
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 3, channel: 0, field: .effectParam))
        XCTAssertEqual(app.audition.previewCount, 1)

        let edited = try app.document()
        XCTAssertEqual(edited.pattern.rows, [
            [.init(note: 55, instrument: 2, volumeColumn: 0x40, effectType: 0x0F, effectParam: 6), imported],
            [.init(note: 0, instrument: 0xFF, volumeColumn: 0, effectType: 0x10, effectParam: 0x40), .empty],
            [.init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0x3F), .empty],
            [.init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0x12, effectParam: 0x3F), .empty],
        ])
        for field in ["F06", "G40", "03F", "?3F"] { XCTAssertTrue(app.text.string.contains(field)) }
        XCTAssertEqual(edited.selection, fixture.selection)
        XCTAssertEqual(edited.instrumentPalette, fixture.instrumentPalette)
        XCTAssertEqual(edited.orderTable, fixture.orderTable)
        let url = try writeTimingFixture(EditableXMWriter().data(from: edited))
        XCTAssertEqual(try ModuleMetadataLoader().load(fromPath: url.path).xmPatterns, edited.patterns)

        for index in edits.indices.reversed() {
            try app.checkHistory(undo: edits[index].0)
            try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
            XCTAssertEqual(try app.document(), index == 0 ? fixture : edits[index - 1].1)
        }
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        for (label, snapshot) in edits {
            try app.checkHistory(redo: label)
            try app.send(ApplicationMenuBuilder.Actions.redoDocumentEdit)
            XCTAssertEqual(try app.document(), snapshot)
        }
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.redoDocumentEdit))
    }

    func testCompleteEffectEntryReturnsToCommandFocusWithSeparateUndoRedo() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        var fixture = BlankTrackerDocument.makeDefault()
        fixture.pattern = BlankTrackerDocument.makeEmptyPattern(index: 0, rowCount: 8, channels: 2)
        fixture.pattern.rows[0][1] = .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0, effectParam: 0x1A)
        app.delegate.installEditableCopyForTesting(fixture)
        app.controls.editModeButton.performClick(nil)
        try app.focusTracker()
        try app.windowKey(48, "\t")
        for _ in 0..<3 { try app.key(124) }
        let revision = app.delegate.contentRevisionForTesting

        let digits: [(UInt16, String, UInt8)] = [(22, "6", 6), (23, "5", 5), (21, "4", 4)]
        for (row, (key, digit, parameter)) in digits.enumerated() {
            try app.windowKey(3, "F", modifiers: .shift)
            XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: row, channel: 1, field: .effectParam))
            XCTAssertEqual(try app.document().pattern.rows[row][1].effectParam, row == 0 ? 0x1A : 0)
            try app.checkHistory(undo: "Enter Effect Command")
            try app.windowKey(29, "0")
            XCTAssertEqual(app.text.pendingFieldEntry?.text, "0_")
            try app.windowKey(key, digit)
            XCTAssertEqual(try app.document().pattern.rows[row][1], .init(
                note: 0, instrument: 0, volumeColumn: 0, effectType: 0x0F, effectParam: parameter
            ))
            XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: row + 1, channel: 1, field: .effectType))
            try app.checkHistory(undo: "Enter Effect Parameter")
        }
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + 6)
        let rendered = app.text.string as NSString
        let effectLocations = ["F06", "F05", "F04"].map { rendered.range(of: $0).location }
        XCTAssertFalse(effectLocations.contains(NSNotFound))
        XCTAssertEqual(effectLocations, effectLocations.sorted())
        XCTAssertEqual(app.text.activeFieldRange?.length, 1)
        XCTAssertTrue(try app.document().pattern.rows.allSatisfy { $0[0] == .empty })

        let complete = try app.document()
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        XCTAssertEqual(try app.document().pattern.rows[2][1].effectType, 0x0F)
        XCTAssertEqual(try app.document().pattern.rows[2][1].effectParam, 0)
        try app.checkHistory(undo: "Enter Effect Command", redo: "Enter Effect Parameter")
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        XCTAssertEqual(try app.document().pattern.rows[2][1], .empty)
        try app.checkHistory(redo: "Enter Effect Command")
        try app.send(ApplicationMenuBuilder.Actions.redoDocumentEdit)
        XCTAssertEqual(try app.document().pattern.rows[2][1].effectType, 0x0F)
        XCTAssertEqual(try app.document().pattern.rows[2][1].effectParam, 0)
        try app.send(ApplicationMenuBuilder.Actions.redoDocumentEdit)
        XCTAssertEqual(try app.document(), complete)

        try app.key(126)
        try app.key(126)
        try app.key(124)
        try app.windowKey(29, "0")
        try app.windowKey(26, "7")
        XCTAssertEqual(try app.document().pattern.rows[1][1].effectType, 0x0F)
        XCTAssertEqual(try app.document().pattern.rows[1][1].effectParam, 7)
        XCTAssertTrue(app.text.string.contains("F07"))
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 2, channel: 1, field: .effectParam))
        let parameterRange = try XCTUnwrap(app.text.activeFieldRange)
        XCTAssertEqual((app.text.string as NSString).substring(with: parameterRange), "04")
        try app.checkHistory(undo: "Enter Effect Parameter")
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        XCTAssertEqual(try app.document(), complete)
    }

    func testEffectCompletionUsesNonUnitEditStepAndClampsAtLastRow() throws {
        let application = NSApplication.shared
        let previousMenu = application.mainMenu
        let output = RuntimeCMixerAudioEngine(sampleRate: 48_000, channelCount: 1, startsOutputHostOnDemand: false)
        let delegate = AppDelegate(playbackEngine: PlaybackEngine(audioEngine: output, startsRealtimeTimer: false),
            playbackTimingRecorder: PlaybackTimingTraceRecorder(isEnabled: false), auditionSink: AppEditAuditionSink(),
            trackerEditStep: 3)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        defer {
            delegate.trackerWindowForTesting?.close()
            application.mainMenu = previousMenu
        }
        var fixture = BlankTrackerDocument.makeDefault()
        fixture.pattern = BlankTrackerDocument.makeEmptyPattern(index: 0, rowCount: 5, channels: 1)
        delegate.installEditableCopyForTesting(fixture)
        let controller = try XCTUnwrap(delegate.trackerWindowForTesting)
        let window = try XCTUnwrap(controller.window)
        controller.controlPanelView.editModeButton.performClick(nil)
        XCTAssertTrue(window.makeFirstResponder(controller.trackerEditorView.metadataTextView))
        func key(_ code: UInt16, _ character: String = "") throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
            window.sendEvent(event)
        }

        for _ in 0..<3 { try key(124) }
        let entries: [(UInt16, String, Int)] = [(22, "6", 3), (23, "5", 4), (21, "4", 4)]
        for (keyCode, digit, expectedRow) in entries {
            try key(3, "f")
            try key(29, "0")
            try key(keyCode, digit)
            XCTAssertEqual(delegate.trackerCursorForTesting, .init(row: expectedRow, channel: 0, field: .effectType))
        }
        let rows = try XCTUnwrap(delegate.editableDocumentForTesting).pattern.rows.map { $0[0] }
        XCTAssertEqual(rows.map(\.effectType), [0x0F, 0, 0, 0x0F, 0x0F])
        XCTAssertEqual(rows.map(\.effectParam), [6, 0, 0, 5, 4])
    }

    func testUnchangedEffectCompletionAndRepeatsPreserveRedo() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        var fixture = BlankTrackerDocument.makeDefault()
        fixture.pattern.rows[0][0] = .init(note: 0, instrument: 0, volumeColumn: 0, effectType: 0x0F, effectParam: 6)
        app.delegate.installEditableCopyForTesting(fixture)
        app.controls.editModeButton.performClick(nil)
        try app.focusTracker()
        try app.windowKey(6, "z")
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        let before = try app.document()
        let revision = app.delegate.contentRevisionForTesting

        try app.key(115)
        for _ in 0..<3 { try app.key(124) }
        try app.windowKey(3, "f", repeatKey: true)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 0, channel: 0, field: .effectType))
        try app.windowKey(3, "f")
        try app.windowKey(3, "f", repeatKey: true)
        XCTAssertNil(app.text.pendingFieldEntry)
        try app.windowKey(29, "0")
        try app.windowKey(29, "0", repeatKey: true)
        XCTAssertEqual(app.text.pendingFieldEntry?.text, "0_")
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 0, channel: 0, field: .effectParam))

        let window = try XCTUnwrap(app.window.window)
        let size = window.contentLayoutRect.size
        window.setContentSize(NSSize(width: size.width + 30, height: size.height + 30))
        window.displayIfNeeded()
        XCTAssertEqual(app.text.pendingFieldEntry?.text, "0_")
        try app.windowKey(22, "6")
        try app.windowKey(22, "6", repeatKey: true)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 1, channel: 0, field: .effectType))
        XCTAssertNil(app.text.pendingFieldEntry)
        XCTAssertEqual(try app.document(), before)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        try app.checkHistory(redo: "Enter Note")
        try app.send(ApplicationMenuBuilder.Actions.redoDocumentEdit)
        XCTAssertEqual(try app.document().pattern.rows[0][0].note, 49)
    }

    func testInterruptedEffectEntryAdvancesWithParameterFocus() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        app.controls.editModeButton.performClick(nil)
        try app.focusTracker()
        for _ in 0..<3 { try app.key(124) }
        let window = try XCTUnwrap(app.window.window)
        let interruptions: [() throws -> Void] = [
            { try app.windowKey(53, "\u{1B}") },
            {
                try app.windowKey(18, "1")
                try app.windowKey(53, "\u{1B}")
            },
            {
                try app.key(125)
                try app.key(126)
            },
            {
                XCTAssertTrue(window.makeFirstResponder(nil))
                try app.focusTracker()
            },
            {
                app.controls.editModeButton.performClick(nil)
                app.controls.editModeButton.performClick(nil)
                try app.focusTracker()
            },
            { try app.windowKey(14, "e", modifiers: .option) },
        ]
        for interrupt in interruptions {
            try app.windowKey(3, "f")
            let revision = app.delegate.contentRevisionForTesting
            let committed = try app.document()
            XCTAssertEqual(committed.pattern.rows[0][0].effectType, 0x0F)
            try interrupt()
            XCTAssertNil(app.text.pendingFieldEntry)
            XCTAssertEqual(try app.document(), committed)
            XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
            try app.windowKey(29, "0")
            try app.windowKey(22, "6")
            XCTAssertEqual(try app.document().pattern.rows[0][0].effectParam, 6)
            XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 1, channel: 0, field: .effectParam))
            try app.key(115)
            try app.key(123)
        }

        try app.windowKey(3, "f")
        try app.windowKey(18, "1")
        try app.windowKey(5, "g")
        XCTAssertEqual(app.text.pendingFieldEntry?.text, "1_")
        XCTAssertEqual(try app.document().pattern.rows[0][0].effectParam, 6)
        try app.windowKey(19, "2")
        XCTAssertEqual(try app.document().pattern.rows[0][0].effectParam, 0x12)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 1, channel: 0, field: .effectParam))
    }

    func testTrackerFieldDraftCancellationAndNoOpsPreserveRedo() async throws {
        let app = try AppEditHarness()
        defer { app.close() }
        app.controls.editModeButton.performClick(nil)
        try app.focusTracker()
        try app.windowKey(6, "z")
        XCTAssertTrue(try app.windowKey(6, "z", modifiers: .command))
        let before = try app.document()
        let revision = app.delegate.contentRevisionForTesting
        try app.key(115)
        try app.key(124)
        try app.windowKey(14, "e")
        for modifier: NSEvent.ModifierFlags in [.command, .option, .control, .function] {
            try app.windowKey(8, "c", modifiers: modifier)
        }
        try app.windowKey(5, "g")
        XCTAssertEqual(app.text.pendingFieldEntry?.text, "E_")
        try app.windowKey(53, "\u{1B}")
        XCTAssertNil(app.text.pendingFieldEntry)
        try app.windowKey(29, "0")
        try app.windowKey(29, "0")
        XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 1)
        try app.windowKey(14, "e")
        try app.key(115)
        XCTAssertNil(app.text.pendingFieldEntry)
        try app.windowKey(14, "e")
        let window = try XCTUnwrap(app.window.window)
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertNil(app.text.pendingFieldEntry)
        try app.focusTracker()
        try app.windowKey(14, "e")
        app.controls.editModeButton.performClick(nil)
        XCTAssertNil(app.text.pendingFieldEntry)
        try app.windowKey(8, "c")
        XCTAssertNil(app.text.pendingFieldEntry)
        app.controls.editModeButton.performClick(nil)
        try app.windowKey(14, "e")
        try app.windowKey(47, ".")
        XCTAssertNil(app.text.pendingFieldEntry)
        XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 1)
        XCTAssertEqual(try app.document(), before)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        try app.checkHistory(redo: "Enter Note")
        try app.windowKey(14, "e")
        XCTAssertTrue(try app.windowKey(6, "Z", modifiers: [.command, .shift]))
        XCTAssertNil(app.text.pendingFieldEntry)
        try app.windowKey(14, "e")
        try app.send(ApplicationMenuBuilder.Actions.newTrackerDocument)
        XCTAssertNil(app.text.pendingFieldEntry)
        try app.key(8, "c")
        try app.key(8, "c")
        XCTAssertNil(app.text.pendingFieldEntry)
        try await app.dismissSheet("Cancel")
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + 1)
        try app.checkHistory(undo: "Enter Note")
    }

    func testTrackerFieldKeysRejectPendingOrdinaryPlayAndLoadedSources() async throws {
        let app = try AppEditHarness()
        defer { app.close() }
        app.controls.editModeButton.performClick(nil)
        try app.focusTracker()
        try app.windowKey(6, "z")
        try app.key(124)
        let before = try app.document()
        let revision = app.delegate.contentRevisionForTesting
        let cursor = app.delegate.trackerCursorForTesting
        app.controls.playButton.performClick(nil)
        XCTAssertTrue(app.engine.isPreparingPlayback)
        try app.key(29, "0")
        try app.key(19, "2")
        try await app.waitUntil { app.engine.state.isPlaying }
        try app.key(29, "0")
        try app.key(19, "2")
        XCTAssertNil(app.text.pendingFieldEntry)
        XCTAssertEqual(app.delegate.trackerCursorForTesting.field, cursor.field)
        XCTAssertEqual(try app.document(), before)
        app.controls.stopButton.performClick(nil)

        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for fixture in ["reference-xm/generated/tracker-effect-labels-v1.xm",
                        "reference-xm/generated/amiga-fine-extra-fine-finetune.xm", "fixtures/minimal.mod"] {
            app.delegate.loadModuleForTesting(from: repository.appendingPathComponent("tests/\(fixture)"))
            let song = app.engine.song
            app.controls.editModeButton.performClick(nil)
            try app.key(124)
            let displayed = app.text.string
            try app.key(29, "0")
            try app.key(19, "2")
            try app.key(5, "g")
            XCTAssertNil(app.text.pendingFieldEntry)
            XCTAssertNil(app.delegate.editableDocumentForTesting)
            XCTAssertEqual(app.engine.song, song)
            XCTAssertEqual(app.text.string, displayed)
            XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        }
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
    }

    func testTrackerFieldPairRefreshesLiveLoopAtNativeBoundaryAndDropsStaleDrafts() async throws {
        let app = try AppEditHarness()
        defer { app.close() }
        var pattern = BlankTrackerDocument.makeEmptyPattern(index: 0, rowCount: 8, channels: 1)
        pattern.rows[0][0] = .init(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)
        let instruments = Dictionary(uniqueKeysWithValues: [1, 2].map { slot in
            let sample = makePlaybackSample(instrumentIndex: slot, pcm: Array(repeating: slot == 1 ? 0.25 : -0.25, count: 8),
                                            baseSampleRate: 8363, loopStart: 0, loopLength: 8, loopType: 1)
            return (slot, PlaybackInstrument(index: slot, samples: [sample], noteSampleMap: makeNoteSampleMap()))
        })
        let fixture = BlankTrackerDocument(title: "VTX field refresh", songLength: 1, currentPosition: 0,
            restartPosition: 0, currentPatternIndex: 0, tempo: 125, speed: 3, orderTable: [0], selection: .default,
            instrumentPalette: instruments, patterns: [pattern])
        app.delegate.installEditableCopyForTesting(fixture)
        app.controls.editModeButton.performClick(nil)
        try app.send(ApplicationMenuBuilder.Actions.playCurrentPattern)
        try app.focusTracker()
        let epoch = app.engine.timingTransportEpoch
        let revision = app.delegate.contentRevisionForTesting
        let prepared = app.delegate.preparedPlaybackRevisionForTesting
        let oldPCM = Array(app.output.renderForTesting(frameCount: 512).suffix(128))
        XCTAssertTrue(oldPCM.allSatisfy { $0 > 0 })
        try app.key(124)
        try app.windowKey(29, "0")
        XCTAssertEqual(app.text.pendingFieldEntry?.target.liveLoopEpoch, epoch)
        XCTAssertEqual(try app.document(), fixture)
        XCTAssertFalse(app.engine.hasPendingEditablePatternLoopRefreshForTesting)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        XCTAssertEqual(app.delegate.preparedPlaybackRevisionForTesting, prepared)

        let followed = 3 * 960 + 256
        app.renderThrough(followed, from: 512)
        app.engine.advanceOneTick()
        XCTAssertEqual(app.delegate.trackerCursorForTesting.row, 1)
        XCTAssertNil(app.text.pendingFieldEntry)
        try app.windowKey(19, "2")
        XCTAssertEqual(app.text.pendingFieldEntry?.text, "2_")
        try app.key(115)
        try app.windowKey(29, "0")
        try app.windowKey(19, "2")
        pattern.rows[0][0] = .init(note: 49, instrument: 2, volumeColumn: 0, effectType: 0, effectParam: 0)
        XCTAssertEqual(try app.document().pattern, pattern)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + 1)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        XCTAssertEqual(app.audition.previewCount, 0)

        try await app.waitUntil {
            if case .published = app.engine.userLoopRefreshStatusForTesting { return true }
            return false
        }
        guard case let .published(serial, frame) = app.engine.userLoopRefreshStatusForTesting else {
            return XCTFail("The field refresh did not publish")
        }
        XCTAssertEqual(serial, 1)
        XCTAssertEqual(frame, 8 * 3 * 960)
        app.renderThrough(Int(frame) - 1, from: followed)
        XCTAssertEqual(app.output.renderForTesting(frameCount: 1), Array(oldPCM.prefix(1)))
        let editedPCM = app.output.renderForTesting(frameCount: 512)
        XCTAssertEqual(Array(editedPCM.suffix(128)), oldPCM.map { -$0 })
        XCTAssertEqual(app.output.runtimeUserLoopPosition()?.nativeFrame, frame + 512)
        XCTAssertNil(app.output.consumeRuntimeUserLoopFailure())
        app.engine.advanceOneTick()
        XCTAssertEqual(app.engine.timingTransportEpoch, epoch)
        XCTAssertEqual(app.engine.song?.pattern(for: 0)?.rows[0].cells[0].instrument, 2)
        try app.windowKey(3, "f")
        XCTAssertNotNil(app.text.pendingFieldEntry)
        app.controls.stopButton.performClick(nil)
        XCTAssertNil(app.text.pendingFieldEntry)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + 1)
        try app.checkHistory(undo: "Enter Instrument Number")
    }

    func testCompleteEffectEntryRefreshesInstalledLoopAndExpiresOnFollow() async throws {
        let app = try AppEditHarness()
        defer { app.close() }
        var pattern = BlankTrackerDocument.makeEmptyPattern(index: 0, rowCount: 8, channels: 1)
        pattern.rows[0][0] = .init(note: 49, instrument: 1, volumeColumn: 0, effectType: 0x0F, effectParam: 3)
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 8), baseSampleRate: 8363,
                                        loopStart: 0, loopLength: 8, loopType: 1)
        let fixture = BlankTrackerDocument(title: "VTX live effect entry", songLength: 1, currentPosition: 0,
            restartPosition: 0, currentPatternIndex: 0, tempo: 125, speed: 3, orderTable: [0], selection: .default,
            instrumentPalette: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: makeNoteSampleMap())],
            patterns: [pattern])
        app.delegate.installEditableCopyForTesting(fixture)
        app.controls.editModeButton.performClick(nil)
        try app.send(ApplicationMenuBuilder.Actions.playCurrentPattern)
        try app.focusTracker()
        let epoch = app.engine.timingTransportEpoch
        let revision = app.delegate.contentRevisionForTesting
        let oldPCM = Array(app.output.renderForTesting(frameCount: 512).suffix(128))
        XCTAssertTrue(oldPCM.allSatisfy { $0 > 0 })

        for _ in 0..<3 { try app.key(124) }
        try app.windowKey(3, "f")
        try app.windowKey(19, "2")
        let followed = 3 * 960 + 256
        app.renderThrough(followed, from: 512)
        app.engine.advanceOneTick()
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 1, channel: 0, field: .effectParam))
        XCTAssertNil(app.text.pendingFieldEntry)
        try app.key(115)
        try app.windowKey(29, "0")
        try app.windowKey(20, "3")
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 1, channel: 0, field: .effectParam))
        XCTAssertEqual(try app.document(), fixture)
        XCTAssertFalse(app.engine.hasPendingEditablePatternLoopRefreshForTesting)

        try app.key(115)
        try app.key(123)
        try app.windowKey(8, "c")
        try app.windowKey(19, "2")
        try app.windowKey(29, "0")
        pattern.rows[0][0] = .init(note: 49, instrument: 1, volumeColumn: 0, effectType: 0x0C, effectParam: 0x20)
        XCTAssertEqual(try app.document().pattern, pattern)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 1, channel: 0, field: .effectType))
        XCTAssertTrue(app.text.string.contains("C20"))
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + 2)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))

        try await app.waitUntil {
            if case .published(2, _) = app.engine.userLoopRefreshStatusForTesting { return true }
            return false
        }
        guard case let .published(2, frame) = app.engine.userLoopRefreshStatusForTesting else {
            return XCTFail("The completed effect did not publish")
        }
        XCTAssertEqual(frame, 8 * 3 * 960)
        XCTAssertEqual(app.engine.song?.pattern(for: 0)?.rows[0].cells[0].effectType, 0x0F)
        app.renderThrough(Int(frame), from: followed)
        let editedPCM = app.output.renderForTesting(frameCount: 512)
        XCTAssertEqual(Array(editedPCM.suffix(128)), oldPCM.map { $0 * 0.5 })
        XCTAssertEqual(app.output.runtimeUserLoopPosition()?.nativeFrame, frame + 512)
        XCTAssertNil(app.output.consumeRuntimeUserLoopFailure())
        app.engine.advanceOneTick()
        XCTAssertEqual(app.delegate.trackerCursorForTesting, .init(row: 0, channel: 0, field: .effectType))
        XCTAssertEqual(app.engine.timingTransportEpoch, epoch)
        XCTAssertEqual(app.engine.song?.pattern(for: 0)?.rows[0].cells[0].effectParam, 0x20)
        app.controls.stopButton.performClick(nil)
        try app.checkHistory(undo: "Enter Effect Parameter")
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        XCTAssertEqual(try app.document().pattern.rows[0][0].effectParam, 3)
        try app.checkHistory(undo: "Enter Effect Command")
    }

    func testStoppedTimingFieldsCommitOnlyDeliberateValidEdits() throws {
        let app = try AppEditHarness()
        defer { app.close() }
        let speed = app.controls.speedField, bpm = app.controls.tempoField
        app.checkTiming(6, 125, editable: true)
        let editor = try app.editTiming(speed, "1")
        app.controls.editModeButton.performClick(nil)
        XCTAssertEqual(editor.string, "1", "A panel refresh must preserve the in-progress field editor")
        XCTAssertEqual(app.delegate.contentRevisionForTesting, 0)
        try app.endTiming(editor)
        try app.commitTiming(bpm, "32")
        app.checkTiming(1, 32, editable: true)
        XCTAssertEqual(try app.document().initialTiming, .init(speed: 1, bpm: 32))
        XCTAssertEqual(app.delegate.contentRevisionForTesting, 2)
        try app.checkHistory(undo: "Change BPM")
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        app.checkTiming(1, 125, editable: true)
        let revision = app.delegate.contentRevisionForTesting
        for invalid in ["", "0", "32", "2.5", "z"] {
            try app.commitTiming(speed, invalid)
            app.checkTiming(1, 125, editable: true)
        }
        for invalid in ["31", "256", "125"] {
            try app.commitTiming(bpm, invalid)
            app.checkTiming(1, 125, editable: true)
        }
        try app.endTiming(app.editTiming(speed, "6"), cancel: true)
        app.checkTiming(1, 125, editable: true)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        XCTAssertEqual(try app.document().pattern, BlankTrackerDocument.makeDefault().pattern)
        try app.checkHistory(undo: "Change Speed", redo: "Change BPM")
        try app.send(ApplicationMenuBuilder.Actions.redoDocumentEdit)
        app.checkTiming(1, 32, editable: true)
        _ = try app.editTiming(speed, "8")
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        XCTAssertNil(speed.currentEditor())
        app.checkTiming(1, 125, editable: true)
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        app.checkTiming(6, 125, editable: true)

        var wide = BlankTrackerDocument.makeDefault()
        XCTAssertTrue(wide.changeInitialTiming(.init(speed: 65_535, bpm: 256)))
        _ = try app.editTiming(speed, "7")
        app.delegate.installEditableCopyForTesting(wide)
        app.checkTiming(65_535, 256, editable: true)
        XCTAssertNil(speed.currentEditor())
        XCTAssertEqual(try app.document(), wide)
        try app.commitTiming(bpm, "150")
        app.checkTiming(65_535, 150, editable: true)
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        XCTAssertEqual(try app.document(), wide)
        app.checkTiming(65_535, 256, editable: true)
    }

    func testTimingFieldsFollowRenderedFxxAndHeldRowsInLinearAndAmiga() async throws {
        func row(_ note: UInt8, _ effects: [(UInt8, UInt8)]) -> [XMPatternEventCell] {
            effects.enumerated().map { index, effect in
                .init(note: index == 0 ? note : 0, instrument: index == 0 ? 1 : 0,
                      volumeColumn: 0, effectType: effect.0, effectParam: effect.1)
            }
        }
        let positive = makePlaybackSample(pcm: Array(repeating: 0.25, count: 8), baseSampleRate: 8363,
            loopStart: 0, loopLength: 8, loopType: 1, sourceBitDepthBits: 16,
            sourceIsSignedPCM: true, sourceIsDeltaEncoded: true)
        let negative = makePlaybackSample(sampleIndex: 1, pcm: Array(repeating: -0.5, count: 8), baseSampleRate: 8363,
            loopStart: 0, loopLength: 8, loopType: 1, sourceBitDepthBits: 16,
            sourceIsSignedPCM: true, sourceIsDeltaEncoded: true)
        let fixture = BlankTrackerDocument(title: "VTX timing", songLength: 2, currentPosition: 0, restartPosition: 0,
            currentPatternIndex: 0, tempo: 125, speed: 6, orderTable: [0, 0], selection: .default,
            instrumentPalette: [1: .init(index: 1, samples: [positive, negative], noteSampleMap: makeNoteSampleMap(overrides: [51: 1]))],
            patterns: [.init(index: 0, rowCount: 6, channels: 4, rows: [
                row(49, [(15, 3)]), row(51, [(15, 150)]), row(49, [(15, 32), (15, 0), (14, 0xE1)]),
                row(51, [(15, 5), (15, 100), (15, 2), (15, 150)]),
                row(49, [(15, 150), (15, 2), (15, 100), (15, 5)]), row(51, [(15, 0)])
            ].map { $0 + Array(repeating: .empty, count: 4 - $0.count) })])
        for rate in [44_100.0, 48_000.0] {
            let app = try AppEditHarness(sampleRate: rate)
            defer { app.close() }
            let amiga = rate == 44_100
            if amiga {
                var xm = try EditableXMWriter().data(from: fixture)
                xm[74] = 0 // Standard XM flags, clearing Linear while keeping the same authored cells and samples.
                app.delegate.loadModuleForTesting(from: try writeTimingFixture(xm))
                XCTAssertEqual(app.engine.song?.usesLinearFrequencyTable, false)
            } else {
                app.delegate.installEditableCopyForTesting(fixture)
            }
            let revision = app.delegate.contentRevisionForTesting
            app.checkTiming(6, 125, editable: !amiga)
            app.controls.playButton.performClick(nil)
            try await app.waitUntil { app.engine.state.isPlaying }
            app.checkTiming(6, 125, editable: false)
            // Independent cumulative frame boundaries from ticks × 2.5 × rate / BPM.
            let frames = amiga ? [0, 2646, 4851, 25523, 26993, 32505, 38018] : [0, 2880, 5280, 27780, 29380, 35380, 41380]
            let expected = [(3, 125, 3), (3, 150, 3), (3, 32, 6), (2, 150, 2), (5, 100, 5), (5, 100, 5), (3, 100, 3)]
            var rendered = 0
            for (index, frame) in frames.enumerated() {
                let (speed, bpm, ticks) = expected[index]
                rendered += app.renderThrough(frame + 512, from: rendered)
                let head = try XCTUnwrap(app.output.runtimePlaybackHead())
                XCTAssertEqual(head.runtimeFrame, UInt64(frame + 512))
                XCTAssertEqual(head.follow.position, .init(orderIndex: index / 6, patternIndex: 0, rowIndex: index % 6))
                XCTAssertEqual(head.timing, .init(speed: speed, bpm: bpm))
                XCTAssertEqual(head.actualTickCount, ticks)
                app.engine.advanceOneTick()
                app.checkTiming(speed, bpm, editable: false)
                let pcm = app.output.renderForTesting(frameCount: 32)
                XCTAssertTrue(pcm.allSatisfy { index.isMultiple(of: 2) ? $0 > 0 : $0 < 0 },
                              "\(rate) Hz, visit \(index), PCM range \(pcm.min() ?? 0)...\(pcm.max() ?? 0)")
                rendered += 32
            }
            let songEnd = amiga ? 76_697 : 83_480
            let tail = RuntimeCMixerSongEndTailPolicy.resolve(environment: [:]).tailFrames(sampleRate: rate)
            _ = app.renderThrough(songEnd + tail + 512, from: rendered)
            app.engine.advanceOneTick()
            if app.engine.state.isPlaying { app.engine.finishRuntimeCMixerSongEndTailForTesting() }
            XCTAssertEqual(app.engine.state.mode, .stopped)
            app.checkTiming(6, 125, editable: !amiga)
            XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
            XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))

            app.controls.playButton.performClick(nil)
            try await app.waitUntil { app.engine.state.isPlaying }
            _ = app.output.renderForTesting(frameCount: 512)
            let replay = try XCTUnwrap(app.output.runtimePlaybackHead())
            // Loaded normal Play keeps the stopped cursor row. Editable Play starts the selected order at row zero.
            XCTAssertEqual(replay.follow.position, .init(orderIndex: 1, patternIndex: 0, rowIndex: amiga ? 5 : 0))
            XCTAssertEqual(replay.timing, .init(speed: amiga ? 6 : 3, bpm: 125))
            app.engine.advanceOneTick()
            app.checkTiming(amiga ? 6 : 3, 125, editable: false)
            app.controls.stopButton.performClick(nil)
            app.checkTiming(6, 125, editable: !amiga)

            if !amiga {
                try app.send(ApplicationMenuBuilder.Actions.playCurrentPattern)
                _ = app.renderThrough(41_381, from: 0)
                let head = try XCTUnwrap(app.output.runtimePlaybackHead())
                XCTAssertEqual(head.follow.position.rowIndex, 0)
                app.engine.advanceOneTick()
                app.checkTiming(3, 100, editable: false)
                app.controls.stopButton.performClick(nil)
                app.checkTiming(6, 125, editable: true)
            }
        }
    }

    func testTimingEditUndoRedoReplansPlaybackAndSongTimeAndRoundTripsXM() async throws {
        let app = try AppEditHarness()
        defer { app.close() }
        func playCheckingRowOne(at frame: Int, speed: Int, bpm: Int) async throws {
            app.controls.playButton.performClick(nil)
            try await app.waitUntil { app.engine.state.isPlaying }
            _ = app.renderThrough(frame - 1, from: 0)
            XCTAssertEqual(app.output.runtimePlaybackHead()?.follow.position.rowIndex, 0)
            _ = app.output.renderForTesting(frameCount: 1)
            app.engine.advanceOneTick()
            XCTAssertEqual(app.output.runtimePlaybackHead()?.follow.position.rowIndex, 1)
            app.checkTiming(speed, bpm, editable: false)
            app.controls.stopButton.performClick(nil)
        }
        try await app.waitUntil { app.controls.songTimeField.stringValue == "00:08" }
        try await playCheckingRowOne(at: 5760, speed: 6, bpm: 125)
        try app.commitTiming(app.controls.speedField, "3")
        try app.commitTiming(app.controls.tempoField, "150")
        try await app.waitUntil { app.controls.songTimeField.stringValue == "00:03" }
        try await playCheckingRowOne(at: 2400, speed: 3, bpm: 150)
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        try await app.waitUntil { app.controls.songTimeField.stringValue == "00:04" }
        try await playCheckingRowOne(at: 2880, speed: 3, bpm: 125)
        try app.send(ApplicationMenuBuilder.Actions.redoDocumentEdit)
        try await app.waitUntil { app.controls.songTimeField.stringValue == "00:03" }
        try await playCheckingRowOne(at: 2400, speed: 3, bpm: 150)

        app.engine.play(from: nil) // Admit the reusable full plan through the existing engine entry.
        let builds = app.output.sampleTimePositionResolverBuildCountForTesting
        XCTAssertGreaterThan(builds, 0)
        app.engine.stop()
        try app.commitTiming(app.controls.speedField, "3")
        try await playCheckingRowOne(at: 2400, speed: 3, bpm: 150)
        XCTAssertEqual(app.output.sampleTimePositionResolverBuildCountForTesting, builds)

        let url = try writeTimingFixture(EditableXMWriter().data(from: app.document()))
        app.delegate.loadModuleForTesting(from: url)
        XCTAssertNil(app.delegate.editableDocumentForTesting)
        XCTAssertEqual(app.engine.song?.initialTiming, .init(speed: 3, bpm: 150))
        app.checkTiming(3, 150, editable: false)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
    }

    private func writeTimingFixture(_ data: Data) throws -> URL {
        let directory = URL(fileURLWithPath: "/private/tmp/vtx-b12-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("timing.xm")
        try data.write(to: file, options: .atomic)
        return file
    }

    func testEditableLoopCommitsAndPlaysLatestPassThenUndoRedoReplaysExactPCM() throws {
        let queue = DispatchQueue(label: "public.edit.undo.loop")
        let app = try AppEditHarness(queue: queue)
        defer { app.close() }
        // The selected editor sample will be S02. C-4 must still trigger S01.
        let positive = makePlaybackSample(pcm: Array(repeating: 0.25, count: 8), baseSampleRate: 8363,
                                          loopStart: 0, loopLength: 8, loopType: 1, sourceBitDepthBits: 16,
                                          sourceIsSignedPCM: true, sourceIsDeltaEncoded: true)
        let negative = makePlaybackSample(sampleIndex: 1, pcm: Array(repeating: -0.5, count: 8),
                                          baseSampleRate: 8363, loopStart: 0, loopLength: 8, loopType: 1,
                                          sourceBitDepthBits: 16, sourceIsSignedPCM: true, sourceIsDeltaEncoded: true)
        let fixture = BlankTrackerDocument(
            title: BlankTrackerDocument.defaultTitle, songLength: 1, currentPosition: 0, restartPosition: 0,
            currentPatternIndex: 0, tempo: 125, speed: 3, orderTable: [0],
            selection: TrackerEditorSelection(selectedInstrument: 1, selectedSample: 2),
            instrumentPalette: [1: PlaybackInstrument(index: 1, samples: [positive, negative],
                                                       noteSampleMap: makeNoteSampleMap(overrides: [51: 1]))],
            patterns: [BlankTrackerDocument.makeEmptyPattern(index: 0, rowCount: 8, channels: 1)]
        )
        app.delegate.installEditableCopyForTesting(fixture)
        app.controls.editModeButton.performClick(nil)
        try app.key(6, "z")
        try app.key(6, "z")
        try app.checkHistory(undo: "Enter Note")
        try app.send(ApplicationMenuBuilder.Actions.playCurrentPattern)
        XCTAssertTrue(app.engine.state.isPlaying)
        app.checkTiming(3, 125, editable: false)
        XCTAssertTrue(app.output.renderForTesting(frameCount: 256).suffix(128).allSatisfy { $0 > 0 })
        let epoch = app.engine.timingTransportEpoch
        let revision = app.delegate.contentRevisionForTesting
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        queue.async { entered.signal(); release.wait() }
        var waiting = true
        defer { if waiting { release.signal() } }
        XCTAssertEqual(entered.wait(timeout: .now() + 2), .success)
        try app.key(115)
        try app.key(7, "x")
        try app.key(51)
        try app.key(50, String(UnicodeScalar(96)))
        XCTAssertEqual(try app.document().pattern.rows.prefix(3).map { $0[0].note }, [51, 0, 97])
        XCTAssertEqual(try app.document().pattern.rows[0][0].instrument, 1)
        XCTAssertEqual(try app.document().selection.selectedSample, 2)
        try app.key(115)
        try app.key(7, "x")
        try app.key(7, "x", repeatKey: true)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + 3)
        XCTAssertEqual(app.engine.timingTransportEpoch, epoch)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.redoDocumentEdit))
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit, validate: false)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision + 3)
        release.signal()
        waiting = false

        let deadline = Date(timeIntervalSinceNow: 3)
        var boundary: UInt64?
        while Date() < deadline {
            if case let .published(serial, frame) = app.engine.userLoopRefreshStatusForTesting {
                XCTAssertEqual(serial, 3)
                boundary = frame
                break
            }
            Thread.sleep(forTimeInterval: 0.001)
        }
        let nextPass = try XCTUnwrap(boundary)
        XCTAssertEqual(nextPass, 8 * 3 * 960)
        let stillPlayingOldPass = app.output.renderForTesting(frameCount: 512)
        XCTAssertTrue(stillPlayingOldPass.allSatisfy { $0 > 0 })
        var rendered: UInt64 = 768
        while rendered < nextPass {
            let count = min(512, Int(nextPass - rendered))
            _ = app.output.renderForTesting(frameCount: count)
            rendered += UInt64(count)
        }
        let newPass = app.output.renderForTesting(frameCount: 256)
        XCTAssertTrue(newPass.suffix(128).allSatisfy { $0 < 0 })
        XCTAssertEqual(app.output.runtimeUserLoopPosition()?.nativeFrame, nextPass + 256)
        XCTAssertNil(app.output.consumeRuntimeUserLoopFailure())
        app.engine.advanceOneTick()
        XCTAssertEqual(app.engine.timingTransportEpoch, epoch)
        let admitted = try XCTUnwrap(app.engine.song)
        let cell = try XCTUnwrap(admitted.patternsByIndex[0]?.rows[0].cells[0])
        XCTAssertEqual(admitted.resolveSample(instrumentIndex: Int(cell.instrument), note: cell.note)?.sampleIndex, 1)

        app.controls.stopButton.performClick(nil)
        for label in ["Enter Key-Off", "Clear Field", "Enter Note"] {
            try app.checkHistory(undo: label)
            try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit)
        }
        try app.checkHistory(undo: "Enter Note")
        try app.send(ApplicationMenuBuilder.Actions.playCurrentPattern)
        XCTAssertTrue(app.output.renderForTesting(frameCount: 256).suffix(128).allSatisfy { $0 > 0 })
        app.controls.stopButton.performClick(nil)
        for label in ["Enter Note", "Clear Field", "Enter Key-Off"] {
            try app.checkHistory(redo: label)
            try app.send(ApplicationMenuBuilder.Actions.redoDocumentEdit)
        }
        try app.send(ApplicationMenuBuilder.Actions.playCurrentPattern)
        XCTAssertTrue(app.output.renderForTesting(frameCount: 256).suffix(128).allSatisfy { $0 < 0 })
        app.controls.stopButton.performClick(nil)

        let exported = try app.document()
        let directory = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent("vtx-edit-undo-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("authored-loop.xm")
        try EditableXMWriter().data(from: exported).write(to: url, options: .atomic)
        app.delegate.loadModuleForTesting(from: url)
        XCTAssertNil(app.delegate.editableDocumentForTesting)
        let reopened = try XCTUnwrap(app.engine.song)
        XCTAssertEqual(reopened.instrumentsByIndex[1]?.noteSampleMap, exported.instrumentPalette[1]?.noteSampleMap)
        XCTAssertEqual(reopened.patternsByIndex[0]?.rows.prefix(3).map { $0.cells[0].note }, [51, 0, 97])
        let plan = RuntimeCMixerAdapterEventPlan.make(song: reopened, sampleRate: 48_000)
        XCTAssertEqual(plan.events.compactMap { event -> Int? in
            guard case let .noteTrigger(_, _, mapping) = event.action else { return nil }
            return mapping.sampleIndex
        }, [1])
        let reopenedRevision = app.delegate.contentRevisionForTesting
        app.controls.editModeButton.performClick(nil)
        XCTAssertEqual(app.controls.editModeButton.state, .on)
        try app.key(115)
        try app.key(6, "z")
        try app.key(51)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, reopenedRevision)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        try app.send(ApplicationMenuBuilder.Actions.makeEditableCopy)
        let copy = try app.document()
        XCTAssertEqual(copy.patterns, exported.patterns)
        XCTAssertEqual(copy.orderTable.prefix(copy.songLength), exported.orderTable.prefix(exported.songLength))
        XCTAssertEqual(copy.instrumentPalette[1]?.noteSampleMap, exported.instrumentPalette[1]?.noteSampleMap)
        XCTAssertEqual(copy.instrumentPalette[1]?.samples.map(\.pcm), exported.instrumentPalette[1]?.samples.map(\.pcm))
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))

        // Reenter through a document replacement during audition of the original key gesture.
        app.audition.onPreview = { app.delegate.installEditableCopyForTesting(copy) }
        try app.key(115)
        try app.key(6, "z")
        XCTAssertTrue(app.audition.didReplace)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, reopenedRevision)
        XCTAssertTrue(try app.document().hasSameContent(as: copy))
    }

    func testPendingAndOrdinaryPlayRefuseEditsAndCancelledReplacementKeepsHistory() async throws {
        let queue = DispatchQueue(label: "public.edit.undo.pending")
        let app = try AppEditHarness(queue: queue)
        defer { app.close() }
        var fixture = BlankTrackerDocument.makeDefault()
        fixture.pattern = BlankTrackerDocument.makeEmptyPattern(index: 0, rowCount: 4, channels: 1)
        XCTAssertTrue(fixture.generateSineInSelectedEmptySample())
        app.delegate.installEditableCopyForTesting(fixture)
        app.controls.editModeButton.performClick(nil)
        try app.key(6, "z")
        try app.send(ApplicationMenuBuilder.Actions.showSongOrderEditor)
        let revision = app.delegate.contentRevisionForTesting
        let resume = DispatchSemaphore(value: 0)
        queue.async { resume.wait() }
        var waiting = true
        defer { if waiting { resume.signal() } }
        _ = try app.editTiming(app.controls.speedField, "31")
        app.controls.playButton.performClick(nil)
        XCTAssertTrue(app.engine.isPreparingPlayback)
        app.checkTiming(6, 125, editable: false)
        XCTAssertNil(app.controls.speedField.currentEditor())
        app.controls.stopButton.performClick(nil)
        app.checkTiming(6, 125, editable: true)
        app.controls.playButton.performClick(nil)
        XCTAssertTrue(app.engine.isPreparingPlayback)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        let pendingCursor = app.delegate.trackerCursorForTesting
        try app.key(7, "x")
        try app.send(ApplicationMenuBuilder.Actions.clearCurrentPattern, validate: false)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        XCTAssertEqual(app.delegate.trackerCursorForTesting, pendingCursor)

        let ready = expectation(description: "The ordinary Play request finishes preparing")
        let refreshControls = app.engine.playbackPreparationDidChange
        app.engine.playbackPreparationDidChange = { [weak engine = app.engine] in
            refreshControls?()
            guard let engine, !engine.isPreparingPlayback else { return }
            engine.playbackPreparationDidChange = refreshControls
            ready.fulfill()
        }
        resume.signal()
        waiting = false
        await fulfillment(of: [ready], timeout: 5)
        XCTAssertTrue(app.engine.state.isPlaying)
        app.checkTiming(6, 125, editable: false)
        try app.key(7, "x")
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit, validate: false)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        app.controls.stopButton.performClick(nil)
        app.checkTiming(6, 125, editable: true)

        let original = try app.document()
        _ = try app.editTiming(app.controls.tempoField, "150")
        try app.send(ApplicationMenuBuilder.Actions.newTrackerDocument)
        app.checkTiming(6, 125, editable: false)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        try app.send(ApplicationMenuBuilder.Actions.undoDocumentEdit, validate: false)
        try await app.dismissSheet("Cancel")
        XCTAssertEqual(try app.document(), original)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        try app.checkHistory(undo: "Enter Note")

        let missing = URL(fileURLWithPath: "/private/tmp/vtx-undo-missing-\(UUID().uuidString).xm")
        app.delegate.loadModuleForTesting(from: missing)
        try await app.dismissSheet("OK")
        try await app.waitUntil { app.controls.speedField.isEditable }
        XCTAssertEqual(try app.document(), original)
        try app.checkHistory(undo: "Enter Note")

        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        _ = try app.editTiming(app.controls.speedField, "1")
        app.delegate.loadModuleForTesting(from: repository.appendingPathComponent("tests/fixtures/minimal.mod"))
        app.checkTiming(6, 125, editable: false)
        XCTAssertNil(app.delegate.editableDocumentForTesting)
        app.controls.editModeButton.performClick(nil)
        XCTAssertEqual(app.controls.editModeButton.state, .on)
        try app.key(6, "z")
        try app.key(51)
        XCTAssertEqual(app.delegate.contentRevisionForTesting, revision)
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.makeEditableCopy))
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.undoDocumentEdit))
        try app.send(ApplicationMenuBuilder.Actions.newTrackerDocument)
        XCTAssertEqual(try app.document(), .makeDefault())
        XCTAssertFalse(try app.enabled(ApplicationMenuBuilder.Actions.redoDocumentEdit))
    }
}

@MainActor
private final class AppEditHarness {
    let window: TrackerWindowController
    let delegate: AppDelegate
    let engine: PlaybackEngine
    let output: RuntimeCMixerAudioEngine
    let audition = AppEditAuditionSink()
    var controls: ControlPanelView { window.controlPanelView }
    var text: PatternTextView { window.trackerEditorView.metadataTextView }
    private let previousMenu: NSMenu?

    init(queue: DispatchQueue = DispatchQueue(label: "public.edit.undo"), sampleRate: Double = 48_000) throws {
        let app = NSApplication.shared
        previousMenu = app.mainMenu
        output = RuntimeCMixerAudioEngine(sampleRate: sampleRate, channelCount: 1, startsOutputHostOnDemand: false)
        engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: DispatchQueueRuntimeAdapterPlanPrewarmScheduler(workerQueue: queue))
        delegate = AppDelegate(playbackEngine: engine, playbackTimingRecorder: PlaybackTimingTraceRecorder(isEnabled: false),
                               auditionSink: audition)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        window = try XCTUnwrap(delegate.trackerWindowForTesting)
    }

    func close() {
        engine.stop()
        engine.load(song: nil)
        delegate.songOrderEditorForTesting?.close()
        window.close()
        NSApp.mainMenu = previousMenu
    }

    func document() throws -> BlankTrackerDocument { try XCTUnwrap(delegate.editableDocumentForTesting) }

    func checkTiming(_ speed: Int, _ bpm: Int, editable: Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(controls.speedField.stringValue, String(format: "%02ld", speed), file: file, line: line)
        XCTAssertEqual(controls.tempoField.stringValue, String(bpm), file: file, line: line)
        XCTAssertEqual(controls.speedField.isEditable, editable, file: file, line: line)
        XCTAssertEqual(controls.tempoField.isEditable, editable, file: file, line: line)
    }

    func editTiming(_ field: NSTextField, _ value: String, line: UInt = #line) throws -> NSTextView {
        window.window?.makeKeyAndOrderFront(nil)
        field.selectText(nil)
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView, "Editable field for \(value)", line: line)
        editor.insertText(value, replacementRange: editor.selectedRange())
        return editor
    }

    func endTiming(_ editor: NSTextView, cancel: Bool = false) throws {
        let key = cancel ? "\u{1b}" : "\r"
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.window?.windowNumber ?? 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: cancel ? 53 : 36))
        editor.keyDown(with: event)
    }

    func commitTiming(_ field: NSTextField, _ value: String) throws {
        try endTiming(editTiming(field, value))
    }

    func waitUntil(_ predicate: () -> Bool) async throws {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !predicate(), Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(predicate())
    }

    @discardableResult
    func renderThrough(_ target: Int, from start: Int) -> Int {
        var frame = start
        while frame < target {
            let count = min(1024, target - frame)
            _ = output.renderForTesting(frameCount: count)
            frame += count
        }
        return frame - start
    }

    func key(_ code: UInt16, _ characters: String = "", repeatKey: Bool = false, type: NSEvent.EventType = .keyDown) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.window?.windowNumber ?? 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: repeatKey, keyCode: code))
        if type == .keyDown { text.keyDown(with: event) } else { text.keyUp(with: event) }
    }

    func focusTracker() throws {
        let host = try XCTUnwrap(window.window)
        host.makeKeyAndOrderFront(nil)
        XCTAssertTrue(host.makeFirstResponder(text))
        XCTAssertTrue(host.firstResponder === text)
    }

    /// Exercise AppKit key equivalents before dispatching an unhandled event to the focused window.
    @discardableResult
    func windowKey(_ code: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = [],
                   repeatKey: Bool = false, type: NSEvent.EventType = .keyDown) throws -> Bool {
        let host = try XCTUnwrap(window.window)
        XCTAssertTrue(host.firstResponder === text)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers,
            timestamp: 0, windowNumber: host.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: repeatKey, keyCode: code))
        if type == .keyDown, NSApp.mainMenu?.performKeyEquivalent(with: event) == true {
            return true
        }
        host.sendEvent(event)
        return false
    }

    func views(in root: NSView?) -> [NSView] {
        guard let root else { return [] }
        return [root] + root.subviews.flatMap { views(in: $0) }
    }

    func dismissSheet(_ title: String) async throws {
        let sheet = try XCTUnwrap(window.window?.attachedSheet)
        let button = try XCTUnwrap(views(in: sheet.contentView).compactMap { $0 as? NSButton }
            .first { $0.title == title })
        button.performClick(nil)
        let deadline = Date(timeIntervalSinceNow: 2)
        while window.window?.attachedSheet === sheet, Date() < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertNil(window.window?.attachedSheet)
    }

    func orderButton(_ selector: String, titled title: String? = nil) throws -> NSButton {
        let controller = try XCTUnwrap(delegate.songOrderEditorForTesting)
        return try XCTUnwrap(views(in: controller.window?.contentView).compactMap { $0 as? NSButton }
            .first { button in
                button.action == NSSelectorFromString(selector) || (title != nil && button.title == title)
            })
    }

    func clickPattern(_ index: Int, count: Int) throws {
        let controller = try XCTUnwrap(delegate.songOrderEditorForTesting)
        let identifier = SongOrderEditorViewIdentifier.patternCellPrefix + String(format: "%03d", index)
        let cell = try XCTUnwrap(views(in: controller.window?.contentView)
            .first { $0.identifier?.rawValue == identifier } as? SongOrderEditorPatternCellView)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: cell.window?.windowNumber ?? 0,
            context: nil, eventNumber: 1, clickCount: count, pressure: 1))
        cell.mouseDown(with: event)
    }

    private func item(_ action: Selector) throws -> NSMenuItem {
        let items = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] } ?? []
        return try XCTUnwrap(items.first { $0.action == action })
    }

    func enabled(_ action: Selector) throws -> Bool {
        let item = try item(action)
        item.menu?.update()
        XCTAssertEqual(item.isEnabled, delegate.validateMenuItem(item))
        return item.isEnabled
    }

    func send(_ action: Selector, validate: Bool = true) throws {
        let item = try item(action)
        if validate { XCTAssertTrue(try enabled(action), NSStringFromSelector(action)) }
        XCTAssertTrue(NSApp.sendAction(action, to: item.target, from: item))
    }

    func checkHistory(undo: String? = nil, redo: String? = nil) throws {
        if let undo {
            let action = ApplicationMenuBuilder.Actions.undoDocumentEdit
            XCTAssertTrue(try enabled(action))
            XCTAssertEqual(try item(action).title, "Undo \(undo)")
        }
        if let redo {
            let action = ApplicationMenuBuilder.Actions.redoDocumentEdit
            XCTAssertTrue(try enabled(action))
            XCTAssertEqual(try item(action).title, "Redo \(redo)")
        }
    }
}

private final class AppEditAuditionSink: EditorNoteAuditionPreviewSink {
    var onPreview: (() -> Void)?
    var acceptsPreview = false
    private(set) var didReplace = false
    private(set) var previewCount = 0
    private(set) var releaseCount = 0
    private(set) var cancelCount = 0

    func preview(_ event: EditorNoteAuditionPreviewEvent) -> Bool {
        previewCount += 1
        guard let onPreview else { return acceptsPreview }
        self.onPreview = nil
        onPreview()
        didReplace = true
        return true
    }

    func releasePreview() { releaseCount += 1 }
    func cancelPreview() { cancelCount += 1 }
}
#endif
