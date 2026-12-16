import AppKit
import AudioToolbox
import XCTest

extension PlaybackEngineTests {
    func testPreparationOwnerCoalescesToLatestWhileWorkerPaused() throws {
        let probe = PreparationOwnerTestProbe(), gate = PreparationOwnerTestGate()
        let notifications = PreparationOwnerTestNotifications()
        let owner = makePreparationOwnerForTesting(probe: probe, constructionGate: gate,
            notifications: notifications)
        defer { finishPreparationOwnerTest(owner, probe: probe, gates: [gate]) }
        let keyA = try XCTUnwrap(makePreparationOwnerTestKey())
        let attemptA = try XCTUnwrap(owner.offer(keyA))
        XCTAssertTrue(gate.waitUntilEntered())
        var latest = attemptA
        // More supersessions than the illustrative B/C/D sequence prove there is no pending list.
        for revision in 2...64 {
            latest = try XCTUnwrap(owner.offer(try XCTUnwrap(makePreparationOwnerTestKey(revision: UInt64(revision)))))
            XCTAssertEqual(owner.snapshot.activeCount, 1)
            XCTAssertEqual(owner.snapshot.pendingCount, 1)
            XCTAssertEqual(owner.snapshot.pendingAttempt, latest)
            XCTAssertEqual(probe.snapshot.liveProducts, 1)
            XCTAssertEqual(probe.snapshot.liveSources, 1)
        }
        XCTAssertEqual(owner.snapshot.phase, .draining)
        XCTAssertNil(owner.claim(attemptA, key: keyA))
        gate.release()
        XCTAssertEqual(owner.wait(for: attemptA), .retired)
        XCTAssertEqual(owner.wait(for: latest), .ready)
        // Ready state is claimable before the worker's temporary alias unwinds; this receipt
        // establishes that unwind before the test measures the claimed product's final release.
        XCTAssertTrue(notifications.wait(for: latest, kind: .ready))
        let finalKey = try XCTUnwrap(makePreparationOwnerTestKey(revision: 64))
        var product = try XCTUnwrap(owner.claim(latest, key: finalKey)) as PreparationOwnerTestProduct?
        XCTAssertEqual(product?.source.revision, 64)
        XCTAssertNil(owner.claim(latest, key: finalKey))
        XCTAssertEqual(probe.snapshot.events.filter { $0.kind == "started" }.map(\.revision), [1, 64])
        XCTAssertEqual(probe.snapshot.maximumConstructing, 1)
        XCTAssertEqual(owner.snapshot.activeCount, 0)
        XCTAssertEqual(owner.snapshot.pendingCount, 0)
        product = nil
        XCTAssertEqual(probe.snapshot.liveProducts, 0)
        XCTAssertEqual(probe.snapshot.liveSources, 0)
        XCTAssertEqual(probe.snapshot.watchdogFailures, 0)
    }

    func testPreparationOwnerStopPreventsLateClaim() throws {
        for cancelBeforeReturn in [true, false] {
            let probe = PreparationOwnerTestProbe(), gate = PreparationOwnerTestGate()
            let notifications = PreparationOwnerTestNotifications()
            let owner = makePreparationOwnerForTesting(probe: probe, constructionGate: gate,
                notifications: notifications)
            defer { finishPreparationOwnerTest(owner, probe: probe, gates: [gate]) }
            let key = try XCTUnwrap(makePreparationOwnerTestKey())
            let attempt = try XCTUnwrap(owner.offer(key))
            XCTAssertTrue(gate.waitUntilEntered())
            if !cancelBeforeReturn {
                gate.release()
                XCTAssertEqual(owner.wait(for: attempt), .ready)
            }
            owner.stop()
            XCTAssertNil(owner.claim(attempt, key: key))
            if cancelBeforeReturn {
                XCTAssertEqual(owner.snapshot.phase, .draining)
                XCTAssertEqual(probe.snapshot.liveProducts, 1)
                gate.release()
            }
            XCTAssertEqual(owner.wait(for: attempt), .retired)
            XCTAssertTrue(notifications.wait(for: attempt, kind: .retired))
            XCTAssertEqual(probe.snapshot.liveProducts, 0)
            XCTAssertEqual(probe.snapshot.liveSources, 0)
            let released = probe.snapshot.events.filter { $0.kind.hasSuffix("released") }
            XCTAssertEqual(released.count, 2)
            XCTAssertTrue(released.allSatisfy { $0.onWorker && !$0.onMainThread })
            XCTAssertEqual(probe.snapshot.watchdogFailures, 0)
        }
    }

    func testPreparationOwnerSameKeyNewAttemptRejectsOldCompletion() throws {
        let probe = PreparationOwnerTestProbe(), gate = PreparationOwnerTestGate()
        let owner = makePreparationOwnerForTesting(probe: probe, constructionGate: gate)
        defer { finishPreparationOwnerTest(owner, probe: probe, gates: [gate]) }
        let key = try XCTUnwrap(makePreparationOwnerTestKey())
        let old = try XCTUnwrap(owner.offer(key))
        XCTAssertTrue(gate.waitUntilEntered())
        owner.stop()
        let restarted = try XCTUnwrap(owner.offer(key))
        XCTAssertNotEqual(old, restarted)
        XCTAssertNil(owner.observe(old, key: key))
        XCTAssertNil(owner.claim(old, key: key))
        gate.release()
        XCTAssertEqual(owner.wait(for: old), .retired)
        XCTAssertEqual(owner.wait(for: restarted), .ready)
        XCTAssertNotNil(owner.claim(restarted, key: key))
        XCTAssertNil(owner.claim(old, key: key))
        XCTAssertEqual(probe.snapshot.maximumConstructing, 1)
        XCTAssertEqual(probe.snapshot.events.filter { $0.kind == "started" }.count, 2)
        XCTAssertEqual(probe.snapshot.watchdogFailures, 0)
    }

    func testPreparationOwnerReadyNotificationHoldsNoProduct() throws {
        let probe = PreparationOwnerTestProbe()
        let notifications = PreparationOwnerTestNotifications()
        let owner = makePreparationOwnerForTesting(probe: probe, notifications: notifications)
        defer { finishPreparationOwnerTest(owner, probe: probe) }
        let key = try XCTUnwrap(makePreparationOwnerTestKey())
        let attempt = try XCTUnwrap(owner.offer(key))
        XCTAssertEqual(owner.wait(for: attempt), .ready)
        XCTAssertTrue(notifications.wait(for: attempt, kind: .ready))
        XCTAssertEqual(owner.snapshot.activeCount, 1)
        XCTAssertTrue(owner.snapshot.hasReadyProduct)
        owner.stop()
        XCTAssertEqual(owner.wait(for: attempt), .retired)
        XCTAssertTrue(notifications.wait(for: attempt, kind: .retired))
        // The observer still holds the old ready ticket after both speculative roots have died.
        XCTAssertTrue(notifications.values.contains { $0.attempt == attempt && $0.kind == .ready })
        XCTAssertEqual(probe.snapshot.liveProducts, 0)
        XCTAssertEqual(probe.snapshot.liveSources, 0)
        XCTAssertNil(owner.claim(attempt, key: key))
        XCTAssertTrue(probe.snapshot.events.filter { $0.kind.hasSuffix("released") }.allSatisfy(\.onWorker))
    }

    func testPreparationOwnerDelayedReadyCallbackCannotResurrectRevokedProduct() throws {
        let probe = PreparationOwnerTestProbe(), notificationGate = PreparationOwnerTestGate()
        let notifications = PreparationOwnerTestNotifications()
        let owner = PreparationOwnerUnderTest(workerQueue: probe.makeWorkerTarget(), producer: { key, _, _ in
            probe.record("started", revision: key.revision)
            defer { probe.record("returned", revision: key.revision) }
            return PreparationOwnerTestProduct(source: PreparationOwnerTestSource(revision: key.revision, probe: probe),
                probe: probe)
        }, notify: { notification in
            if notification.kind == .ready, !notificationGate.enterAndWait() {
                probe.record("watchdog-expired", revision: 1)
            }
            notifications.append(notification)
        })
        defer { finishPreparationOwnerTest(owner, probe: probe, gates: [notificationGate]) }
        let firstKey = try XCTUnwrap(makePreparationOwnerTestKey())
        let first = try XCTUnwrap(owner.offer(firstKey))
        XCTAssertTrue(notificationGate.waitUntilEntered())
        XCTAssertTrue(notifications.values.isEmpty)
        owner.stop()
        let secondKey = try XCTUnwrap(makePreparationOwnerTestKey(revision: 2))
        let second = try XCTUnwrap(owner.offer(secondKey))
        XCTAssertEqual(owner.snapshot.phase, .draining)
        XCTAssertEqual(owner.snapshot.pendingAttempt, second)
        XCTAssertNil(owner.claim(first, key: firstKey))
        XCTAssertEqual(probe.snapshot.events.filter { $0.kind == "started" }.map(\.revision), [1])
        notificationGate.release()
        XCTAssertTrue(notifications.wait(for: first, kind: .ready))
        XCTAssertEqual(owner.wait(for: first), .retired)
        XCTAssertNil(owner.claim(first, key: firstKey))
        XCTAssertEqual(owner.wait(for: second), .ready)
        XCTAssertNotNil(owner.claim(second, key: secondKey))
        let events = probe.snapshot.events
        let oldRelease = try XCTUnwrap(events.firstIndex { $0.kind == "source-released" && $0.revision == 1 })
        let nextStart = try XCTUnwrap(events.firstIndex { $0.kind == "started" && $0.revision == 2 })
        XCTAssertLessThan(oldRelease, nextStart)
        XCTAssertTrue(events[oldRelease].onWorker)
    }

    func testPreparationOwnerWaitsForRejectedProductDisposalBeforeNextProducer() throws {
        let probe = PreparationOwnerTestProbe()
        let buildGate = PreparationOwnerTestGate(), disposalGate = PreparationOwnerTestGate()
        let owner = makePreparationOwnerForTesting(probe: probe, constructionGate: buildGate,
            disposalGate: disposalGate)
        defer { finishPreparationOwnerTest(owner, probe: probe, gates: [buildGate, disposalGate]) }
        let oldKey = try XCTUnwrap(makePreparationOwnerTestKey())
        let old = try XCTUnwrap(owner.offer(oldKey))
        XCTAssertTrue(buildGate.waitUntilEntered())
        let nextKey = try XCTUnwrap(makePreparationOwnerTestKey(revision: 2))
        let next = try XCTUnwrap(owner.offer(nextKey))
        buildGate.release()
        XCTAssertTrue(disposalGate.waitUntilEntered())
        XCTAssertEqual(owner.snapshot.phase, .draining)
        XCTAssertEqual(owner.snapshot.activeCount, 1)
        XCTAssertEqual(owner.snapshot.pendingAttempt, next)
        XCTAssertEqual(probe.snapshot.events.filter { $0.kind == "started" }.map(\.revision), [1])
        XCTAssertEqual(probe.snapshot.liveSources, 1)
        XCTAssertNil(owner.claim(old, key: oldKey))
        disposalGate.release()
        XCTAssertEqual(owner.wait(for: old), .retired)
        XCTAssertEqual(owner.wait(for: next), .ready)
        XCTAssertNotNil(owner.claim(next, key: nextKey))
        let events = probe.snapshot.events
        let oldSourceReleased = try XCTUnwrap(events.firstIndex { $0.kind == "source-released" && $0.revision == 1 })
        let newStarted = try XCTUnwrap(events.firstIndex { $0.kind == "started" && $0.revision == 2 })
        XCTAssertLessThan(oldSourceReleased, newStarted)
        XCTAssertTrue(events[oldSourceReleased].onWorker)
        XCTAssertFalse(events[oldSourceReleased].onMainThread)
        XCTAssertEqual(probe.snapshot.watchdogFailures, 0)
    }

    func testPreparationOwnerPreservesCurrentLeaseWhileReplacementCancels() throws {
        let probe = PreparationOwnerTestProbe(), gate = PreparationOwnerTestGate()
        let owner = makePreparationOwnerForTesting(probe: probe, constructionGate: gate, pausedRevision: 2)
        defer { finishPreparationOwnerTest(owner, probe: probe, gates: [gate]) }
        let currentKey = try XCTUnwrap(makePreparationOwnerTestKey())
        let currentAttempt = try XCTUnwrap(owner.offer(currentKey))
        XCTAssertEqual(owner.wait(for: currentAttempt), .ready)
        var current = try XCTUnwrap(owner.claim(currentAttempt, key: currentKey)) as PreparationOwnerTestProduct?
        weak var admitted = current
        XCTAssertEqual(owner.snapshot.activeCount, 0)
        let replacement = try XCTUnwrap(owner.offer(try XCTUnwrap(makePreparationOwnerTestKey(revision: 2))))
        XCTAssertTrue(gate.waitUntilEntered())
        XCTAssertEqual(probe.snapshot.liveProducts, 2)
        owner.stop()
        gate.release()
        XCTAssertEqual(owner.wait(for: replacement), .retired)
        XCTAssertNotNil(admitted)
        XCTAssertEqual(current?.source.revision, 1)
        XCTAssertEqual(probe.snapshot.liveProducts, 1)
        XCTAssertEqual(probe.snapshot.liveSources, 1)
        XCTAssertFalse(probe.snapshot.events.contains { $0.kind == "product-released" && $0.revision == 1 })
        current = nil
        XCTAssertNil(admitted)
        XCTAssertEqual(probe.snapshot.liveSources, 0)
        XCTAssertEqual(probe.snapshot.watchdogFailures, 0)
    }

    func testPreparationOwnerRateModeRevisionPurposeAndOriginAreDistinct() throws {
        let key = try XCTUnwrap(makePreparationOwnerTestKey())
        let alternatives: [PlaybackPreparationKey?] = [
            makePreparationOwnerTestKey(instanceEpoch: UUID()),
            makePreparationOwnerTestKey(transportEpoch: 2),
            makePreparationOwnerTestKey(documentID: UUID()),
            makePreparationOwnerTestKey(revision: 2),
            makePreparationOwnerTestKey(sourceGeneration: 2),
            makePreparationOwnerTestKey(sampleRate: Double(48_000).nextUp),
            makePreparationOwnerTestKey(frequencyMode: .amiga),
            makePreparationOwnerTestKey(traversalBounds: .init(lowerOrder: 1, upperOrder: 8)),
            makePreparationOwnerTestKey(traversalBounds: .init(lowerOrder: 0, upperOrder: 9)),
            makePreparationOwnerTestKey(origin: .cold(order: 3, row: 3)),
            makePreparationOwnerTestKey(origin: .cold(order: 2, row: 4)),
            makePreparationOwnerTestKey(origin: .warm(frontier: 1)),
            makePreparationOwnerTestKey(origin: .warm(frontier: 2)),
            makePreparationOwnerTestKey(purpose: .resetSeek),
            makePreparationOwnerTestKey(purpose: .loopRefresh),
            makePreparationOwnerTestKey(purpose: .editRefresh),
            makePreparationOwnerTestKey(loopScope: .init(order: 2, pattern: 0)),
            makePreparationOwnerTestKey(loopScope: .init(order: 2, pattern: 1)),
            makePreparationOwnerTestKey(loopScope: .init(order: 3, pattern: 0)),
            makePreparationOwnerTestKey(backendVersion: 2),
            makePreparationOwnerTestKey(plannerVersion: 2),
            makePreparationOwnerTestKey(renderProfile: 2)
        ]
        for alternative in alternatives { XCTAssertNotEqual(try XCTUnwrap(alternative), key) }
        XCTAssertNotEqual(try XCTUnwrap(alternatives[16]), try XCTUnwrap(alternatives[17]))
        XCTAssertNotEqual(try XCTUnwrap(alternatives[16]), try XCTUnwrap(alternatives[18]))
        XCTAssertNotEqual(try XCTUnwrap(alternatives[11]), try XCTUnwrap(alternatives[12]))
        XCTAssertEqual(key.sampleRateBits, Double(48_000).bitPattern)
        XCTAssertEqual(try XCTUnwrap(alternatives[5]).sampleRateBits, Double(48_000).nextUp.bitPattern)
        for rate in [0.0, -0.0, -1.0, Double.infinity, -Double.infinity, Double.nan] {
            XCTAssertNil(makePreparationOwnerTestKey(sampleRate: rate))
        }
        for bounds in [PlaybackPreparationKey.Bounds(lowerOrder: -1, upperOrder: 8),
                       .init(lowerOrder: 2, upperOrder: 2), .init(lowerOrder: 3, upperOrder: 2)] {
            XCTAssertNil(makePreparationOwnerTestKey(traversalBounds: bounds))
        }
        XCTAssertNil(makePreparationOwnerTestKey(origin: .cold(order: -1, row: 0)))
        XCTAssertNil(makePreparationOwnerTestKey(origin: .cold(order: 8, row: 0)))
        XCTAssertNil(makePreparationOwnerTestKey(origin: .cold(order: 2, row: -1)))
        XCTAssertNil(makePreparationOwnerTestKey(loopScope: .init(order: 8, pattern: 0)))
        XCTAssertNil(makePreparationOwnerTestKey(loopScope: .init(order: 2, pattern: -1)))
        let probe = PreparationOwnerTestProbe()
        let owner = makePreparationOwnerForTesting(probe: probe)
        defer { finishPreparationOwnerTest(owner, probe: probe) }
        let attempt = try XCTUnwrap(owner.offer(key))
        XCTAssertEqual(owner.wait(for: attempt), .ready)
        for alternative in alternatives {
            XCTAssertNil(owner.claim(attempt, key: try XCTUnwrap(alternative)))
        }
        XCTAssertNotNil(owner.claim(attempt, key: key))
        XCTAssertNil(owner.claim(attempt, key: key))
    }

    func testPreparationOwnerEpochRotationRejectsOldAttempt() throws {
        let probe = PreparationOwnerTestProbe(), gate = PreparationOwnerTestGate()
        let owner = makePreparationOwnerForTesting(probe: probe, constructionGate: gate,
            initialSerial: UInt64.max - 1)
        defer { finishPreparationOwnerTest(owner, probe: probe, gates: [gate]) }
        let key = try XCTUnwrap(makePreparationOwnerTestKey())
        let old = try XCTUnwrap(owner.offer(key))
        XCTAssertTrue(gate.waitUntilEntered())
        let rotated = try XCTUnwrap(owner.offer(key))
        XCTAssertNotEqual(old.epoch, rotated.epoch)
        XCTAssertNotEqual(old, rotated)
        XCTAssertNil(owner.observe(old, key: key))
        XCTAssertNil(owner.claim(old, key: key))
        gate.release()
        XCTAssertEqual(owner.wait(for: old), .retired)
        XCTAssertEqual(owner.wait(for: rotated), .ready)
        XCTAssertNotNil(owner.claim(rotated, key: key))
        XCTAssertEqual(probe.snapshot.maximumConstructing, 1)
        XCTAssertEqual(probe.snapshot.watchdogFailures, 0)
    }

    func testPreparationOwnerDuplicateObservationKeepsAttemptButNewIntentRevokesIt() throws {
        let probe = PreparationOwnerTestProbe(), gate = PreparationOwnerTestGate()
        let owner = makePreparationOwnerForTesting(probe: probe, constructionGate: gate)
        defer { finishPreparationOwnerTest(owner, probe: probe, gates: [gate]) }
        let key = try XCTUnwrap(makePreparationOwnerTestKey())
        let original = try XCTUnwrap(owner.offer(key))
        XCTAssertTrue(gate.waitUntilEntered())
        XCTAssertEqual(owner.observe(original, key: key), original)
        XCTAssertEqual(owner.snapshot.pendingCount, 0)
        let replacement = try XCTUnwrap(owner.offer(key))
        XCTAssertNotEqual(replacement, original)
        XCTAssertNil(owner.observe(original, key: key))
        XCTAssertEqual(owner.observe(replacement, key: key), replacement)
        XCTAssertEqual(owner.snapshot.pendingCount, 1)
        gate.release()
        XCTAssertEqual(owner.wait(for: original), .retired)
        XCTAssertEqual(owner.wait(for: replacement), .ready)
        XCTAssertEqual(owner.observe(replacement, key: key), replacement)
        XCTAssertNotNil(owner.claim(replacement, key: key))
        XCTAssertNil(owner.observe(replacement, key: key))
        XCTAssertEqual(probe.snapshot.maximumConstructing, 1)
    }

    @MainActor
    func testPreparationOwnerBlockingWaitNeedsNoMainActorCompletion() throws {
        XCTAssertTrue(Thread.isMainThread)
        let probe = PreparationOwnerTestProbe(), notifications = PreparationOwnerTestNotifications()
        let owner = PreparationOwnerUnderTest(workerQueue: probe.makeWorkerTarget(), producer: { key, _, _ in
            probe.record("started", revision: key.revision)
            defer { probe.record("returned", revision: key.revision) }
            return PreparationOwnerTestProduct(source: PreparationOwnerTestSource(revision: key.revision, probe: probe),
                probe: probe)
        }, notify: { notification in
            DispatchQueue.main.async { notifications.append(notification) }
        })
        defer { finishPreparationOwnerTest(owner, probe: probe) }
        let key = try XCTUnwrap(makePreparationOwnerTestKey())
        let attempt = try XCTUnwrap(owner.offer(key))
        // Main is synchronously blocked here; worker readiness cannot require its queued notification.
        XCTAssertEqual(owner.wait(for: attempt), .ready)
        XCTAssertTrue(notifications.values.isEmpty)
        owner.stop()
        XCTAssertEqual(owner.wait(for: attempt), .retired)
        XCTAssertTrue(notifications.values.isEmpty)
        XCTAssertNil(owner.claim(attempt, key: key))
        XCTAssertEqual(probe.snapshot.liveProducts, 0)
        XCTAssertEqual(probe.snapshot.liveSources, 0)
        XCTAssertTrue(probe.snapshot.events.filter { $0.kind == "started" }.allSatisfy { $0.onWorker && !$0.onMainThread })
        XCTAssertTrue(probe.snapshot.events.filter { $0.kind.hasSuffix("released") }.allSatisfy(\.onWorker))
    }

    func testPreparationOwnerDeinitCancelsActiveAndPendingWithoutRetainingFacade() throws {
        let probe = PreparationOwnerTestProbe(), gate = PreparationOwnerTestGate()
        let notifications = PreparationOwnerTestNotifications()
        var owner: PreparationOwnerUnderTest? = makePreparationOwnerForTesting(probe: probe,
            constructionGate: gate, notifications: notifications)
        defer { gate.release(); owner?.shutdown() }
        weak var facade = owner
        let key = try XCTUnwrap(makePreparationOwnerTestKey())
        let active = try XCTUnwrap(owner?.offer(key))
        XCTAssertTrue(gate.waitUntilEntered())
        _ = try XCTUnwrap(owner?.offer(try XCTUnwrap(makePreparationOwnerTestKey(revision: 2))))
        XCTAssertEqual(owner?.snapshot.pendingCount, 1)
        owner = nil
        XCTAssertNil(facade)
        gate.release()
        XCTAssertTrue(notifications.wait(for: active, kind: .retired))
        XCTAssertEqual(probe.snapshot.events.filter { $0.kind == "started" }.map(\.revision), [1])
        XCTAssertEqual(probe.snapshot.liveProducts, 0)
        XCTAssertEqual(probe.snapshot.liveSources, 0)
        XCTAssertTrue(probe.snapshot.events.filter { $0.kind.hasSuffix("released") }.allSatisfy(\.onWorker))
        XCTAssertEqual(probe.snapshot.watchdogFailures, 0)
    }

    func testPreparationOwnerRejectsAnotherOwnersAttemptAndShutdownOffers() throws {
        let first = makePreparationOwnerForTesting(probe: PreparationOwnerTestProbe())
        let second = makePreparationOwnerForTesting(probe: PreparationOwnerTestProbe())
        defer { first.shutdown(); second.shutdown() }
        let key = try XCTUnwrap(makePreparationOwnerTestKey())
        let a = try XCTUnwrap(first.offer(key)), b = try XCTUnwrap(second.offer(key))
        XCTAssertEqual(first.wait(for: a), .ready)
        XCTAssertEqual(second.wait(for: b), .ready)
        XCTAssertNil(first.claim(b, key: key))
        XCTAssertNil(first.observe(b, key: key))
        XCTAssertNil(second.claim(a, key: key))
        XCTAssertNotNil(first.claim(a, key: key))
        second.shutdown()
        XCTAssertEqual(second.wait(for: b), .retired)
        XCTAssertNil(second.offer(key))
        XCTAssertTrue(second.snapshot.isShutdown)
    }

    func testPreparationOwnerCooperativeConstructorObservesCancellationBeforeRetirement() throws {
        let probe = PreparationOwnerTestProbe(), gate = PreparationOwnerTestGate()
        let notifications = PreparationOwnerTestNotifications()
        let owner = PreparationOwnerUnderTest(workerQueue: probe.makeWorkerTarget(), producer: { key, _, token in
            probe.record("started", revision: key.revision)
            defer { probe.record("returned", revision: key.revision) }
            let source = PreparationOwnerTestSource(revision: key.revision, probe: probe)
            if !gate.enterAndWait() { probe.record("watchdog-expired", revision: key.revision) }
            if token.isCancelled {
                probe.record("cancellation-observed", revision: key.revision)
                withExtendedLifetime(source) {}
                return nil
            }
            return PreparationOwnerTestProduct(source: source, probe: probe)
        }, notify: { notifications.append($0) })
        defer { finishPreparationOwnerTest(owner, probe: probe, gates: [gate]) }
        let key = try XCTUnwrap(makePreparationOwnerTestKey())
        let attempt = try XCTUnwrap(owner.offer(key))
        XCTAssertTrue(gate.waitUntilEntered())
        owner.stop()
        XCTAssertEqual(owner.snapshot.phase, .draining)
        XCTAssertEqual(probe.snapshot.liveSources, 1)
        gate.release()
        XCTAssertEqual(owner.wait(for: attempt), .retired)
        XCTAssertTrue(notifications.wait(for: attempt, kind: .retired))
        XCTAssertTrue(probe.snapshot.events.contains { $0.kind == "cancellation-observed" && $0.onWorker })
        XCTAssertTrue(probe.snapshot.events.contains { $0.kind == "source-released" && $0.onWorker })
        XCTAssertFalse(notifications.values.contains { $0.attempt == attempt && $0.kind == .ready })
        XCTAssertEqual(probe.snapshot.liveSources, 0)
        XCTAssertEqual(probe.snapshot.liveProducts, 0)
    }

    func testPreparationOwnerNilResultRetiresAndAllowsNextIntent() throws {
        let probe = PreparationOwnerTestProbe(), notifications = PreparationOwnerTestNotifications()
        let owner = PreparationOwnerUnderTest(workerQueue: probe.makeWorkerTarget(), producer: { key, _, _ in
            probe.record("started", revision: key.revision)
            defer { probe.record("returned", revision: key.revision) }
            if key.revision == 1 { return nil }
            return PreparationOwnerTestProduct(source: PreparationOwnerTestSource(revision: key.revision, probe: probe),
                probe: probe)
        }, notify: { notifications.append($0) })
        defer { finishPreparationOwnerTest(owner, probe: probe) }
        let firstKey = try XCTUnwrap(makePreparationOwnerTestKey())
        let first = try XCTUnwrap(owner.offer(firstKey))
        XCTAssertEqual(owner.wait(for: first), .retired)
        XCTAssertTrue(notifications.wait(for: first, kind: .retired))
        XCTAssertEqual(owner.snapshot.phase, .idle)
        XCTAssertNil(owner.claim(first, key: firstKey))
        XCTAssertFalse(notifications.values.contains { $0.attempt == first && $0.kind == .ready })
        let secondKey = try XCTUnwrap(makePreparationOwnerTestKey(revision: 2))
        let second = try XCTUnwrap(owner.offer(secondKey))
        XCTAssertEqual(owner.wait(for: second), .ready)
        XCTAssertNotNil(owner.claim(second, key: secondKey))
        XCTAssertEqual(probe.snapshot.maximumConstructing, 1)
    }

    func testPreparationOwnerDeinitRetiresUnclaimedReadyProductOnWorker() throws {
        let probe = PreparationOwnerTestProbe(), notifications = PreparationOwnerTestNotifications()
        var owner: PreparationOwnerUnderTest? = makePreparationOwnerForTesting(probe: probe,
            notifications: notifications)
        defer { if let owner { finishPreparationOwnerTest(owner, probe: probe) } }
        weak var facade = owner
        let key = try XCTUnwrap(makePreparationOwnerTestKey())
        let attempt = try XCTUnwrap(owner?.offer(key))
        XCTAssertEqual(owner?.wait(for: attempt), .ready)
        XCTAssertTrue(notifications.wait(for: attempt, kind: .ready))
        XCTAssertEqual(probe.snapshot.liveProducts, 1)
        owner = nil
        XCTAssertNil(facade)
        XCTAssertTrue(notifications.wait(for: attempt, kind: .retired))
        XCTAssertEqual(probe.snapshot.liveProducts, 0)
        XCTAssertEqual(probe.snapshot.liveSources, 0)
        XCTAssertTrue(probe.snapshot.events.filter { $0.kind.hasSuffix("released") }.allSatisfy(\.onWorker))
    }
}

final class PlaybackEngineTests: XCTestCase {
    @MainActor
    func testProductionPreparationFirstPlayJoinsActualWorkerWithoutMainNotification() throws {
        let probe = ProductionPreparationTestProbe(), gate = PreparationOwnerTestGate()
        var hooks = RuntimeAdapterPlanPreparationHooks()
        hooks.receipt = { probe.record($0) }
        let productionMake = hooks.makePlan
        hooks.makePlan = { song, rate, profile, key, cancellation in
            XCTAssertTrue(gate.enterAndWait())
            return productionMake(song, rate, profile, key, cancellation)
        }
        let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { gate.release(); engine.load(song: nil) }
        let song = makeRuntimeAdapterPlaybackSong(patternIndex: 2)
        engine.load(song: song)
        XCTAssertTrue(gate.waitUntilEntered())
        DispatchQueue.global().async {
            XCTAssertTrue(probe.wait("waitStarted"))
            gate.release()
        }
        // MainActor cannot run its queued ready notification until this synchronous Play returns.
        engine.play(from: nil)
        XCTAssertEqual(output.generatedConfigureCount, 1)
        XCTAssertEqual(output.plan, RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 100,
            rowCaptureRetention: .runtimeFinalized, terminalTailFrames: 300))
        XCTAssertFalse(try XCTUnwrap(output.plan?.plan).$xmChannelRows.isFullCapture)
        XCTAssertEqual(probe.values.filter { $0.kind == "constructorStarted" }.count, 1)
        XCTAssertEqual(probe.maxima.constructors, 1)
        XCTAssertFalse(probe.values.contains { $0.kind == "constructorStarted" && $0.onMain })
    }

    @MainActor
    func testProductionPreparationSupersessionsRetireRejectedGraphsBeforeNewestConstructor() throws {
        let probe = ProductionPreparationTestProbe(), gate = PreparationOwnerTestGate()
        var hooks = RuntimeAdapterPlanPreparationHooks()
        hooks.receipt = { probe.record($0) }
        hooks.afterMake = { _, _ in XCTAssertTrue(gate.enterAndWait()) }
        let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { gate.release(); engine.load(song: nil) }
        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        let obsolete = ProductionPreparationTestJobLease(try XCTUnwrap(engine.runtimePreparationJobForTesting))
        XCTAssertTrue(gate.waitUntilEntered())
        let waiter = expectation(description: "revoked waiter exits without a fallback maker")
        DispatchQueue.global().async {
            XCTAssertFalse(obsolete.job.waitUntilReady())
            waiter.fulfill()
        }
        XCTAssertTrue(probe.wait("waitStarted"))
        for index in 3...25 { engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: index)) }
        XCTAssertEqual(scheduler.snapshot.activeCount, 1)
        XCTAssertEqual(scheduler.snapshot.pendingCount, 1)
        XCTAssertEqual(probe.liveRoots.sources, 2)
        XCTAssertEqual(probe.values.filter { $0.kind == "sourceAcquired" }.count, 1)
        engine.stop()
        let newest = makeRuntimeAdapterPlaybackSong(patternIndex: 31)
        engine.load(song: newest)
        gate.release()
        engine.play(from: nil)
        wait(for: [waiter], timeout: 10)
        XCTAssertEqual(output.plan, RuntimeCMixerAdapterEventPlan.make(song: newest, sampleRate: 100,
            rowCaptureRetention: .runtimeFinalized, terminalTailFrames: 300))
        let events = probe.values
        XCTAssertEqual(events.filter { $0.kind == "constructorStarted" }.count, 2)
        XCTAssertEqual(events.filter { $0.kind == "sourceAcquired" }.count, 2)
        let retired = try XCTUnwrap(events.firstIndex { $0.kind == "retired" && $0.attempt == obsolete.job.attempt })
        let released = try XCTUnwrap(events.firstIndex { $0.kind == "resultReleased" && $0.attempt == obsolete.job.attempt })
        let successor = try XCTUnwrap(events.lastIndex { $0.kind == "constructorStarted" })
        XCTAssertLessThan(released, retired)
        XCTAssertLessThan(retired, successor)
        XCTAssertFalse(events[released].onMain)
        XCTAssertEqual(probe.maxima.constructors, 1)
        XCTAssertLessThanOrEqual(probe.maxima.results, 1)
        XCTAssertLessThanOrEqual(probe.maxima.sources, 2)
    }

    @MainActor
    func testProductionPreparationStopBeforeAdmissionRejectsReadyAttemptAndAllowsFreshIntent() throws {
        let probe = ProductionPreparationTestProbe()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { engine.load(song: nil) }
        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        let revoked = try XCTUnwrap(engine.runtimePreparationJobForTesting).attempt
        XCTAssertTrue(probe.wait("ready"))
        engine.preparationWillAdmitForTesting = { _ in
            engine.preparationWillAdmitForTesting = nil
            engine.stop()
        }
        engine.play(from: nil)
        XCTAssertEqual(output.generatedConfigureCount, 0)
        XCTAssertFalse(engine.state.isPlaying)
        XCTAssertTrue(probe.wait("retired"))
        engine.play(from: nil)
        XCTAssertEqual(output.generatedConfigureCount, 1)
        let claimed = probe.values.filter { $0.kind == "claimed" }
        XCTAssertEqual(claimed.count, 1)
        XCTAssertNotEqual(claimed[0].attempt, revoked)
        let constructorCount = probe.values.filter { $0.kind == "constructorStarted" }.count
        engine.stop()
        engine.play(from: nil)
        XCTAssertEqual(output.generatedConfigureCount, 1)
        XCTAssertEqual(probe.values.filter { $0.kind == "constructorStarted" }.count, constructorCount)
    }

    @MainActor
    func testProductionPreparationLoadModeAndRateChangesBeforeAdmissionCannotInstallOldResult() throws {
        for changeRate in [false, true] {
            let probe = ProductionPreparationTestProbe()
            var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
            let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
            let output = ProductionPreparationTestAudioOutput()
            let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
                runtimeAdapterPlanPrewarmScheduler: scheduler)
            defer { engine.load(song: nil) }
            engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
            XCTAssertTrue(probe.wait("ready"))
            engine.preparationWillAdmitForTesting = { _ in
                engine.preparationWillAdmitForTesting = nil
                if changeRate { output.audioBufferSampleRate = 200 }
                else { engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 7, usesLinearFrequencyTable: false)) }
            }
            engine.play(from: nil)
            XCTAssertEqual(output.generatedConfigureCount, 0)
            engine.play(from: nil)
            XCTAssertEqual(output.generatedConfigureCount, 1)
            XCTAssertEqual(output.plan?.sampleRate, changeRate ? 200 : 100)
            if !changeRate {
                XCTAssertEqual(output.plan, RuntimeCMixerAdapterEventPlan.make(
                    song: makeRuntimeAdapterPlaybackSong(patternIndex: 7, usesLinearFrequencyTable: false), sampleRate: 100,
                    rowCaptureRetention: .runtimeFinalized, terminalTailFrames: 300))
            }
        }
    }

    @MainActor
    func testProductionPreparationDelayedMainNotificationCannotRetainOrInstallOldSource() async throws {
        let probe = ProductionPreparationTestProbe()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { engine.load(song: nil) }
        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        let oldAttempt = try XCTUnwrap(engine.runtimePreparationJobForTesting).attempt
        XCTAssertTrue(probe.wait("ready"))
        // No actor yield: ready is queued while this newer document intent wins.
        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 7))
        XCTAssertTrue(probe.wait("retired"))
        XCTAssertTrue(probe.wait("ready", count: 2))
        XCTAssertTrue(probe.values.contains { $0.kind == "resultReleased" && $0.attempt == oldAttempt && !$0.onMain })
        engine.deliverPreparationNotificationForTesting(.init(attempt: oldAttempt, kind: .ready))
        engine.play(from: nil)
        XCTAssertEqual(output.generatedConfigureCount, 1)
        XCTAssertEqual(output.plan?.plan?.selectionDispatchFacts.facts.first?.source.patternIndex, 7)
        XCTAssertEqual(probe.liveRoots.sources, 0)
    }

    @MainActor
    func testProductionPreparationRefreshStaysOwnedUntilBoundaryAndCoalescesWhileMainBlocked() async throws {
        let probe = ProductionPreparationTestProbe(), gate = PreparationOwnerTestGate()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        hooks.afterMake = { key, _ in
            if key.purpose == .editRefresh { XCTAssertTrue(gate.enterAndWait()) }
        }
        let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { gate.release(); engine.load(song: nil) }
        let initial = makeEditablePatternLoopSong(notesByRow: [0: 49])
        engine.load(song: initial)
        engine.play(from: nil, loopEnabled: true, timingSession: nil)
        engine.requestEditablePatternLoopRefresh(song: makeEditablePatternLoopSong(notesByRow: [0: 49, 1: 51]))
        XCTAssertTrue(gate.waitUntilEntered())
        let latest = makeEditablePatternLoopSong(notesByRow: [0: 49, 1: 51, 2: 53])
        engine.requestEditablePatternLoopRefresh(song: latest)
        XCTAssertEqual(output.generatedConfigureCount, 1)
        gate.release()
        XCTAssertTrue(probe.wait("retired"))
        XCTAssertTrue(probe.wait("ready", count: 2))
        // This actor has not yielded since the refresh was offered; worker retirement progressed anyway.
        XCTAssertTrue(scheduler.snapshot.hasReadyProduct)
        let readyAttempt = try XCTUnwrap(probe.values.last { $0.kind == "ready" }?.attempt)
        engine.deliverPreparationNotificationForTesting(.init(attempt: readyAttempt, kind: .ready))
        XCTAssertTrue(engine.hasReadyEditablePatternLoopRefreshForTesting)
        XCTAssertTrue(scheduler.snapshot.hasReadyProduct)
        advanceRows(3, engine: engine, timing: initial.initialTiming)
        XCTAssertEqual(output.generatedConfigureCount, 1)
        advanceRows(1, engine: engine, timing: initial.initialTiming)
        XCTAssertEqual(output.generatedConfigureCount, 2)
        XCTAssertEqual(noteTriggerNotes(in: try XCTUnwrap(output.plan)), [49, 51, 53])
        XCTAssertFalse(try XCTUnwrap(output.plan?.plan).$xmChannelRows.isFullCapture)
        XCTAssertEqual(engine.song, latest)
        XCTAssertFalse(scheduler.snapshot.hasReadyProduct)
        XCTAssertEqual(probe.maxima.constructors, 1)
    }

    @MainActor
    func testProductionPreparationStopFromPublicationObserversPreventsNativeAdmission() throws {
        for stopFromPosition in [false, true] {
            let probe = ProductionPreparationTestProbe()
            var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
            let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
            let output = ProductionPreparationTestAudioOutput()
            let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
                runtimeAdapterPlanPrewarmScheduler: scheduler)
            defer { engine.load(song: nil) }
            engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
            XCTAssertTrue(probe.wait("ready"))
            if stopFromPosition {
                engine.positionDidChange = { _ in engine.positionDidChange = nil; engine.stop() }
            } else {
                engine.runtimeAdapterPlanDidUpdate = { engine.runtimeAdapterPlanDidUpdate = nil; engine.stop() }
            }
            engine.play(from: nil)
            // Configuration legally wins before the observer's Stop; native consumption must not follow it.
            XCTAssertEqual(output.generatedConfigureCount, 1)
            XCTAssertEqual(output.consumedCount, 0)
            XCTAssertFalse(engine.state.isPlaying)
            engine.play(from: nil)
            XCTAssertEqual(output.generatedConfigureCount, 1)
            XCTAssertEqual(output.consumedCount, 1)
            XCTAssertTrue(engine.state.isPlaying)
        }
    }

    @MainActor
    func testProductionPreparationNestedSeekWinsBeforeOuterPlayNativeConsumption() throws {
        let probe = ProductionPreparationTestProbe()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { engine.load(song: nil) }
        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        XCTAssertTrue(probe.wait("ready"))
        engine.positionDidChange = { _ in
            engine.positionDidChange = nil
            _ = engine.seek(to: .init(orderIndex: 0, rowIndex: 1), autoplay: true)
        }
        engine.play(from: nil)
        XCTAssertEqual(output.generatedConfigureCount, 2)
        XCTAssertEqual(output.consumedCount, 1)
        XCTAssertEqual(engine.currentPosition?.rowIndex, 1)
        XCTAssertTrue(engine.state.isPlaying)
        XCTAssertEqual(probe.values.filter { $0.kind == "constructorStarted" }.count, 2)
    }

    @MainActor
    func testProductionPreparationNestedPlayDuringPausedIsolatedRestoreWinsStop() throws {
        let probe = ProductionPreparationTestProbe()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { engine.runtimeAdapterPlanDidUpdate = nil; engine.load(song: nil) }
        let song = makeRuntimeAdapterPlaybackSong(patternIndex: 2)
        engine.load(song: song)
        XCTAssertTrue(probe.wait("ready"))
        let originalAttempt = try XCTUnwrap(engine.runtimePreparationJobForTesting).attempt
        engine.deliverPreparationNotificationForTesting(.init(attempt: originalAttempt, kind: .ready))
        engine.playCurrentPatternLoop(from: .init(moduleTitle: "public-control", songPosition: 0,
            patternIndex: 2, row: 0), timingSession: nil)
        engine.pause()
        let consumedBeforeStop = output.consumedCount
        engine.runtimeAdapterPlanDidUpdate = {
            engine.runtimeAdapterPlanDidUpdate = nil
            engine.play(from: nil)
        }
        engine.stop()
        XCTAssertTrue(engine.state.isPlaying)
        XCTAssertEqual(engine.song, song)
        XCTAssertEqual(output.consumedCount, consumedBeforeStop + 1)
        XCTAssertFalse(try XCTUnwrap(output.plan?.plan).$xmChannelRows.isFullCapture)
        XCTAssertEqual(probe.values.filter { $0.kind == "constructorStarted" }.count, 3)
    }

    @MainActor
    func testProductionPreparationDefaultOriginEventsAndNativePCMAreExactInBothModesAndRates() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
            let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125, -0.125], baseSampleRate: 8363,
                loopStart: 0, loopLength: 4, loopType: 1)
            let song = makePlaybackSong(orderPatternIndices: [0, 1], patternRowsByIndex: [
                0: [makePlaybackRow(index: 0, note: 49, instrument: 1), makePlaybackRow(index: 1)],
                1: [makePlaybackRow(index: 0, note: 56, instrument: 1, effectType: 0, effectParam: 0x37),
                    makePlaybackRow(index: 1)]
            ], instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
                initialTiming: .init(speed: 3, bpm: 125), usesLinearFrequencyTable: linear)
            let probe = ProductionPreparationTestProbe()
            var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
            let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
            let output = ProductionPreparationTestAudioOutput(sampleRate: rate)
            let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
                runtimeAdapterPlanPrewarmScheduler: scheduler)
            engine.load(song: song)
            // Selected Play must construct its own cold history within full traversal bounds.
            engine.play(from: .init(moduleTitle: "public-control", songPosition: 1, patternIndex: 1, row: 0))
            let direct = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate,
                rowCaptureRetention: .runtimeFinalized, initialPosition: song.position(orderIndex: 1, rowIndex: 0),
                terminalTailFrames: Int(rate * 3))
            XCTAssertEqual(output.plan, direct)
            XCTAssertFalse(try XCTUnwrap(output.plan?.plan).$xmChannelRows.isFullCapture)
            XCTAssertEqual(output.plan?.plan?.diagnostics.rowMappings.first?.source.orderIndex, 1)
            engine.stop()
            engine.load(song: nil)

            let native = RuntimeCMixerAudioEngine(sampleRate: rate, channelCount: 1,
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]),
                startsOutputHostOnDemand: false)
            let nativeScheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler()
            let nativeEngine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false,
                runtimeAdapterPlanPrewarmScheduler: nativeScheduler)
            nativeEngine.load(song: song)
            nativeEngine.play(from: nil)
            let request = PlaybackSongOfflineRenderRequest(song: song, orderCount: song.orders.count,
                config: .init(sampleRate: rate, channelCount: 1), rows: 4)
            let offline = PlaybackSongOfflineRenderer().render(request)
            var pcm = [Float]()
            while pcm.count < offline.block.frameCount {
                pcm += native.renderForTesting(frameCount: min(997, offline.block.frameCount - pcm.count))
            }
            XCTAssertEqual(pcm.count, offline.block.interleavedPCM.count)
            let firstDifference = zip(pcm, offline.block.interleavedPCM).enumerated().first { $0.element.0 != $0.element.1 }?.offset
            XCTAssertNil(firstDifference, "Exact native/offline PCM mismatch: linear=\(linear), rate=\(rate), frame=\(String(describing: firstDifference))")
            XCTAssertGreaterThan(native.snapshotForTesting().activeVoiceCount, 0)
            nativeEngine.stop()
            nativeEngine.load(song: nil)
        } }
    }

    @MainActor
    func testProductionPreparationRefusedRefreshRetiresSourceOnWorkerWithoutClaim() throws {
        for invalidAnchor in [true, false] {
            let probe = ProductionPreparationTestProbe()
            var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
            hooks.makePlan = { song, rate, profile, key, cancellation in
                if !invalidAnchor && probe.values.filter({ $0.kind == "constructorStarted" }).count == 2 { return nil }
                return RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate, profileSession: profile)
            }
            let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
            let output = ProductionPreparationTestAudioOutput()
            let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
                runtimeAdapterPlanPrewarmScheduler: scheduler)
            defer { engine.load(song: nil) }
            let initial = makeEditablePatternLoopSong(notesByRow: [0: 49])
            engine.load(song: initial)
            engine.play(from: nil, loopEnabled: true, timingSession: nil)
            let originalPlan = try XCTUnwrap(output.plan)
            let refresh = invalidAnchor ? makeRuntimeAdapterPlaybackSong(patternIndex: 7)
                : makeEditablePatternLoopSong(notesByRow: [0: 49, 1: 51])
            engine.requestEditablePatternLoopRefresh(song: refresh)
            XCTAssertTrue(probe.wait("retired"))
            let events = probe.values
            let acquired = try XCTUnwrap(events.last { $0.kind == "sourceAcquired" })
            let refusedAttempt = try XCTUnwrap(acquired.attempt)
            let released = try XCTUnwrap(events.firstIndex {
                $0.kind == "sourceReleased" && $0.generation == acquired.generation
            })
            let retired = try XCTUnwrap(events.firstIndex {
                $0.kind == "retired" && $0.attempt == refusedAttempt
            })
            XCTAssertLessThan(released, retired)
            XCTAssertFalse(events[released].onMain)
            XCTAssertFalse(events.contains { $0.kind == "resultCreated" && $0.attempt == refusedAttempt })
            XCTAssertFalse(events.contains { $0.kind == "claimed" && $0.attempt == refusedAttempt })
            XCTAssertEqual(events.filter { $0.kind == "constructorStarted" }.count, invalidAnchor ? 1 : 2)
            XCTAssertTrue(engine.hasPendingEditablePatternLoopRefreshForTesting)
            engine.deliverPreparationNotificationForTesting(.init(attempt: refusedAttempt, kind: .retired))
            XCTAssertFalse(engine.hasPendingEditablePatternLoopRefreshForTesting)
            XCTAssertFalse(scheduler.snapshot.hasReadyProduct)
            advanceRows(4, engine: engine, timing: initial.initialTiming)
            XCTAssertEqual(output.generatedConfigureCount, 1)
            XCTAssertEqual(output.plan, originalPlan)
            XCTAssertEqual(engine.song, initial)
            XCTAssertTrue(engine.state.isPlaying)
            engine.load(song: nil)
            XCTAssertEqual(probe.liveRoots.sources, 0)
            XCTAssertEqual(probe.liveRoots.results, 0)
        }
    }

    @MainActor
    func testProductionPreparationExplicitNilProductRetriesThroughSameOwner() throws {
        let probe = ProductionPreparationTestProbe()
        let failure = ProductionPreparationTestFailureOnce()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let productionMake = hooks.makePlan
        hooks.makePlan = { song, rate, profile, key, cancellation in
            if failure.take() { return nil }
            return productionMake(song, rate, profile, key, cancellation)
        }
        let scheduler = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { engine.load(song: nil) }
        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        engine.play(from: nil)
        XCTAssertTrue(engine.state.isPlaying)
        XCTAssertEqual(output.generatedConfigureCount, 1)
        XCTAssertFalse(try XCTUnwrap(output.plan?.plan).$xmChannelRows.isFullCapture)
        XCTAssertEqual(probe.values.filter { $0.kind == "constructorStarted" }.count, 2)
        XCTAssertEqual(probe.maxima.constructors, 1)
        XCTAssertFalse(probe.values.contains { $0.kind == "constructorStarted" && $0.onMain })
    }

    @MainActor
    func testProductionPreparationEngineTeardownReleasesRejectedResultAndSourceOnWorker() throws {
        let probe = ProductionPreparationTestProbe(), gate = PreparationOwnerTestGate()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        hooks.afterMake = { _, _ in XCTAssertTrue(gate.enterAndWait()) }
        var scheduler: DispatchQueueRuntimeAdapterPlanPrewarmScheduler? = DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks)
        let output = ProductionPreparationTestAudioOutput()
        var engine: PlaybackEngine? = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: try XCTUnwrap(scheduler))
        weak var weakEngine = engine
        defer { gate.release() }
        engine?.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        XCTAssertTrue(gate.waitUntilEntered())
        engine = nil
        scheduler = nil
        XCTAssertNil(weakEngine)
        gate.release()
        XCTAssertTrue(probe.wait("retired"))
        XCTAssertTrue(probe.wait("sourceReleased"))
        XCTAssertTrue(probe.wait("resultReleased"))
        XCTAssertEqual(probe.liveRoots.sources, 0)
        XCTAssertEqual(probe.liveRoots.results, 0)
        XCTAssertFalse(probe.values.first { $0.kind == "resultReleased" }?.onMain ?? true)
        XCTAssertEqual(output.generatedConfigureCount, 0)
    }

    func testCanonicalDebugPrewarmHandlesBxBeforeToneOnItsDispatchWorker() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let executable = root.appendingPathComponent(
            "build/Build/Products/Debug/VoodooTrackerX.app/Contents/MacOS/VoodooTrackerX")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            return XCTFail("Build the canonical Debug app before running its prewarm regression")
        }
        let evidenceRoot = ProcessInfo.processInfo.environment["VTX_ROW_LIFETIME_EVIDENCE_ROOT"].map { URL(fileURLWithPath: $0) }
        let directory = (evidenceRoot ?? URL(fileURLWithPath: "/private/tmp"))
            .appendingPathComponent("vtx-prewarm-stack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let cases: [(Bool, Int, Bool, Bool)] = [
            (true, 44_100, true, true), (true, 48_000, true, true),
            (false, 44_100, true, true), (false, 48_000, true, true),
            (true, 48_000, false, true), (true, 48_000, true, false),
            (true, 48_000, false, false)
        ]
        for (index, item) in cases.enumerated() {
            let (linear, rate, bx, tone) = item
            let fixture = directory.appendingPathComponent("case-\(index).xm")
            try prewarmStackXM(linear: linear, bx: bx, tone: tone).write(to: fixture)
            let log = directory.appendingPathComponent("case-\(index).log")
            _ = FileManager.default.createFile(atPath: log.path, contents: nil)
            let sink = try FileHandle(forWritingTo: log)
            defer { try? sink.close() }
            let process = Process()
            process.executableURL = executable
            process.arguments = ["-ApplePersistenceIgnoreState", "YES"]
            var environment = ProcessInfo.processInfo.environment.filter {
                !$0.key.hasPrefix("VTX_") && !$0.key.hasPrefix("XCTest") &&
                    !$0.key.hasPrefix("XCInject") && $0.key != "DYLD_INSERT_LIBRARIES"
            }
            environment["LLVM_PROFILE_FILE"] = directory.appendingPathComponent("case-\(index)-%p.profraw").path
            environment["VTX_OPEN_PATH"] = fixture.path
            environment["VTX_AUDIO_BACKEND"] = "c_mixer"
            environment["VTX_C_MIXER_RUNTIME_SAMPLE_RATE"] = String(rate)
            environment["VTX_PLAYBACK_TIMING_TRACE"] = "1"
            environment["VTX_DEBUG_AUTOPLAY"] = "0"
            process.environment = environment
            process.standardOutput = sink
            process.standardError = sink
            try process.run()
            defer { if process.isRunning { process.terminate(); process.waitUntilExit() } }
            let deadline = ProcessInfo.processInfo.systemUptime + 20
            var installed = false
            while process.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                let text = String(decoding: try Data(contentsOf: log), as: UTF8.self)
                installed = text.contains("phase=runtime_adapter_event_plan_prewarm_configure") &&
                    text.contains("lifecycle=prewarm") && text.contains("prewarm_outcome=installed")
                if installed { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            guard installed && process.isRunning else {
                XCTFail("Canonical Debug prewarm failed: linear=\(linear) rate=\(rate) bx=\(bx) tone=\(tone); evidence: \(directory.path)")
                return
            }
        }
    }

    @MainActor
    func testAutomaticStopReportsFaultPublishedBetweenPollAndQuiescenceOnce() {
        for path in 0..<3 {
            let audio = QuiescingAdmissionFailureAudioOutput()
            let engine = PlaybackEngine(audioEngine: audio, startsRealtimeTimer: false)
            engine.load(song: makePlaybackSong(orderPatternIndices: [0], patternRowCounts: [0: 1],
                initialTiming: PlaybackTiming(speed: 1, bpm: 125)))
            engine.play(from: nil)
            audio.armed = true
            var reports = 0
            engine.playbackDidFail = { _ in
                XCTAssertEqual(engine.state, .stopped)
                XCTAssertEqual(audio.stopCount, 1)
                reports += 1
            }
            if path == 0 { engine.advanceOneTick() }
            if path == 1 { engine.finishRuntimeCMixerSongEndTailForTesting() }
            if path == 2 { engine.stopFromDebugTimer() }
            engine.advanceOneTick()
            XCTAssertEqual(reports, 1)
            engine.playbackDidFail = nil
        }
    }

    @MainActor
    func testRuntimeAdmissionFailureStopsOnceBeforeNotificationAndRecoversInBothTransportModes() {
        for loopEnabled in [false, true] {
            let (engine, audio, sample) = makeAdmissionFailurePlayback(loopEnabled: loopEnabled)
            var failures = [RuntimeCMixerAdmissionFault]()
            var stopCount = 0
            engine.playbackDidStop = { stopCount += 1 }
            engine.playbackDidFail = { fault in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(engine.state, .stopped)
                XCTAssertEqual(audio.snapshotForTesting().loadedVoiceCount, 0)
                XCTAssertEqual(stopCount, 1)
                failures.append(fault)
            }
            exhaustRuntimeAdmissionCapacity(audio, sample: sample)
            audio.configureRuntimeAdapterEventPlan(.make(song: makeRuntimeAdapterPlaybackSong(patternIndex: 0),
                sampleRate: audio.audioBufferSampleRate), generationMS: nil, timingSession: nil)
            audio.resetRuntimeAdapterEventConsumption()

            engine.advanceOneTick()
            engine.advanceOneTick()
            engine.publishRuntimeCMixerHeldFollowPositionForTesting()

            XCTAssertEqual(failures.count, 1)
            XCTAssertEqual(failures.first?.reason, .voiceCapacity)
            XCTAssertEqual(failures.first?.loaded, 256)
            XCTAssertEqual(stopCount, 1)
            engine.play(from: nil)
            XCTAssertEqual(engine.state.mode, .playing)
            XCTAssertTrue(audio.renderForTesting(frameCount: 16).contains { $0 != 0 })
            XCTAssertNil(audio.consumeRuntimeAdmissionFailure())
            engine.playbackDidFail = nil
            engine.stop()
        }
    }

    @MainActor
    func testRuntimeAdmissionFailureSurvivesHeldTailAndNaturalStopWithFollowAndDiagnosticsDisabled() {
        for naturalStop in [false, true] {
            let (engine, audio, sample) = makeAdmissionFailurePlayback(
                rowCount: 1,
                environment: [RuntimeCMixerDiagnosticEnvironment.disableFollowPublicationEnvironmentKey: "1"]
            )
            var failures = [RuntimeCMixerAdmissionFault]()
            engine.playbackDidFail = { failures.append($0) }
            engine.advanceOneTick()
            XCTAssertTrue(engine.isRuntimeCMixerSongEndStopPendingForTesting)
            XCTAssertEqual(engine.state.mode, .playing)
            exhaustRuntimeAdmissionCapacity(audio, sample: sample)

            if naturalStop {
                engine.finishRuntimeCMixerSongEndTailForTesting()
            } else {
                engine.publishRuntimeCMixerHeldFollowPositionForTesting()
            }
            engine.finishRuntimeCMixerSongEndTailForTesting()

            XCTAssertEqual(engine.state, .stopped)
            XCTAssertFalse(engine.isRuntimeCMixerSongEndStopPendingForTesting)
            XCTAssertEqual(failures.count, 1)
            XCTAssertEqual(failures.first?.reason, .voiceCapacity)
        }
    }

    @MainActor
    func testRuntimeAdmissionFailureExplicitStopAndDocumentReplacementRetireOldGeneration() {
        for replaceDocument in [false, true] {
            let (engine, audio, sample) = makeAdmissionFailurePlayback()
            var failures = [RuntimeCMixerAdmissionFault]()
            engine.playbackDidFail = { failures.append($0) }
            exhaustRuntimeAdmissionCapacity(audio, sample: sample)
            if replaceDocument {
                engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 7))
            } else {
                engine.stop()
            }
            // Already queued timer work must not report an explicitly retired generation.
            engine.advanceOneTick()
            engine.publishRuntimeCMixerHeldFollowPositionForTesting()
            engine.play(from: nil)
            engine.advanceOneTick()

            XCTAssertTrue(failures.isEmpty)
            XCTAssertEqual(engine.state.mode, .playing)
            XCTAssertTrue(audio.renderForTesting(frameCount: 16).contains { $0 != 0 })
            XCTAssertNil(audio.consumeRuntimeAdmissionFailure())
            engine.stop()
        }
    }

    @MainActor
    func testPlaybackTimingTraceDisabledByDefaultEmitsNoLines() {
        let sink = TestPlaybackTimingTraceSink()
        let clock = TestPlaybackTimingTraceClock()
        let recorder = PlaybackTimingTraceConfiguration.makeRecorder(
            environment: [:],
            clock: clock,
            sink: sink
        )

        XCTAssertFalse(recorder.isEnabled)
        XCTAssertNil(recorder.beginLifecycle("load"))
        XCTAssertTrue(sink.lines.isEmpty)
    }

    @MainActor
    func testPlaybackTimingTraceRecordsOrderedPhasesWithInjectedClockAndSink() throws {
        let sink = TestPlaybackTimingTraceSink()
        let clock = TestPlaybackTimingTraceClock()
        let recorder = PlaybackTimingTraceRecorder(isEnabled: true, clock: clock, sink: sink)
        let session = try XCTUnwrap(recorder.beginLifecycle("load"))

        let metadataStart = session.beginPhase()
        clock.advance(milliseconds: 1.25)
        session.recordPhase(
            "module_metadata_loader_load",
            startedAt: metadataStart,
            fields: [PlaybackTimingTraceField("pattern_count", 2)]
        )

        let buildStart = session.beginPhase()
        clock.advance(milliseconds: 2.5)
        session.recordPhase(
            "playback_song_builder_build",
            startedAt: buildStart,
            fields: [PlaybackTimingTraceField("sample_count", 1)]
        )

        clock.advance(milliseconds: 0.25)
        session.finish(fields: [PlaybackTimingTraceField("load_succeeded", true)])

        XCTAssertEqual(timingPhases(in: sink.lines), [
            "module_metadata_loader_load",
            "playback_song_builder_build",
            "total",
        ])
        XCTAssertTrue(sink.lines[0].contains("elapsed_ms=1.250"))
        XCTAssertTrue(sink.lines[1].contains("elapsed_ms=2.500"))
        XCTAssertTrue(sink.lines[2].contains("elapsed_ms=4.000"))
    }

    @MainActor
    func testPlaybackTimingMilestoneUsesObservedHostStampInsteadOfDelayedPollTime() throws {
        let sink = TestPlaybackTimingTraceSink(), clock = TestPlaybackTimingTraceClock()
        clock.advance(milliseconds: 50)
        let recorder = PlaybackTimingTraceRecorder(isEnabled: true, clock: clock, sink: sink)
        let session = try XCTUnwrap(recorder.beginLifecycle("play"))
        XCTAssertEqual(session.startUptimeNanoseconds, 50_000_000)
        clock.advance(milliseconds: 2.5)
        let hostCompletion = clock.nowNanoseconds()
        clock.advance(milliseconds: 400) // A delayed Main poll cannot inflate the stored host observation.
        session.recordMilestone("first_host_c_render", at: hostCompletion,
            fields: [.init("runtime_end_frame", UInt64(128))])
        XCTAssertEqual(session.startUptimeNanoseconds, 50_000_000, "Delayed polling preserves the original UI lifecycle stamp")
        session.finish()
        XCTAssertEqual(timingPhases(in: sink.lines), ["first_host_c_render", "total"])
        XCTAssertTrue(sink.lines[0].contains("elapsed_ms=2.500"))
        XCTAssertTrue(sink.lines[0].contains("runtime_end_frame=128"))
        XCTAssertTrue(sink.lines[1].contains("elapsed_ms=402.500"))
    }

    func testPlaybackTimingTraceFormattingRedactsLocalPaths() {
        let pathLikeValue = ["", "Use" + "rs", "example", "Desk" + "top", "private.xm"].joined(separator: "/")
        let line = PlaybackTimingTraceFormatter.line(for: PlaybackTimingTraceRecord(
            lifecycle: "load",
            phase: "format",
            index: 1,
            elapsedMS: 1,
            fields: [
                PlaybackTimingTraceField("module_path", pathLikeValue),
                PlaybackTimingTraceField("order_count", 1),
            ]
        ))

        XCTAssertFalse(line.contains("/" + "Use" + "rs"))
        XCTAssertFalse(line.contains("Desk" + "top"))
        XCTAssertTrue(line.contains("module_path=redacted"))
        XCTAssertTrue(line.contains("order_count=1"))
    }

    func testAdapterPlanProfileDisabledByDefaultEmitsNoLines() {
        let sink = TestAdapterPlanProfileSink()
        let recorder = AdapterPlanProfileConfiguration.makeRecorder(
            environment: [:],
            clock: TestPlaybackTimingTraceClock(),
            sink: sink
        )

        XCTAssertNil(recorder)
        XCTAssertTrue(sink.lines.isEmpty)
    }

    func testAdapterPlanProfileFormattingRedactsPathsAndTitles() {
        let pathLikeValue = ["", "Use" + "rs", "example", "Desk" + "top", "private.xm"].joined(separator: "/")
        let line = AdapterPlanProfileFormatter.line(for: AdapterPlanProfileRecord(
            lifecycle: "test",
            phase: "format",
            index: 1,
            elapsedMS: 1,
            fields: [
                AdapterPlanProfileField("module_path", pathLikeValue),
                AdapterPlanProfileField("module_title", "private-local-title"),
                AdapterPlanProfileField("order_count", 1),
            ]
        ))

        XCTAssertTrue(line.hasPrefix("vtx_adapter_plan_profile schema=1 lifecycle=test phase=format"))
        XCTAssertTrue(line.contains("module_path=redacted"))
        XCTAssertTrue(line.contains("module_title=redacted"))
        XCTAssertTrue(line.contains("order_count=1"))
        XCTAssertFalse(line.contains("/" + "Use" + "rs"))
        XCTAssertFalse(line.contains("Desk" + "top"))
        XCTAssertFalse(line.contains("private-local-title"))
    }

    @MainActor
    func testAdapterPlanProfileRecordsOrderedConstructionPhasesWithSyntheticSong() throws {
        let sink = TestAdapterPlanProfileSink()
        let recorder = AdapterPlanProfileRecorder(
            isEnabled: true,
            clock: TestPlaybackTimingTraceClock(),
            sink: sink
        )
        let session = try XCTUnwrap(recorder.beginLifecycle("test"))

        let plan = RuntimeCMixerAdapterEventPlan.make(
            song: makeRuntimeAdapterPlaybackSong(patternIndex: 2),
            sampleRate: 100,
            profileSession: session
        )

        XCTAssertTrue(plan.generated)
        XCTAssertEqual(adapterPlanProfilePhases(in: sink.lines), [
            "order_traversal",
            "timing_frame_calculation",
            "traversal_effect_status_indexing",
            "semantic_pitch_publication",
            "event_generation",
            "pattern_row_iteration",
            "global_volume_channel_projection",
            "fine_pitch_source_eligibility",
            "playback_song_synthetic_adapter_adapt_total",
            "adapter_diagnostic_indexing",
            "adapter_event_generation",
            "adapter_semantic_event_materialization",
            "cold_event_ordering",
            "cold_event_materialization",
            "cold_category_aggregation",
            "runtime_adapter_queue_order_index",
            "event_sorting_grouping",
            "runtime_c_mixer_adapter_event_plan_make_total",
        ])
        let output = sink.lines.joined(separator: "\n")
        XCTAssertTrue(output.contains("order_count=1"))
        XCTAssertTrue(output.contains("pattern_count=1"))
        XCTAssertTrue(output.contains("row_count=2"))
        XCTAssertTrue(output.contains("planned_event_count=2"))
        XCTAssertTrue(output.contains("category_count=2"))
        XCTAssertTrue(output.contains("entry_count=2"))
        XCTAssertTrue(output.contains("index_sort_count=1"))
        XCTAssertTrue(output.contains("wide_event_sort_count=0"))
        XCTAssertTrue(output.contains("full_width_plan_copy_count=0"))
        XCTAssertTrue(output.contains("ordering_entries_precomputed=true"))
        XCTAssertTrue(output.contains("index_build_count=0"))
        XCTAssertTrue(output.contains("eligibility_query_count=0"))
        XCTAssertTrue(output.contains("semantic_pitch_capture_failures=0"))
        XCTAssertFalse(output.contains("private"))
        XCTAssertFalse(output.contains("/"))
    }

    @MainActor
    func testRuntimeAdapterEventPlanReportsDurationSecondsFromPlannedSongEndFrame() {
        let plan = RuntimeCMixerAdapterEventPlan(
            generated: true,
            sampleRate: 100,
            plannedSongEndFrame: 18_500,
            plannedEventCount: 0,
            events: [],
            categories: [],
            plan: nil
        )

        XCTAssertEqual(plan.plannedSongEndSeconds, 185)
        XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: plan.plannedSongEndSeconds), "03:05")
    }

    @MainActor
    func testRuntimeAdapterEventPlanDurationIsUnavailableWhenPlanIsInvalid() {
        let invalidSampleRatePlan = RuntimeCMixerAdapterEventPlan(
            generated: true,
            sampleRate: 0,
            plannedSongEndFrame: 18_500,
            plannedEventCount: 0,
            events: [],
            categories: [],
            plan: nil
        )
        let invalidFramePlan = RuntimeCMixerAdapterEventPlan(
            generated: true,
            sampleRate: 100,
            plannedSongEndFrame: -1,
            plannedEventCount: 0,
            events: [],
            categories: [],
            plan: nil
        )
        let unavailablePlan = RuntimeCMixerAdapterEventPlan.unavailable(sampleRate: 100)

        XCTAssertNil(invalidSampleRatePlan.plannedSongEndSeconds)
        XCTAssertNil(invalidFramePlan.plannedSongEndSeconds)
        XCTAssertNil(unavailablePlan.plannedSongEndSeconds)
        XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: unavailablePlan.plannedSongEndSeconds), "--:--")
    }

    @MainActor
    func testPlaybackEngineRecordsPlayTimingPhasesWhenEnabled() throws {
        let sink = TestPlaybackTimingTraceSink()
        let clock = TestPlaybackTimingTraceClock()
        let recorder = PlaybackTimingTraceRecorder(isEnabled: true, clock: clock, sink: sink)
        let engine = PlaybackEngine(
            audioEngine: TestPlaybackAudioOutput(),
            startsRealtimeTimer: false,
            playbackTimingRecorder: recorder
        )
        engine.load(song: makePlaybackSong(orderPatternIndices: [2], patternRowCounts: [2: 1]))
        let session = try XCTUnwrap(recorder.beginLifecycle("play"))

        engine.play(
            from: PlaybackStartContext(moduleTitle: "private title omitted", songPosition: 0, patternIndex: 2, row: 0),
            timingSession: session
        )
        session.finish(fields: [PlaybackTimingTraceField("test_finished", true)])

        let phases = timingPhases(in: sink.lines)
        XCTAssertTrue(phases.contains("playback_engine_start_position_resolution"))
        XCTAssertTrue(phases.contains("playback_engine_transient_runtime_state_reset"))
        XCTAssertTrue(phases.contains("playback_engine_enter_selected_playback_position"))
        XCTAssertTrue(phases.contains("playback_engine_restart_timer"))
        XCTAssertTrue(phases.contains("total"))
        XCTAssertFalse(sink.lines.joined(separator: "\n").contains("private title omitted"))
    }

    @MainActor
    func testPlaybackEngineLoadDefersRuntimeAdapterPlanUntilFirstPlay() throws {
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )
        let song = makeRuntimeAdapterPlaybackSong(patternIndex: 2)

        engine.load(song: song)

        XCTAssertEqual(prewarmScheduler.requests.count, 1)
        XCTAssertFalse(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 0)
        XCTAssertEqual(audioOutput.unavailablePlanConfigureCount, 1)

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertTrue(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertEqual(audioOutput.consumedContexts.count, 1)
        XCTAssertTrue(audioOutput.triggeredRequests.isEmpty)
    }

    @MainActor
    func testPlaybackEngineSecondPlayAfterStopReusesRuntimeAdapterPlan() throws {
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )
        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        let stopAllCountAfterLoad = audioOutput.stopAllCount

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.stop()
        engine.play(from: nil)

        XCTAssertTrue(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertEqual(audioOutput.stopAllCount, stopAllCountAfterLoad + 1)
        XCTAssertEqual(audioOutput.consumedContexts.count, 2)
    }

    @MainActor
    func testPlaybackEngineLoadingDifferentSongInvalidatesAndRebuildsRuntimeAdapterPlanOnNextPlay() throws {
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )
        let firstSong = makeRuntimeAdapterPlaybackSong(patternIndex: 2)
        let secondSong = makeRuntimeAdapterPlaybackSong(patternIndex: 7)

        engine.load(song: firstSong)
        engine.play(from: PlaybackStartContext(moduleTitle: "first", songPosition: 0, patternIndex: 2, row: 0))
        let firstFacts = try XCTUnwrap(audioOutput.configuredPlans.last?.plan).selectionDispatchFacts
        engine.load(song: secondSong)

        XCTAssertFalse(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertEqual(audioOutput.unavailablePlanConfigureCount, 2)

        engine.play(from: PlaybackStartContext(moduleTitle: "second", songPosition: 0, patternIndex: 7, row: 0))

        XCTAssertTrue(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 2)
        let lastContext = try XCTUnwrap(audioOutput.consumedContexts.last ?? nil)
        XCTAssertEqual(lastContext.patternIndex, 7)
        let nextFacts = try XCTUnwrap(audioOutput.configuredPlans.last?.plan).selectionDispatchFacts
        XCTAssertEqual(firstFacts.facts.first?.source.patternIndex, 2)
        XCTAssertEqual(nextFacts.facts.first?.source.patternIndex, 7)
        firstFacts.facts.withUnsafeBufferPointer { first in nextFacts.facts.withUnsafeBufferPointer {
            XCTAssertNotEqual(first.baseAddress, $0.baseAddress)
        } }
    }

    @MainActor
    func testPlaybackEngineLoadNilClearsRuntimeAdapterPlan() throws {
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )
        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        engine.load(song: nil)

        XCTAssertFalse(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertEqual(audioOutput.configuredPlans.last?.generated, false)
        XCTAssertEqual(engine.song, nil)
    }

    @MainActor
    func testPlaybackEngineSuccessfulPrewarmInstallsCachedPlanForCurrentGeneration() async throws {
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        prewarmScheduler.complete()
        await Task.yield()

        XCTAssertTrue(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertEqual(audioOutput.consumedContexts.count, 1)
    }

    @MainActor
    func testPlaybackEngineFirstPlayUsesPrewarmedPlanWhenReady() async throws {
        let sink = TestPlaybackTimingTraceSink()
        let recorder = PlaybackTimingTraceRecorder(isEnabled: true, sink: sink)
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            playbackTimingRecorder: recorder,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        prewarmScheduler.complete()
        await Task.yield()

        XCTAssertTrue(timingPhases(in: sink.lines, lifecycle: "prewarm").contains("runtime_adapter_event_plan_prewarm_scheduled"))
        XCTAssertTrue(timingPhases(in: sink.lines, lifecycle: "prewarm").contains("runtime_adapter_event_plan_prewarm_make"))
        XCTAssertTrue(timingPhases(in: sink.lines, lifecycle: "prewarm").contains("runtime_adapter_event_plan_prewarm_configure"))

        let playSession = try XCTUnwrap(recorder.beginLifecycle("play"))
        engine.play(
            from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0),
            timingSession: playSession
        )
        playSession.finish(fields: [PlaybackTimingTraceField("test_finished", true)])

        XCTAssertEqual(timingField(in: sink.lines, lifecycle: "play", phase: "runtime_adapter_event_plan_ready_for_play", key: "play_adapter_plan_mode"), "prewarmed")
        XCTAssertFalse(timingPhases(in: sink.lines, lifecycle: "play").contains("runtime_adapter_event_plan_make"))
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
    }

    @MainActor
    func testPlaybackEnginePrewarmCompletionPublishesAdapterPlanDuration() async throws {
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )
        var observedDurations = [TimeInterval]()
        engine.runtimeAdapterPlanDidUpdate = { [weak engine] in
            if let duration = engine?.runtimeAdapterPlanDurationSeconds {
                observedDurations.append(duration)
            }
        }

        engine.load(song: makeDurationPlaybackSong(patternIndex: 2))

        XCTAssertNil(engine.runtimeAdapterPlanDurationSeconds)

        prewarmScheduler.complete()
        await Task.yield()

        XCTAssertEqual(engine.runtimeAdapterPlanDurationSeconds ?? 0, 185, accuracy: 0.000_001)
        XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: engine.runtimeAdapterPlanDurationSeconds), "03:05")
        XCTAssertEqual(observedDurations.count, 1)
        XCTAssertEqual(observedDurations[0], 185, accuracy: 0.000_001)
    }

    @MainActor
    func testPlaybackEngineFirstPlayWaitsForPrewarmInProgressWithoutDuplicatePlanBuild() throws {
        let sink = TestPlaybackTimingTraceSink()
        let recorder = PlaybackTimingTraceRecorder(isEnabled: true, sink: sink)
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            playbackTimingRecorder: recorder,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        prewarmScheduler.jobs[0].waitResult = prewarmScheduler.defaultResult()
        let playSession = try XCTUnwrap(recorder.beginLifecycle("play"))
        engine.play(
            from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0),
            timingSession: playSession
        )
        playSession.finish(fields: [PlaybackTimingTraceField("test_finished", true)])

        XCTAssertEqual(prewarmScheduler.jobs[0].waitCount, 1)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertEqual(timingField(in: sink.lines, lifecycle: "play", phase: "runtime_adapter_event_plan_ready_for_play", key: "play_adapter_plan_mode"), "waited")
        XCTAssertFalse(timingPhases(in: sink.lines, lifecycle: "play").contains("runtime_adapter_event_plan_make"))

        prewarmScheduler.complete()
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
    }

    @MainActor
    func testPlaybackEngineFirstPlaySynchronousFallbackPublishesAdapterPlanDuration() throws {
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )
        var updateCount = 0
        engine.runtimeAdapterPlanDidUpdate = {
            updateCount += 1
        }

        engine.load(song: makeDurationPlaybackSong(patternIndex: 2))
        prewarmScheduler.jobs[0].unavailableResult = true
        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(prewarmScheduler.jobs[0].waitCount, 1)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertEqual(engine.runtimeAdapterPlanDurationSeconds ?? 0, 185, accuracy: 0.000_001)
        XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: engine.runtimeAdapterPlanDurationSeconds), "03:05")
        XCTAssertEqual(updateCount, 1)
    }

    @MainActor
    func testPlaybackEngineFirstPlayBuildsSynchronouslyWhenPrewarmUnavailable() throws {
        let sink = TestPlaybackTimingTraceSink()
        let recorder = PlaybackTimingTraceRecorder(isEnabled: true, sink: sink)
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            playbackTimingRecorder: recorder,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        prewarmScheduler.jobs[0].unavailableResult = true
        let playSession = try XCTUnwrap(recorder.beginLifecycle("play"))
        engine.play(
            from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0),
            timingSession: playSession
        )
        playSession.finish(fields: [PlaybackTimingTraceField("test_finished", true)])

        XCTAssertEqual(prewarmScheduler.jobs[0].waitCount, 1)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertEqual(timingField(in: sink.lines, lifecycle: "play", phase: "runtime_adapter_event_plan_ready_for_play", key: "play_adapter_plan_mode"), "sync_fallback")
        XCTAssertTrue(timingPhases(in: sink.lines, lifecycle: "play").contains("runtime_adapter_event_plan_make"))
    }

    @MainActor
    func testPlaybackEngineLoadNilCancelsPrewarmAndClearsPlan() async throws {
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        engine.load(song: nil)
        prewarmScheduler.complete()
        await Task.yield()

        XCTAssertEqual(prewarmScheduler.jobs[0].cancelCount, 1)
        XCTAssertFalse(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 0)
        XCTAssertEqual(audioOutput.configuredPlans.last?.generated, false)
    }

    @MainActor
    func testPlaybackEngineStalePrewarmResultCannotInstallIntoNewSongGeneration() async throws {
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        let staleResult = prewarmScheduler.defaultResult(at: 0)
        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 7))
        prewarmScheduler.complete(at: 0, result: staleResult)
        await Task.yield()

        XCTAssertFalse(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 0)

        prewarmScheduler.complete(at: 1)
        await Task.yield()

        XCTAssertTrue(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        engine.play(from: PlaybackStartContext(moduleTitle: "second", songPosition: 0, patternIndex: 7, row: 0))
        let lastContext = try XCTUnwrap(audioOutput.consumedContexts.last ?? nil)
        XCTAssertEqual(lastContext.patternIndex, 7)
    }

    @MainActor
    func testPlaybackEngineStopDoesNotInvalidateCachedPrewarmedPlanAndSecondPlayReusesIt() async throws {
        let sink = TestPlaybackTimingTraceSink()
        let recorder = PlaybackTimingTraceRecorder(isEnabled: true, sink: sink)
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            playbackTimingRecorder: recorder,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2))
        prewarmScheduler.complete()
        await Task.yield()
        let facts = try XCTUnwrap(audioOutput.configuredPlans.last?.plan).selectionDispatchFacts
        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.stop()

        let lineCountBeforeSecondPlay = sink.lines.count
        let secondPlaySession = try XCTUnwrap(recorder.beginLifecycle("play"))
        engine.play(from: nil, timingSession: secondPlaySession)
        secondPlaySession.finish(fields: [PlaybackTimingTraceField("test_finished", true)])
        let secondPlayLines = Array(sink.lines.dropFirst(lineCountBeforeSecondPlay))

        XCTAssertTrue(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertEqual(audioOutput.consumedContexts.count, 2)
        XCTAssertEqual(timingField(in: secondPlayLines, lifecycle: "play", phase: "runtime_adapter_event_plan_ready_for_play", key: "play_adapter_plan_mode"), "cached_reuse")
        XCTAssertFalse(timingPhases(in: secondPlayLines, lifecycle: "play").contains("runtime_adapter_event_plan_make"))
        let reused = try XCTUnwrap(audioOutput.configuredPlans.last?.plan).selectionDispatchFacts
        XCTAssertEqual(reused, facts)
        facts.facts.withUnsafeBufferPointer { original in reused.facts.withUnsafeBufferPointer {
            XCTAssertEqual(original.baseAddress, $0.baseAddress)
        } }
    }

    @MainActor
    func testPlaybackEngineStopAndPlayAfterStopKeepAdapterPlanDuration() async throws {
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: makeDurationPlaybackSong(patternIndex: 2))
        prewarmScheduler.complete()
        await Task.yield()
        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.stop()

        XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: engine.runtimeAdapterPlanDurationSeconds), "03:05")

        engine.play(from: nil)

        XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: engine.runtimeAdapterPlanDurationSeconds), "03:05")
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
    }

    @MainActor
    func testPlaybackEngineLoadClearsStaleAdapterPlanDurationUntilNewPlanIsReady() async throws {
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: makeDurationPlaybackSong(patternIndex: 2))
        prewarmScheduler.complete()
        await Task.yield()

        XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: engine.runtimeAdapterPlanDurationSeconds), "03:05")

        engine.load(song: makeDurationPlaybackSong(patternIndex: 7, rowCount: 2))

        XCTAssertNil(engine.runtimeAdapterPlanDurationSeconds)
        XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: engine.runtimeAdapterPlanDurationSeconds), "--:--")
    }

    @MainActor
    func testPlaybackEngineLoadNilClearsStaleAdapterPlanDurationForFileNew() async throws {
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: makeDurationPlaybackSong(patternIndex: 2))
        prewarmScheduler.complete()
        await Task.yield()

        XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: engine.runtimeAdapterPlanDurationSeconds), "03:05")

        engine.load(song: nil)

        XCTAssertNil(engine.runtimeAdapterPlanDurationSeconds)
        XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: engine.runtimeAdapterPlanDurationSeconds), "--:--")
    }

    @MainActor
    func testPatternLoopOffPublicFixtureNormalTraversalReachesAllOrders() throws {
        let song = try loadMultiPatternLoopBoundarySong()
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        engine.load(song: song)
        engine.play(
            from: PlaybackStartContext(moduleTitle: "fixture", songPosition: 0, patternIndex: 0, row: 0),
            loopEnabled: false,
            timingSession: nil
        )
        advanceRows(song.orders.count * 4, engine: engine, timing: song.initialTiming)

        XCTAssertTrue(Set(positions.map(\.orderIndex)).isSuperset(of: Set([0, 1, 2])))
        XCTAssertTrue(audioOutput.consumedPatternLoopRanges.allSatisfy { $0 == nil })
    }

    @MainActor
    func testPatternLoopOnFromOrderZeroWrapsWithinCurrentOrder() throws {
        let song = try loadMultiPatternLoopBoundarySong()
        let rowCount = try XCTUnwrap(song.patternsByIndex[0]?.rowCount)
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        engine.load(song: song)
        engine.play(
            from: PlaybackStartContext(moduleTitle: "fixture", songPosition: 0, patternIndex: 0, row: 0),
            loopEnabled: true,
            timingSession: nil
        )
        advanceRows(rowCount * 3, engine: engine, timing: song.initialTiming)

        XCTAssertTrue(positions.contains(PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 0)))
        XCTAssertTrue(positions.allSatisfy { $0.orderIndex == 0 && $0.patternIndex == 0 })
        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.first??.orderIndex, 0)
        XCTAssertTrue(audioOutput.triggeredRequests.isEmpty)
    }

    @MainActor
    func testPatternLoopOnFromOrderOneWrapsWithinCurrentOrder() throws {
        let song = try loadMultiPatternLoopBoundarySong()
        let rowCount = try XCTUnwrap(song.patternsByIndex[1]?.rowCount)
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        engine.load(song: song)
        engine.play(
            from: PlaybackStartContext(moduleTitle: "fixture", songPosition: 1, patternIndex: 1, row: 0),
            loopEnabled: true,
            timingSession: nil
        )
        advanceRows(rowCount * 3, engine: engine, timing: song.initialTiming)

        XCTAssertTrue(positions.contains(PlaybackPosition(orderIndex: 1, patternIndex: 1, rowIndex: 0)))
        XCTAssertTrue(positions.allSatisfy { $0.orderIndex == 1 && $0.patternIndex == 1 })
        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.first??.orderIndex, 1)
        XCTAssertTrue(audioOutput.triggeredRequests.isEmpty)
    }

    @MainActor
    func testPatternLoopDisabledAfterStopNormalTraversalResumesOnNextPlay() throws {
        let song = try loadMultiPatternLoopBoundarySong()
        let rowCount = try XCTUnwrap(song.patternsByIndex[0]?.rowCount)
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        engine.load(song: song)
        let startContext = PlaybackStartContext(moduleTitle: "fixture", songPosition: 0, patternIndex: 0, row: 0)
        engine.play(from: startContext, loopEnabled: true, timingSession: nil)
        advanceRows(rowCount + 1, engine: engine, timing: song.initialTiming)
        engine.stop()
        positions.removeAll()

        engine.play(from: startContext, loopEnabled: false, timingSession: nil)
        advanceRows(rowCount + 1, engine: engine, timing: song.initialTiming)

        XCTAssertTrue(positions.contains { $0.orderIndex == 1 && $0.patternIndex == 1 })
        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.last ?? nil, nil)
    }

    @MainActor
    func testPatternLoopDoesNotArmRuntimeSongEndStopTimer() throws {
        let song = makePlaybackSong(
            orderPatternIndices: [0],
            patternRowCounts: [0: 4],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [makePlaybackSample(pcm: [0.25], baseSampleRate: 100)], noteSampleMap: Array(repeating: 0, count: 96))],
            note: 49,
            instrument: 1,
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let startContext = PlaybackStartContext(moduleTitle: "editable", songPosition: 0, patternIndex: 0, row: 0)
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )

        engine.load(song: song)
        engine.play(from: startContext, loopEnabled: false, timingSession: nil)
        XCTAssertTrue(engine.isRuntimeCMixerSongEndStopPendingForTesting)
        engine.stop()

        engine.play(from: startContext, loopEnabled: true, timingSession: nil)

        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.last??.orderIndex, 0)
        XCTAssertFalse(engine.isRuntimeCMixerSongEndStopPendingForTesting)
        XCTAssertEqual(engine.state.mode, .playing)
    }

    @MainActor
    func testStopWhilePatternLoopedKeepsCachedRuntimeAdapterPlan() throws {
        let song = try loadMultiPatternLoopBoundarySong()
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )

        engine.load(song: song)
        engine.play(
            from: PlaybackStartContext(moduleTitle: "fixture", songPosition: 0, patternIndex: 0, row: 0),
            loopEnabled: true,
            timingSession: nil
        )
        engine.stop()

        XCTAssertTrue(audioOutput.hasRuntimeAdapterEventPlan)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.first??.orderIndex, 0)
    }

    @MainActor
    func testPlayCurrentPatternLoopForReferencedPatternUsesAdapterPlanRangeWithoutMutatingSourceSong() throws {
        let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125], baseSampleRate: 100)
        let sourceSong = makePlaybackSong(
            orderPatternIndices: [3, 7],
            patternRowsByIndex: [
                3: [makePlaybackRow(index: 0)],
                7: [
                    makePlaybackRow(index: 0, note: 53, instrument: 1),
                    makePlaybackRow(index: 1),
                ],
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let before = sourceSong
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )

        engine.load(song: sourceSong)
        engine.playCurrentPatternLoop(
            from: PlaybackStartContext(moduleTitle: "loaded", songPosition: 1, patternIndex: 7, row: 63),
            timingSession: nil
        )

        XCTAssertEqual(sourceSong, before)
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 1, patternIndex: 7, rowIndex: 0))
        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.last??.orderIndex, 1)
        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.last??.patternIndex, 7)
        XCTAssertEqual(noteTriggerNotes(in: try XCTUnwrap(audioOutput.configuredPlans.last)), [53])
        XCTAssertTrue(audioOutput.triggeredRequests.isEmpty)
    }

    @MainActor
    func testPlayCurrentPatternLoopForHiddenPatternRestoresSongAndNormalPlayAfterStop() throws {
        let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125], baseSampleRate: 100)
        let sourceSong = makePlaybackSong(
            orderPatternIndices: [3, 7],
            patternRowsByIndex: [
                3: [makePlaybackRow(index: 0, note: 49, instrument: 1)],
                7: [makePlaybackRow(index: 0, note: 51, instrument: 1)],
                42: [
                    makePlaybackRow(index: 0, note: 56, instrument: 1),
                    makePlaybackRow(index: 1),
                ],
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let before = sourceSong
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )

        engine.load(song: sourceSong)
        engine.playCurrentPatternLoop(
            from: PlaybackStartContext(moduleTitle: "loaded", songPosition: 1, patternIndex: 42, row: 9),
            timingSession: nil
        )

        XCTAssertEqual(sourceSong, before)
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 1, patternIndex: 42, rowIndex: 0))
        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.last??.orderIndex, 1)
        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.last??.patternIndex, 42)
        XCTAssertEqual(noteTriggerNotes(in: try XCTUnwrap(audioOutput.configuredPlans.last)), [56])

        engine.stop()

        XCTAssertEqual(engine.song, sourceSong)
        XCTAssertEqual(engine.currentPosition?.orderIndex, 1)
        XCTAssertEqual(engine.currentPosition?.patternIndex, 42)

        engine.play(
            from: PlaybackStartContext(moduleTitle: "loaded", songPosition: 1, patternIndex: 7, row: 0),
            loopEnabled: false,
            timingSession: nil
        )

        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 1, patternIndex: 7, rowIndex: 0))
        XCTAssertNil(audioOutput.consumedPatternLoopRanges.last ?? nil)
        XCTAssertEqual(noteTriggerNotes(in: try XCTUnwrap(audioOutput.configuredPlans.last)), [51])
    }

    @MainActor
    func testPlayCurrentPatternLoopIgnoredDuringActivePlayback() throws {
        let song = makeRuntimeAdapterPlaybackSong(patternIndex: 2)
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler()
        )

        engine.load(song: song)
        engine.play(
            from: PlaybackStartContext(moduleTitle: "loaded", songPosition: 0, patternIndex: 2, row: 0),
            loopEnabled: false,
            timingSession: nil
        )
        let consumedCountBefore = audioOutput.consumedContexts.count
        let configuredCountBefore = audioOutput.configuredPlans.count

        engine.playCurrentPatternLoop(
            from: PlaybackStartContext(moduleTitle: "loaded", songPosition: 0, patternIndex: 2, row: 0),
            timingSession: nil
        )

        XCTAssertEqual(audioOutput.consumedContexts.count, consumedCountBefore)
        XCTAssertEqual(audioOutput.configuredPlans.count, configuredCountBefore)
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0))
    }

    @MainActor
    func testEditableCurrentPatternLoopRefreshUsesIsolatedDisplayedPattern() async throws {
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125], baseSampleRate: 100)
        let initialSong = makePlaybackSong(
            orderPatternIndices: [0],
            patternRowsByIndex: [
                0: [makePlaybackRow(index: 0)],
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1),
                    makePlaybackRow(index: 2),
                ],
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let refreshedSong = makePlaybackSong(
            orderPatternIndices: [0],
            patternRowsByIndex: [
                0: [makePlaybackRow(index: 0)],
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1, note: 51, instrument: 1),
                    makePlaybackRow(index: 2),
                ],
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        )
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        engine.load(song: initialSong)
        engine.playCurrentPatternLoop(
            from: PlaybackStartContext(moduleTitle: "editable", songPosition: 0, patternIndex: 2, row: 0),
            timingSession: nil
        )
        engine.requestEditablePatternLoopRefresh(song: refreshedSong)

        XCTAssertEqual(noteTriggerNotes(in: RuntimeCMixerAdapterEventPlan.make(song: prewarmScheduler.requests.last?.song, sampleRate: 100)), [49, 51])

        prewarmScheduler.complete(at: prewarmScheduler.requests.count - 1)
        await Task.yield()
        advanceRows(3, engine: engine, timing: initialSong.initialTiming)

        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.last??.patternIndex, 2)
        XCTAssertEqual(noteTriggerNotes(in: try XCTUnwrap(audioOutput.configuredPlans.last)), [49, 51])

        engine.stop()

        XCTAssertEqual(engine.song, refreshedSong)
    }

    @MainActor
    func testActiveEditablePatternLoopRefreshInstallsFreshPlanAtLoopBoundary() async throws {
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )
        let initialSong = makeEditablePatternLoopSong(notesByRow: [0: 49])
        let refreshedSong = makeEditablePatternLoopSong(notesByRow: [0: 49, 1: 51])
        let startContext = PlaybackStartContext(moduleTitle: "editable", songPosition: 0, patternIndex: 0, row: 0)

        engine.load(song: initialSong)
        engine.play(from: startContext, loopEnabled: true, timingSession: nil)
        engine.requestEditablePatternLoopRefresh(song: refreshedSong)

        XCTAssertEqual(prewarmScheduler.requests.count, 2)
        XCTAssertEqual(noteTriggerNotes(in: RuntimeCMixerAdapterEventPlan.make(song: prewarmScheduler.requests.last?.song, sampleRate: 100)), [49, 51])

        prewarmScheduler.complete(at: 1)
        await Task.yield()

        XCTAssertTrue(engine.hasPendingEditablePatternLoopRefreshForTesting)
        XCTAssertTrue(engine.hasReadyEditablePatternLoopRefreshForTesting)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)

        advanceRows(4, engine: engine, timing: initialSong.initialTiming)

        XCTAssertEqual(engine.song, refreshedSong)
        XCTAssertFalse(engine.hasPendingEditablePatternLoopRefreshForTesting)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 2)
        XCTAssertEqual(noteTriggerNotes(in: try XCTUnwrap(audioOutput.configuredPlans.last)), [49, 51])
        XCTAssertEqual(audioOutput.consumedPatternLoopRanges.last??.orderIndex, 0)
    }

    @MainActor
    func testActiveEditablePatternLoopRefreshCoalescesToLatestSnapshot() async throws {
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )
        let initialSong = makeEditablePatternLoopSong(notesByRow: [0: 49])
        let staleSong = makeEditablePatternLoopSong(notesByRow: [0: 49, 1: 51])
        let latestSong = makeEditablePatternLoopSong(notesByRow: [0: 49, 1: 51, 2: 53])
        let startContext = PlaybackStartContext(moduleTitle: "editable", songPosition: 0, patternIndex: 0, row: 0)

        engine.load(song: initialSong)
        engine.play(from: startContext, loopEnabled: true, timingSession: nil)
        engine.requestEditablePatternLoopRefresh(song: staleSong)
        engine.requestEditablePatternLoopRefresh(song: latestSong)

        XCTAssertEqual(prewarmScheduler.requests.count, 3)
        XCTAssertEqual(prewarmScheduler.jobs[1].cancelCount, 1)

        prewarmScheduler.complete(at: 1)
        await Task.yield()
        XCTAssertFalse(engine.hasReadyEditablePatternLoopRefreshForTesting)

        prewarmScheduler.complete(at: 2)
        await Task.yield()
        XCTAssertTrue(engine.hasReadyEditablePatternLoopRefreshForTesting)

        advanceRows(4, engine: engine, timing: initialSong.initialTiming)

        XCTAssertEqual(engine.song, latestSong)
        XCTAssertEqual(noteTriggerNotes(in: try XCTUnwrap(audioOutput.configuredPlans.last)), [49, 51, 53])
    }

    @MainActor
    func testStopCancelsPendingEditablePatternLoopRefresh() async throws {
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )
        let initialSong = makeEditablePatternLoopSong(notesByRow: [0: 49])
        let refreshedSong = makeEditablePatternLoopSong(notesByRow: [0: 49, 1: 51])
        let startContext = PlaybackStartContext(moduleTitle: "editable", songPosition: 0, patternIndex: 0, row: 0)

        engine.load(song: initialSong)
        engine.play(from: startContext, loopEnabled: true, timingSession: nil)
        engine.requestEditablePatternLoopRefresh(song: refreshedSong)
        engine.stop()

        XCTAssertFalse(engine.hasPendingEditablePatternLoopRefreshForTesting)
        XCTAssertEqual(prewarmScheduler.jobs[1].cancelCount, 1)

        prewarmScheduler.complete(at: 1)
        await Task.yield()
        advanceRows(4, engine: engine, timing: initialSong.initialTiming)

        XCTAssertEqual(engine.song, initialSong)
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
        XCTAssertFalse(engine.hasPendingEditablePatternLoopRefreshForTesting)
    }

    @MainActor
    func testEditablePatternLoopRefreshIgnoredWhenLoopInactive() throws {
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let audioOutput = TestRuntimeAdapterAudioOutput(audioBufferSampleRate: 100)
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )
        let initialSong = makeEditablePatternLoopSong(notesByRow: [0: 49])
        let refreshedSong = makeEditablePatternLoopSong(notesByRow: [0: 49, 1: 51])
        let startContext = PlaybackStartContext(moduleTitle: "editable", songPosition: 0, patternIndex: 0, row: 0)

        engine.load(song: initialSong)
        engine.play(from: startContext, loopEnabled: false, timingSession: nil)
        engine.requestEditablePatternLoopRefresh(song: refreshedSong)

        XCTAssertEqual(prewarmScheduler.requests.count, 1)
        XCTAssertFalse(engine.hasPendingEditablePatternLoopRefreshForTesting)
        XCTAssertNil(audioOutput.consumedPatternLoopRanges.last ?? nil)
    }

    @MainActor
    func testPlaybackTimingTraceRecordsDeferredAdapterPlanCreationDuringPlay() throws {
        let sink = TestPlaybackTimingTraceSink()
        let clock = TestPlaybackTimingTraceClock()
        let recorder = PlaybackTimingTraceRecorder(isEnabled: true, clock: clock, sink: sink)
        let audioOutput = TestRuntimeAdapterAudioOutput()
        let prewarmScheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let engine = PlaybackEngine(
            audioEngine: audioOutput,
            startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: prewarmScheduler
        )

        let loadSession = try XCTUnwrap(recorder.beginLifecycle("load"))
        engine.load(song: makeRuntimeAdapterPlaybackSong(patternIndex: 2), timingSession: loadSession)
        prewarmScheduler.jobs[0].unavailableResult = true
        loadSession.finish(fields: [PlaybackTimingTraceField("test_finished", true)])

        XCTAssertFalse(timingPhases(in: sink.lines, lifecycle: "load").contains("runtime_adapter_event_plan_make"))
        XCTAssertFalse(timingPhases(in: sink.lines, lifecycle: "load").contains("runtime_adapter_event_plan_configure"))

        let firstPlaySession = try XCTUnwrap(recorder.beginLifecycle("play"))
        engine.play(
            from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0),
            timingSession: firstPlaySession
        )
        firstPlaySession.finish(fields: [PlaybackTimingTraceField("test_finished", true)])

        XCTAssertTrue(timingPhases(in: sink.lines, lifecycle: "play").contains("runtime_adapter_event_plan_make"))
        XCTAssertTrue(timingPhases(in: sink.lines, lifecycle: "play").contains("runtime_adapter_event_plan_configure"))

        engine.stop()
        let lineCountBeforeSecondPlay = sink.lines.count
        let secondPlaySession = try XCTUnwrap(recorder.beginLifecycle("play"))
        engine.play(from: nil, timingSession: secondPlaySession)
        secondPlaySession.finish(fields: [PlaybackTimingTraceField("test_finished", true)])
        let secondPlayLines = Array(sink.lines.dropFirst(lineCountBeforeSecondPlay))

        XCTAssertFalse(timingPhases(in: secondPlayLines, lifecycle: "play").contains("runtime_adapter_event_plan_make"))
        XCTAssertEqual(audioOutput.generatedPlanConfigureCount, 1)
    }

    @MainActor
    func testPlaybackEngineRecordsTraceForTriggeredNote() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestPlaybackTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, traceWriter: traceWriter)
        let sample = PlaybackSample(
            instrumentIndex: 1,
            sampleIndex: 0,
            pcm: Array(repeating: 0.25, count: 1024),
            volume: 1,
            relativeNote: 0,
            finetune: 0,
            baseSampleRate: 8_363
        )
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x09, effectParam: 0x02)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        let timingEvent = traceWriter.events.first { $0.decision == .observed && $0.decisionReason == "row_timing_before_effects" }
        XCTAssertEqual(timingEvent?.speed, 6)
        XCTAssertEqual(timingEvent?.bpm, 125)
        XCTAssertEqual(timingEvent?.tickDuration ?? 0, 0.02, accuracy: 0.0001)
        XCTAssertEqual(timingEvent?.rowDuration ?? 0, 0.12, accuracy: 0.0001)

        let event = traceWriter.events.first { $0.decision == .triggered }
        XCTAssertEqual(event?.tickIndex, 0)
        XCTAssertEqual(event?.orderIndex, 0)
        XCTAssertEqual(event?.patternIndex, 2)
        XCTAssertEqual(event?.rowIndex, 0)
        XCTAssertEqual(event?.tickInRow, 0)
        XCTAssertEqual(event?.channelIndex, 0)
        XCTAssertEqual(event?.startedFromDebugSeek, false)
        XCTAssertEqual(event?.noteValue, 49)
        XCTAssertEqual(event?.instrumentIndex, 1)
        XCTAssertEqual(event?.sampleIndex, 0)
        XCTAssertEqual(event?.effectCommand, "09")
        XCTAssertEqual(event?.effectParameter, "02")
        XCTAssertEqual(event?.computedVolume, 1)
        XCTAssertEqual(event?.computedPanning ?? 0, PlaybackEffectHandler.audioPanning(forXMValue: 64), accuracy: 0.0001)
        XCTAssertEqual(event?.computedPitchSemitones, 0)
        XCTAssertEqual(event?.sourceSampleRate, 8_363)
        XCTAssertEqual(event?.audioBufferSampleRate, 44_100)
        XCTAssertEqual(event?.targetFrequency ?? 0, 8_363, accuracy: 0.0001)
        XCTAssertEqual(event?.computedRate ?? 0, 8_363.0 / 44_100.0, accuracy: 0.000001)
        XCTAssertEqual(event?.rateBasis, PlaybackPitchCalculator.audioBufferSampleRateBasis)
        XCTAssertEqual(event?.loopEnabled, false)
        XCTAssertEqual(event?.sampleOffset, 512)
        XCTAssertEqual(event?.envelopeEnabled, false)
        XCTAssertEqual(event?.envelopeTick, 0)
        XCTAssertEqual(event?.envelopeValue, 1)
        XCTAssertEqual(event?.fadeoutValue, 1)
        XCTAssertEqual(event?.finalAppliedVolume, 1)
        XCTAssertEqual(event?.decisionReason, "row_note")
        XCTAssertEqual(audioOutput.triggeredRequests.count, 1)
        XCTAssertEqual(audioOutput.triggeredRequests.first?.panning ?? 0, PlaybackEffectHandler.audioPanning(forXMValue: 64), accuracy: 0.0001)
    }

    @MainActor
    func testPlaybackEngineLiveSchedulerTriggersDistinctKeymapSamplesInOrder() {
        let audioOutput = TestPlaybackAudioOutput()
        let lowSample = makePlaybackSample(
            instrumentIndex: 1, sampleIndex: 0, pcm: [0.25, -0.25],
            volume: 0.5, panning: 24, relativeNote: -2, finetune: 5
        )
        let highSample = makePlaybackSample(
            instrumentIndex: 1, sampleIndex: 1, pcm: [1, 0, -1],
            volume: 1, panning: 232, relativeNote: 7, finetune: -11
        )
        let instrument = PlaybackInstrument(
            index: 1,
            samples: [lowSample, highSample],
            noteSampleMap: Array(repeating: 0, count: 48) + Array(repeating: 1, count: 48)
        )
        let engine = PlaybackEngine(audioEngine: audioOutput, startsRealtimeTimer: false)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [2: [
                makePlaybackRow(index: 0, note: 37, instrument: 1),
                makePlaybackRow(index: 1, note: 61, instrument: 1),
            ]],
            instrumentsByIndex: [1: instrument]
        ))

        engine.play(from: PlaybackStartContext(
            moduleTitle: "keymap", songPosition: 0, patternIndex: 2, row: 0
        ))
        for _ in 0..<PlaybackTiming.xmDefault.ticksPerRow {
            engine.advanceOneTick()
        }

        XCTAssertEqual(audioOutput.triggeredRequests.map(\.sample.sampleIndex), [0, 1])
        XCTAssertEqual(audioOutput.triggeredRequests.map(\.sample.pcm), [lowSample.pcm, highSample.pcm])
        XCTAssertEqual(audioOutput.triggeredRequests.map(\.sample.panning), [24, 232])
        XCTAssertEqual(audioOutput.triggeredRequests.map(\.sample.relativeNote), [-2, 7])
        XCTAssertEqual(audioOutput.triggeredRequests.map(\.sample.finetune), [5, -11])
    }

    @MainActor
    func testPlaybackEngineStartsFromDebugOrderRowAndAnnotatesTrace() {
        let traceWriter = TestPlaybackTraceWriter()
        let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput(), traceWriter: traceWriter)
        engine.load(song: makePlaybackSong(orderPatternIndices: [2, 5], patternRowCounts: [2: 2, 5: 8]))

        engine.play(
            from: nil,
            debugStart: PlaybackDebugStartRequest(orderIndex: 1, rowIndex: 3)
        )

        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 1, patternIndex: 5, rowIndex: 3))
        let timingEvent = traceWriter.events.first { $0.decision == .observed && $0.decisionReason == "row_timing_before_effects" }
        XCTAssertEqual(timingEvent?.startedFromDebugSeek, true)
        XCTAssertEqual(timingEvent?.requestedStartOrder, 1)
        XCTAssertNil(timingEvent?.requestedStartPattern)
        XCTAssertEqual(timingEvent?.requestedStartRow, 3)
        XCTAssertNil(timingEvent?.requestedStartTick)
        XCTAssertEqual(timingEvent?.actualStartOrder, 1)
        XCTAssertEqual(timingEvent?.actualStartPattern, 5)
        XCTAssertEqual(timingEvent?.actualStartRow, 3)
        XCTAssertEqual(timingEvent?.actualStartTick, 0)
    }

    @MainActor
    func testPlaybackEngineDebugSeekCanResolvePatternIndexWithoutAutoplay() {
        let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput())
        engine.load(song: makePlaybackSong(orderPatternIndices: [2, 5, 2], patternRowCounts: [2: 4, 5: 8]))
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        let position = engine.seek(
            to: PlaybackDebugStartRequest(patternIndex: 5, rowIndex: 6),
            autoplay: false
        )

        XCTAssertEqual(position, PlaybackPosition(orderIndex: 1, patternIndex: 5, rowIndex: 6))
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 1, patternIndex: 5, rowIndex: 6))
        XCTAssertEqual(engine.state.mode, .stopped)
        XCTAssertEqual(positions, [PlaybackPosition(orderIndex: 1, patternIndex: 5, rowIndex: 6)])
    }

    @MainActor
    func testPlaybackEngineDebugSeekWhilePlayingResetsStateAndCanStartAtTick() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestPlaybackTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, traceWriter: traceWriter)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2, 5],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1)],
                5: [makePlaybackRow(index: 0, note: 53, instrument: 1, effectType: 0x0E, effectParam: 0xC2)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            initialTiming: PlaybackTiming(speed: 4, bpm: 125)
        ))

        engine.play(from: nil)
        _ = engine.seek(
            to: PlaybackDebugStartRequest(orderIndex: 1, rowIndex: 0, tickInRow: 2),
            autoplay: true
        )

        XCTAssertEqual(audioOutput.stopAllCount, 1)
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 1, patternIndex: 5, rowIndex: 0))
        XCTAssertTrue(audioOutput.stoppedChannels.contains(0))
        let debugTickEvent = traceWriter.events.last { $0.startedFromDebugSeek && $0.tickInRow == 2 }
        XCTAssertEqual(debugTickEvent?.requestedStartOrder, 1)
        XCTAssertEqual(debugTickEvent?.requestedStartRow, 0)
        XCTAssertEqual(debugTickEvent?.requestedStartTick, 2)
        XCTAssertEqual(debugTickEvent?.actualStartOrder, 1)
        XCTAssertEqual(debugTickEvent?.actualStartPattern, 5)
        XCTAssertEqual(debugTickEvent?.actualStartRow, 0)
        XCTAssertEqual(debugTickEvent?.actualStartTick, 2)
    }

    @MainActor
    func testPlaybackEngineRecordsTraceForDelayCutAndRetriggerDecisions() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestPlaybackTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, traceWriter: traceWriter)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0xD2),
                    makePlaybackRow(index: 1, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0xC1),
                    makePlaybackRow(index: 2, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0x92)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 3, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertTrue(traceWriter.events.contains { $0.decision == .delayed && $0.decisionReason == "note_delay" })
        XCTAssertTrue(traceWriter.events.contains { $0.decision == .cut && $0.decisionReason == "note_cut" })
        XCTAssertTrue(traceWriter.events.contains { $0.decision == .retriggered && $0.decisionReason == "retrigger_interval" })
    }

    @MainActor
    func testPlaybackEngineAppliesVolumeColumnSetVolume() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestPlaybackTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, traceWriter: traceWriter)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0x3D)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(audioOutput.triggeredRequests.first?.volumeScale ?? 0, Float(45) / 64.0, accuracy: 0.0001)
        let event = traceWriter.events.first { $0.decision == .triggered }
        XCTAssertEqual(event?.rawVolumeColumn, "3D")
        XCTAssertEqual(event?.decodedVolumeColumnCommand, "setVolume")
        XCTAssertEqual(event?.volumeColumnApplied, true)
        XCTAssertEqual(event?.volumeColumnVolume, 45)
        XCTAssertEqual(event?.computedVolume ?? 0, Float(45) / 64.0, accuracy: 0.0001)
        XCTAssertEqual(event?.finalAppliedVolume ?? 0, Float(45) / 64.0, accuracy: 0.0001)
    }

    @MainActor
    func testPlaybackEngineMapsVolumeColumnPanning() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestPlaybackTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, traceWriter: traceWriter)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1, volumeColumn: 0xCC)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(audioOutput.triggeredRequests.first?.panning ?? 0, PlaybackEffectHandler.audioPanning(forXMValue: 192), accuracy: 0.0001)
        let event = traceWriter.events.first { $0.decision == .triggered }
        XCTAssertEqual(event?.rawVolumeColumn, "CC")
        XCTAssertEqual(event?.decodedVolumeColumnCommand, "setPanning")
        XCTAssertEqual(event?.volumeColumnApplied, true)
        XCTAssertEqual(event?.volumeColumnPanning, 192)
        XCTAssertEqual(event?.computedPanning ?? 0, PlaybackEffectHandler.audioPanning(forXMValue: 192), accuracy: 0.0001)
    }

    func testPlaybackEngineStartsPlayingFromContext() {
        let engine = TestPlaybackEngine()
        let context = TestPlaybackStartContext(moduleTitle: "example", songPosition: 3, patternIndex: 2, row: 16)

        engine.play(from: context)

        XCTAssertEqual(engine.state, TestPlaybackState(mode: .playing, context: context))
    }

    func testPlaybackEngineStopsAndClearsContext() {
        let engine = TestPlaybackEngine()
        engine.play(from: TestPlaybackStartContext(moduleTitle: "example", songPosition: 3, patternIndex: 2, row: 16))

        engine.stop()

        XCTAssertEqual(engine.state, .stopped)
    }

    func testPlaybackEnginePausePreservesContext() {
        let engine = TestPlaybackEngine()
        let context = TestPlaybackStartContext(moduleTitle: "example", songPosition: 3, patternIndex: 2, row: 16)
        engine.play(from: context)

        engine.pause()

        XCTAssertEqual(engine.state, TestPlaybackState(mode: .paused, context: context))
    }

    @MainActor
    func testPlaybackEngineIgnoresPlayWhileAlreadyPlaying() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 4],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            note: 49,
            instrument: 1
        ))
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        let firstContext = PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0)
        let secondContext = PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 2)
        engine.play(from: firstContext)
        engine.play(from: secondContext)

        XCTAssertEqual(engine.state, PlaybackState(mode: .playing, context: firstContext))
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0))
        XCTAssertEqual(positions, [PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0)])
        XCTAssertEqual(audioOutput.triggeredRequests.count, 1)
    }

    @MainActor
    func testPlaybackEngineStopPreservesAdvancedPositionAndDoesNotResetToSongStart() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, runtimeCMixerTraceWriter: traceWriter)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2, 3],
            patternRowCounts: [2: 2, 3: 4],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.stop()

        let preserved = PlaybackPosition(orderIndex: 1, patternIndex: 3, rowIndex: 1)
        XCTAssertEqual(engine.state, .stopped)
        XCTAssertEqual(engine.currentPosition, preserved)
        XCTAssertNotEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0))
        XCTAssertEqual(audioOutput.stopAllCount, 1)

        let stopEvent = traceWriter.events.last { $0.runtimeAction == "stop" }
        XCTAssertEqual(stopEvent?.runtimeAudioBackend, "c_mixer")
        XCTAssertEqual(stopEvent?.previousOrderIndex, 1)
        XCTAssertEqual(stopEvent?.previousPatternIndex, 3)
        XCTAssertEqual(stopEvent?.previousRowIndex, 1)
        XCTAssertEqual(stopEvent?.nextOrderIndex, 1)
        XCTAssertEqual(stopEvent?.nextPatternIndex, 3)
        XCTAssertEqual(stopEvent?.nextRowIndex, 1)
        XCTAssertEqual(stopEvent?.reason, "transport_stop_preserve_position")
    }

    @MainActor
    func testPlaybackEngineReportsPlannedSongEndStopSeparatelyFromManualStop() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, runtimeCMixerTraceWriter: traceWriter)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 1],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()

        XCTAssertEqual(engine.state, .stopped)
        XCTAssertEqual(audioOutput.stopAllCount, 1)
        let stopEvent = traceWriter.events.last { $0.runtimeAction == "stop" }
        XCTAssertEqual(stopEvent?.reason, "planned_song_end")
    }

    @MainActor
    func testPlaybackEnginePlayAfterStopStartsFromPreservedPosition() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 64), baseSampleRate: 44_100)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 4],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            note: 49,
            instrument: 1,
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.stop()
        let preserved = PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 2)
        XCTAssertEqual(engine.currentPosition, preserved)

        engine.play(from: nil)

        XCTAssertEqual(engine.state.mode, .playing)
        XCTAssertEqual(engine.currentPosition, preserved)
        XCTAssertEqual(audioOutput.triggeredRequests.count, 4)
    }

    @MainActor
    func testPlaybackEngineSpacebarToggleStopsAndPreservesPosition() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, runtimeCMixerTraceWriter: traceWriter)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 4],
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 1))
        engine.advanceOneTick()
        engine.togglePlayStop(from: nil)

        let preserved = PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 2)
        XCTAssertEqual(engine.state, .stopped)
        XCTAssertEqual(engine.currentPosition, preserved)
        XCTAssertEqual(audioOutput.stopAllCount, 1)
        XCTAssertEqual(traceWriter.events.last { $0.runtimeAction == "spacebarStop" }?.nextRowIndex, 2)
    }

    @MainActor
    func testPlaybackEngineSpacebarToggleStartsFromPreservedPosition() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestRuntimeCMixerTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, runtimeCMixerTraceWriter: traceWriter)
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 64), baseSampleRate: 44_100)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 4],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            note: 49,
            instrument: 1,
            initialTiming: PlaybackTiming(speed: 1, bpm: 25)
        ))
        let preservedContext = PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 2)
        engine.play(from: preservedContext)
        engine.stop()

        engine.togglePlayStop(from: nil)

        XCTAssertEqual(engine.state.mode, .playing)
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 2))
        XCTAssertEqual(traceWriter.events.last { $0.runtimeAction == "spacebarPlay" }?.nextRowIndex, 2)
        XCTAssertEqual(audioOutput.triggeredRequests.count, 2)
    }

    @MainActor
    func testPlaybackEngineStopIsIdempotentAfterPlayback() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        engine.load(song: makePlaybackSong(orderPatternIndices: [2], patternRowCounts: [2: 4]))
        var stopNotificationCount = 0
        engine.playbackDidStop = { stopNotificationCount += 1 }

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.stop()
        engine.stop()

        XCTAssertEqual(engine.state, .stopped)
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0))
        XCTAssertEqual(stopNotificationCount, 1)
        XCTAssertEqual(audioOutput.stopAllCount, 1)
    }

    @MainActor
    func testPlaybackEngineLoadWhilePlayingStopsAndReplacesSong() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let firstSong = makePlaybackSong(orderPatternIndices: [2], patternRowCounts: [2: 4])
        let secondSong = makePlaybackSong(orderPatternIndices: [7], patternRowCounts: [7: 8])
        var stopNotificationCount = 0
        engine.playbackDidStop = { stopNotificationCount += 1 }

        engine.load(song: firstSong)
        engine.play(from: PlaybackStartContext(moduleTitle: "first", songPosition: 0, patternIndex: 2, row: 0))
        engine.load(song: secondSong)

        XCTAssertEqual(engine.state, .stopped)
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 7, rowIndex: 0))
        XCTAssertEqual(stopNotificationCount, 0)
        XCTAssertEqual(audioOutput.resetCount, 2)
    }

    @MainActor
    func testPlaybackEngineToggleStartsThroughPlaybackPath() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        engine.load(song: makePlaybackSong(orderPatternIndices: [2], patternRowCounts: [2: 4]))
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        engine.togglePlayPause(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 1))

        XCTAssertEqual(engine.state, PlaybackState(mode: .playing, context: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 1)))
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1))
        XCTAssertEqual(positions, [PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1)])
    }

    @MainActor
    func testPlaybackEngineAppliesFxxTimingOnRowEntry() {
        let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput())
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowCounts: [2: 2],
            effectType: 0x0F,
            effectParam: 0x03
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(engine.timing, PlaybackTiming(speed: 3, bpm: 125))
    }

    @MainActor
    func testPlaybackEngineUsesSongInitialTimingFromXMHeader() {
        let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput())
        let song = makePlaybackSong(orderPatternIndices: [2], patternRowCounts: [2: 2], initialTiming: PlaybackTiming(speed: 2, bpm: 183))

        engine.load(song: song)

        XCTAssertEqual(engine.timing, PlaybackTiming(speed: 2, bpm: 183))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(engine.timing, PlaybackTiming(speed: 2, bpm: 183))
    }

    @MainActor
    func testPlaybackEngineDistinguishesFxxSpeedAndBPM() {
        let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput())
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, effectType: 0x0F, effectParam: 0x03),
                    makePlaybackRow(index: 1, effectType: 0x0F, effectParam: 0x7D),
                    makePlaybackRow(index: 2)
                ]
            ],
            initialTiming: PlaybackTiming(speed: 6, bpm: 183)
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        XCTAssertEqual(engine.timing, PlaybackTiming(speed: 3, bpm: 183))
        XCTAssertEqual(engine.observedPlaybackTiming, .init(speed: 3, bpm: 183))

        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1))
        XCTAssertEqual(engine.timing, PlaybackTiming(speed: 3, bpm: 125))
        XCTAssertEqual(engine.observedPlaybackTiming, .init(speed: 3, bpm: 125))
        engine.stop()
        XCTAssertNil(engine.observedPlaybackTiming)
    }

    @MainActor
    func testPlaybackEngineAppliesBxxPositionJumpOnNextRowAdvance() {
        let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput())
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2, 3, 4],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, effectType: 0x0B, effectParam: 0x02)],
                3: [makePlaybackRow(index: 0)],
                4: [makePlaybackRow(index: 0)]
            ]
        ))
        engine.configureTiming(PlaybackTiming(speed: 1, bpm: 125))
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()

        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 2, patternIndex: 4, rowIndex: 0))
        XCTAssertEqual(positions, [
            PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0),
            PlaybackPosition(orderIndex: 2, patternIndex: 4, rowIndex: 0)
        ])
    }

    @MainActor
    func testPlaybackEngineIgnoresOutOfBoundsBxxPositionJump() {
        let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput())
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2, 3],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, effectType: 0x0B, effectParam: 0x7F)],
                3: [makePlaybackRow(index: 0)]
            ]
        ))
        engine.configureTiming(PlaybackTiming(speed: 1, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()

        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 1, patternIndex: 3, rowIndex: 0))
    }

    @MainActor
    func testPlaybackEngineAppliesDxxPatternBreakOnNextRowAdvance() {
        let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput())
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2, 3],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, effectType: 0x0D, effectParam: 0x02)],
                3: [
                    makePlaybackRow(index: 0),
                    makePlaybackRow(index: 1),
                    makePlaybackRow(index: 2),
                    makePlaybackRow(index: 3)
                ]
            ]
        ))
        engine.configureTiming(PlaybackTiming(speed: 1, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()

        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 1, patternIndex: 3, rowIndex: 2))
    }

    @MainActor
    func testPlaybackEngineAppliesCxxVolumeToTriggeredVoice() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0C, effectParam: 0x20)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(audioOutput.triggeredRequests.first?.volumeScale, 0.5)
    }

    @MainActor
    func testPlaybackEngineApplies8xxPanningToTriggeredVoiceAndTrace() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestPlaybackTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, traceWriter: traceWriter)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x08, effectParam: 0xFF)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(audioOutput.triggeredRequests.first?.panning ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(traceWriter.events.first { $0.decision == .triggered }?.computedPanning ?? 0, 1.0, accuracy: 0.0001)
    }

    @MainActor
    func testPlaybackEngineUsesConservativeDefaultChannelPanning() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    PlaybackRow(
                        index: 0,
                        cells: [
                            PlaybackCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
                            PlaybackCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
                            PlaybackCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0),
                            PlaybackCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 0, effectParam: 0)
                        ]
                    )
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(
            audioOutput.triggeredRequests.map(\.panning),
            [
                PlaybackEffectHandler.audioPanning(forXMValue: 64),
                PlaybackEffectHandler.audioPanning(forXMValue: 191),
                PlaybackEffectHandler.audioPanning(forXMValue: 191),
                PlaybackEffectHandler.audioPanning(forXMValue: 64)
            ]
        )
    }

    @MainActor
    func testPlaybackEngineAppliesGxxGlobalVolumeToTriggeredVoice() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x10, effectParam: 0x20)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(audioOutput.triggeredRequests.first?.volumeScale, 0.5)
    }

    @MainActor
    func testPlaybackEngineAppliesArpeggioAcrossTicks() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x00, effectParam: 0x37),
                    makePlaybackRow(index: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 4, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertEqual(audioOutput.updatedControls.suffix(3).map { $0.controls.pitchOffsetSemitones }, [3, 7, 0])
    }

    @MainActor
    func testPlaybackEngineAppliesVolumeAndPitchSlidesAcrossTicks() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0C, effectParam: 0x20),
                    makePlaybackRow(index: 1, effectType: 0x0A, effectParam: 0x20),
                    makePlaybackRow(index: 2, effectType: 0x01, effectParam: 0x08),
                    makePlaybackRow(index: 3)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 2, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertTrue(audioOutput.updatedControls.contains { $0.channel == 0 && abs($0.controls.volumeScale - 0.53125) < 0.0001 })
        XCTAssertTrue(audioOutput.updatedControls.contains { $0.channel == 0 && abs($0.controls.pitchOffsetSemitones - 0.125) < 0.0001 })
    }

    @MainActor
    func testPlaybackEngineAppliesPxyPanningSlideAcrossTicks() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x08, effectParam: 0x80),
                    makePlaybackRow(index: 1, effectType: 0x19, effectParam: 0x20),
                    makePlaybackRow(index: 2)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 2, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertTrue(audioOutput.updatedControls.contains {
            $0.channel == 0 && abs($0.controls.panning - PlaybackEffectHandler.audioPanning(forXMValue: 130)) < 0.0001
        })
    }

    @MainActor
    func testPlaybackEngineAppliesTonePortamentoWithoutRetriggeringSample() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1, note: 53, instrument: 1, effectType: 0x03, effectParam: 0x10),
                    makePlaybackRow(index: 2)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 2, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertEqual(audioOutput.triggeredRequests.count, 1)
        XCTAssertTrue(audioOutput.updatedControls.contains { $0.channel == 0 && abs($0.controls.pitchOffsetSemitones - 0.25) < 0.0001 })
    }

    @MainActor
    func testPlaybackEngineAppliesVibratoAcrossTicks() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x04, effectParam: 0x48),
                    makePlaybackRow(index: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 3, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()

        let vibratoOffsets = audioOutput.updatedControls.map { $0.controls.pitchOffsetSemitones }.filter { abs($0) > 0.0001 }
        XCTAssertFalse(vibratoOffsets.isEmpty)
    }

    @MainActor
    func testPlaybackEngineAppliesTremoloAcrossTicks() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0C, effectParam: 0x20),
                    makePlaybackRow(index: 1, effectType: 0x07, effectParam: 0x48),
                    makePlaybackRow(index: 2)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 2, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertTrue(audioOutput.updatedControls.contains { $0.channel == 0 && $0.controls.volumeScale > 0.5 && $0.controls.volumeScale < 1.0 })
    }

    @MainActor
    func testPlaybackEngineAppliesHxyGlobalVolumeSlideAcrossTicks() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x10, effectParam: 0x20),
                    makePlaybackRow(index: 1, effectType: 0x11, effectParam: 0x10),
                    makePlaybackRow(index: 2)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 2, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertTrue(audioOutput.updatedControls.contains { $0.channel == 0 && abs($0.controls.volumeScale - 0.515625) < 0.0001 })
    }

    @MainActor
    func testPlaybackEngineAppliesVolumeEnvelopeToActiveVoice() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestPlaybackTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, traceWriter: traceWriter)
        let envelope = PlaybackVolumeEnvelope(
            enabled: true,
            points: [
                PlaybackEnvelopePoint(tick: 0, value: 64),
                PlaybackEnvelopePoint(tick: 1, value: 32)
            ],
            sustainPointIndex: nil,
            loopStartPointIndex: nil,
            loopEndPointIndex: nil,
            typeFlags: 0x01,
            fadeout: 0
        )
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 0.5, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], volumeEnvelope: envelope, noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 3, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()

        XCTAssertEqual(audioOutput.triggeredRequests.first?.volumeScale ?? 0, 1, accuracy: 0.0001)
        XCTAssertTrue(audioOutput.updatedControls.contains { $0.channel == 0 && abs($0.controls.volumeScale - 0.5) < 0.0001 })
        let updatedEvent = traceWriter.events.first { $0.decision == .updated && $0.envelopeTick == 1 }
        XCTAssertEqual(updatedEvent?.envelopeEnabled, true)
        XCTAssertEqual(updatedEvent?.envelopeValue ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(updatedEvent?.finalAppliedVolume ?? 0, 0.25, accuracy: 0.0001)
    }

    @MainActor
    func testPlaybackEngineAppliesFadeoutAfterKeyOff() {
        let audioOutput = TestPlaybackAudioOutput()
        let traceWriter = TestPlaybackTraceWriter()
        let engine = PlaybackEngine(audioEngine: audioOutput, traceWriter: traceWriter)
        let envelope = PlaybackVolumeEnvelope(
            enabled: false,
            points: [],
            sustainPointIndex: nil,
            loopStartPointIndex: nil,
            loopEndPointIndex: nil,
            typeFlags: 0,
            fadeout: 32_768
        )
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1),
                    makePlaybackRow(index: 1, note: 97),
                    makePlaybackRow(index: 2)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], volumeEnvelope: envelope, noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 2, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertTrue(traceWriter.events.contains { $0.decisionReason == "key_off" && $0.noteValue == 97 })
        XCTAssertTrue(audioOutput.updatedControls.contains { $0.channel == 0 && abs($0.controls.volumeScale - 0.5) < 0.0001 })
        XCTAssertTrue(traceWriter.events.contains { $0.fadeoutValue.map { abs($0 - 0.5) < 0.0001 } ?? false })
    }

    @MainActor
    func testPlaybackEngineAppliesSampleOffsetToTriggeredVoice() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: Array(repeating: 0.25, count: 1024), volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x09, effectParam: 0x02)]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))

        XCTAssertEqual(audioOutput.triggeredRequests.first?.sampleStartOffset, 512)
    }

    @MainActor
    func testPlaybackEngineRetriggersCurrentVoiceOnConfiguredTicks() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0x92),
                    makePlaybackRow(index: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 4, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertEqual(audioOutput.triggeredRequests.map(\.note), [49, 49])
    }

    @MainActor
    func testPlaybackEngineCutsNoteOnConfiguredTick() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0xC2),
                    makePlaybackRow(index: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 4, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertEqual(audioOutput.triggeredRequests.count, 1)
        XCTAssertEqual(audioOutput.stoppedChannels, [0])
    }

    @MainActor
    func testPlaybackEngineDelaysNoteUntilConfiguredTick() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0xD2),
                    makePlaybackRow(index: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 4, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        XCTAssertTrue(audioOutput.triggeredRequests.isEmpty)

        engine.advanceOneTick()
        XCTAssertTrue(audioOutput.triggeredRequests.isEmpty)

        engine.advanceOneTick()
        XCTAssertEqual(audioOutput.triggeredRequests.map(\.note), [49])
    }

    @MainActor
    func testPlaybackEngineSkipsNoteDelayBeyondCurrentRowSpeed() {
        let audioOutput = TestPlaybackAudioOutput()
        let engine = PlaybackEngine(audioEngine: audioOutput)
        let sample = PlaybackSample(instrumentIndex: 1, sampleIndex: 0, pcm: [0.25], volume: 1, relativeNote: 0, finetune: 0, baseSampleRate: 8_363)
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 0x0E, effectParam: 0xD3),
                    makePlaybackRow(index: 1)
                ]
            ],
            instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
        ))
        engine.configureTiming(PlaybackTiming(speed: 2, bpm: 125))

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        engine.advanceOneTick()
        engine.advanceOneTick()

        XCTAssertTrue(audioOutput.triggeredRequests.isEmpty)
    }

    @MainActor
    func testPatternDelayTimerUsesLastChannelIncludingEE0Cancellation() {
        for parameters: [UInt8] in [[0xE2, 0xE0], [0xE0, 0xE2], [0xE2, 0xE1]] {
            let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput(), startsRealtimeTimer: false)
            let row = PlaybackRow(index: 0, cells: parameters.map {
                PlaybackCell(note: 0, instrument: 0, volumeColumn: 0, effectType: 14, effectParam: $0)
            })
            engine.load(song: makePlaybackSong(orderPatternIndices: [2],
                patternRowsByIndex: [2: [row, makePlaybackRow(index: 1)]]))
            engine.configureTiming(PlaybackTiming(speed: 2, bpm: 125))
            engine.play(from: PlaybackStartContext(moduleTitle: "original-delay-control",
                songPosition: 0, patternIndex: 2, row: 0))
            let count = 2 * (Int(parameters.last! & 15) + 1)
            for _ in 0..<(count - 1) { engine.advanceOneTick() }
            XCTAssertEqual(engine.currentPosition?.rowIndex, 0)
            engine.advanceOneTick()
            XCTAssertEqual(engine.currentPosition?.rowIndex, 1)
            engine.stop()
        }
    }

    @MainActor
    func testPlaybackEngineAppliesPatternDelayBeforeAdvancingRows() {
        let engine = PlaybackEngine(audioEngine: TestPlaybackAudioOutput())
        engine.load(song: makePlaybackSong(
            orderPatternIndices: [2],
            patternRowsByIndex: [
                2: [
                    makePlaybackRow(index: 0, effectType: 0x0E, effectParam: 0xE2),
                    makePlaybackRow(index: 1)
                ]
            ]
        ))
        engine.configureTiming(PlaybackTiming(speed: 2, bpm: 125))
        var positions = [PlaybackPosition]()
        engine.positionDidChange = { positions.append($0) }

        engine.play(from: PlaybackStartContext(moduleTitle: "example", songPosition: 0, patternIndex: 2, row: 0))
        for _ in 0..<5 {
            engine.advanceOneTick()
        }
        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0))

        engine.advanceOneTick()

        XCTAssertEqual(engine.currentPosition, PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1))
        XCTAssertEqual(positions, [
            PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 0),
            PlaybackPosition(orderIndex: 0, patternIndex: 2, rowIndex: 1)
        ])
    }
}

@MainActor
private func makeAdmissionFailurePlayback(
    rowCount: Int = 2,
    loopEnabled: Bool = false,
    environment: [String: String] = [:]
) -> (PlaybackEngine, RuntimeCMixerAudioEngine, PlaybackSample) {
    let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 4_096), baseSampleRate: 44_100)
    let audio = RuntimeCMixerAudioEngine(
        callbackDiagnostics: .init(minimalCallbackMode: true, outputBufferVerificationEnabled: false),
        startsOutputHostOnDemand: false
    )
    let engine = PlaybackEngine(audioEngine: audio, startsRealtimeTimer: false,
        runtimeAdapterPlanPrewarmScheduler: TestRuntimeAdapterPlanPrewarmScheduler(), environment: environment)
    engine.load(song: makePlaybackSong(
        orderPatternIndices: [0], patternRowCounts: [0: rowCount],
        instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
        note: 49, instrument: 1, initialTiming: PlaybackTiming(speed: 1, bpm: 125)
    ))
    engine.play(from: nil, loopEnabled: loopEnabled, timingSession: nil)
    _ = audio.renderForTesting(frameCount: 1)
    return (engine, audio, sample)
}

@MainActor
private func exhaustRuntimeAdmissionCapacity(_ audio: RuntimeCMixerAudioEngine, sample: PlaybackSample) {
    for channel in 1...256 {
        audio.trigger(AudioVoiceRequest(sample: sample, note: 49, channel: channel))
    }
    XCTAssertEqual(audio.snapshotForTesting().loadedVoiceCount, 256)
}

@MainActor
private final class QuiescingAdmissionFailureAudioOutput: PlaybackAudioOutput, RuntimeCMixerAdmissionFailureConsuming {
    let audioBufferSampleRate = 44_100.0
    var armed = false
    var stopCount = 0
    func trigger(_ request: AudioVoiceRequest) {}
    func update(channel: Int, controls: AudioChannelControls) {}
    func stop(channel: Int) {}
    func stopAll() { stopCount += 1; armed = false }
    func reset() { armed = false }
    func consumeRuntimeAdmissionFailure() -> RuntimeCMixerAdmissionFault? { nil }
    func quiesceOutputAndConsumeAdmissionFailure() -> RuntimeCMixerAdmissionFault? {
        guard armed else { return nil }
        armed = false
        return RuntimeCMixerAdmissionFault(generation: 1, reason: .voiceCapacity, plannedFrame: 0, actualFrame: 0,
            eventID: 256, eventIndex: 256, channel: 0, order: 0, pattern: 0, row: 0, loaded: 256, active: 256, ramping: 0)
    }
}

private final class TestPlaybackTimingTraceClock: PlaybackTimingTraceClock, AdapterPlanProfileClock {
    private var currentNanoseconds: UInt64 = 0

    func nowNanoseconds() -> UInt64 {
        currentNanoseconds
    }

    func advance(milliseconds: Double) {
        currentNanoseconds += UInt64((milliseconds * 1_000_000).rounded())
    }
}

@MainActor
private final class TestPlaybackTimingTraceSink: PlaybackTimingTraceSinking {
    private(set) var lines = [String]()

    func writePlaybackTimingTraceLine(_ line: String) {
        lines.append(line)
    }
}

private final class TestAdapterPlanProfileSink: AdapterPlanProfileSinking {
    private(set) var lines = [String]()

    func writeAdapterPlanProfileLine(_ line: String) {
        lines.append(line)
    }
}

private func timingPhases(in lines: [String]) -> [String] {
    lines.compactMap { line in
        line.split(separator: " ").first { $0.hasPrefix("phase=") }?.dropFirst("phase=".count).description
    }
}

private func adapterPlanProfilePhases(in lines: [String]) -> [String] {
    lines.compactMap { line in
        line.split(separator: " ").first { $0.hasPrefix("phase=") }?.dropFirst("phase=".count).description
    }
}

private func timingPhases(in lines: [String], lifecycle: String) -> [String] {
    timingPhases(in: lines.filter { $0.contains("lifecycle=\(lifecycle)") })
}

private func timingField(in lines: [String], lifecycle: String, phase: String, key: String) -> String? {
    lines.reversed().compactMap { line -> String? in
        guard line.contains("lifecycle=\(lifecycle)"),
              line.contains("phase=\(phase)") else {
            return nil
        }
        return line.split(separator: " ").first { $0.hasPrefix("\(key)=") }?
            .dropFirst(key.count + 1)
            .description
    }.first
}

private func loadMultiPatternLoopBoundarySong() throws -> PlaybackSong {
    let fixtureURL = try referenceXMFixtureURL("generated/multi-pattern-loop-boundary.xm")
    let metadata = try ModuleMetadataLoader().load(fromPath: fixtureURL.path)
    return try PlaybackSongBuilder.build(from: metadata, modulePath: fixtureURL.path)
}

private func referenceXMFixtureURL(_ relativePath: String) throws -> URL {
    let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let url = root.appendingPathComponent("tests/reference-xm").appendingPathComponent(relativePath)
    guard FileManager.default.fileExists(atPath: url.path) else {
        throw NSError(
            domain: "VoodooTrackerXTests",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Missing reference XM fixture at \(url.path)"]
        )
    }
    return url
}

@MainActor
private func advanceRows(_ rowCount: Int, engine: PlaybackEngine, timing: PlaybackTiming) {
    for _ in 0..<(max(0, rowCount) * timing.ticksPerRow) {
        engine.advanceOneTick()
    }
}

/// Public two-row XM: C-4/I01/A4, then E-4/B8/303; all modulation metadata is neutral.
private func prewarmStackXM(linear: Bool, bx: Bool, tone: Bool) -> Data {
    // Fixed XM 1.04 headers keep the exact 96-entry sample-0 map and silent second channel.
    var bytes = [UInt8](repeating: 0, count: 1_180)
    func put(_ value: UInt32, at offset: Int, width: Int = 2) {
        for index in 0..<width { bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (index * 8)) }
    }
    bytes.replaceSubrange(0..<17, with: "Extended Module: ".utf8)
    bytes.replaceSubrange(17..<37, with: "Prewarm stack test  ".utf8)
    bytes[37] = 0x1A
    bytes.replaceSubrange(38..<58, with: "VTX public synthetic".utf8)
    put(0x0104, at: 58); put(276, at: 60, width: 4)
    put(1, at: 64); put(2, at: 68); put(1, at: 70); put(1, at: 72)
    put(linear ? 1 : 0, at: 74); put(6, at: 76); put(125, at: 78)
    put(9, at: 336, width: 4); put(2, at: 341); put(20, at: 343)
    bytes.replaceSubrange(345..<350, with: [49, 1, 0xA4, 0, 0])
    bytes.replaceSubrange(355..<360, with: [53, 0, bx ? 0xB8 : 0, tone ? 3 : 0, tone ? 3 : 0])
    put(263, at: 365, width: 4); put(1, at: 392); put(40, at: 394, width: 4)
    put(512, at: 628, width: 4); put(512, at: 636, width: 4)
    bytes[640] = 32; bytes[642] = 0x11; bytes[643] = 128
    var previous = 0
    for frame in 0..<256 {
        let value = Int((8_192 * sin(2 * Double.pi * Double(frame) / 16)).rounded())
        put(UInt32(UInt16(truncatingIfNeeded: value - previous)), at: 668 + frame * 2)
        previous = value
    }
    return Data(bytes)
}

private func makeRuntimeAdapterPlaybackSong(patternIndex: Int, usesLinearFrequencyTable: Bool = true) -> PlaybackSong {
    let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125], baseSampleRate: 100)
    return makePlaybackSong(
        orderPatternIndices: [patternIndex],
        patternRowsByIndex: [
            patternIndex: [
                makePlaybackRow(index: 0, note: 49, instrument: 1),
                makePlaybackRow(index: 1)
            ]
        ],
        instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
        initialTiming: PlaybackTiming(speed: 1, bpm: 250),
        usesLinearFrequencyTable: usesLinearFrequencyTable
    )
}

private func makeEditablePatternLoopSong(notesByRow: [Int: UInt8], rowCount: Int = 4) -> PlaybackSong {
    let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125], baseSampleRate: 100)
    let rows = (0..<rowCount).map { rowIndex in
        makePlaybackRow(
            index: rowIndex,
            note: notesByRow[rowIndex] ?? 0,
            instrument: notesByRow[rowIndex] == nil ? 0 : 1
        )
    }
    return makePlaybackSong(
        orderPatternIndices: [0],
        patternRowsByIndex: [0: rows],
        instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
        initialTiming: PlaybackTiming(speed: 1, bpm: 25)
    )
}

private func noteTriggerNotes(in plan: RuntimeCMixerAdapterEventPlan) -> [UInt8] {
    plan.events.compactMap { event in
        guard case let .noteTrigger(_, _, mapping) = event.action else {
            return nil
        }
        return mapping.note
    }
}

private func makeDurationPlaybackSong(patternIndex: Int, rowCount: Int = 74) -> PlaybackSong {
    let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125], baseSampleRate: 100)
    let rows = (0..<rowCount).map { rowIndex in
        rowIndex == 0
            ? makePlaybackRow(index: rowIndex, note: 49, instrument: 1)
            : makePlaybackRow(index: rowIndex)
    }
    return makePlaybackSong(
        orderPatternIndices: [patternIndex],
        patternRowsByIndex: [patternIndex: rows],
        instrumentsByIndex: [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
        initialTiming: PlaybackTiming(speed: 1, bpm: 1)
    )
}

extension PlaybackEngineTests {
    func testRuntimeFinalizedRowsPreserveNativePCMAndHeldStateAcrossPartitions() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tests/reference-xm/generated")
        for name in ["fxx-timing", "instrument-autovibrato-composition-linear"] {
            let path = directory.appendingPathComponent(name + ".xm").path
            let original = try PlaybackSongBuilder.build(from: ModuleMetadataLoader().load(fromPath: path), modulePath: path)
            for linear in [true, false] { for rate in [44_100.0, 48_000] {
                let song = PlaybackSong(title: original.title, orders: original.orders,
                    patternsByIndex: original.patternsByIndex, instrumentsByIndex: original.instrumentsByIndex,
                    restartOrderIndex: original.restartOrderIndex, endBehavior: original.endBehavior,
                    initialTiming: original.initialTiming, usesLinearFrequencyTable: linear,
                    xmSampleSlotProvenanceByInstrument: original.xmSampleSlotProvenanceByInstrument)
                let source = PlaybackSongSyntheticAdapter.adapt(song, startOrderIndex: 0,
                    orderCount: song.orders.count, sampleRate: rate)
                let full = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate, preparedPlan: source)
                let finalized = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: rate,
                    preparedPlan: source, rowCaptureRetention: .runtimeFinalized)
                let config = MixerRenderConfig(sampleRate: rate, channelCount: 1)
                let cores = [full, finalized].map { plan in
                    let core = RuntimeCMixerRenderCore(config: config, maximumRenderFrames: 512,
                        outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                    _ = core.configureAdapterEventSchedule(plan.eventStorage, runtimeFrameOffset: 0)
                    return core
                }
                var frame = 0, partition = 0
                let end = min(72_000, full.plannedSongEndFrame ?? 72_000)
                while frame < end {
                    let count = min([1, 64, 127, 256, 511][partition % 5], end - frame)
                    let pcm = cores.map { core in
                        var samples = [Float](repeating: 0, count: count)
                        XCTAssertTrue(samples.withUnsafeMutableBufferPointer { core.render(into: $0, frameCount: count) })
                        return samples
                    }
                    XCTAssertEqual(pcm[0], pcm[1])
                    let applied = cores.map { $0.drainAppliedAdapterEventDiagnostics() }
                    XCTAssertEqual(applied[0].map(\.event), applied[1].map(\.event))
                    XCTAssertEqual(applied[0].map(\.appliedFrame), applied[1].map(\.appliedFrame))
                    for event in source.pattern.events.indices {
                        XCTAssertEqual(cores[0].adapterVoiceDiagnosticForTesting(eventIndex: event),
                            cores[1].adapterVoiceDiagnosticForTesting(eventIndex: event))
                    }
                    for channel in 0..<2 {
                        XCTAssertEqual(cores[0].channelSemanticStateForTesting(channel), cores[1].channelSemanticStateForTesting(channel))
                    }
                    frame += count; partition += 1
                }
            } }
        }
    }
}

/// The real engine and native consumer must never import unplayed prefix state.
final class SelectedOriginConsumerTests: XCTestCase {
    @MainActor
    func testColdSelectedFamiliesMatchIndependentSongAndExactNativeVisits() throws {
        for linear in [true, false] { for rate in [44_100.0, 48_000] {
            // E6, Fxx, slide, volume, pan and delayed/retriggered generations.
            let families: [(UInt8, UInt8, UInt8)] = [(14, 0x60, 0x61), (15, 3, 0),
                (1, 0x12, 0), (2, 0x23, 0), (10, 0x02, 0), (25, 0x20, 0),
                (14, 0xD1, 0xD1), (27, 0x11, 0x10)]
            for (effect, prefixParameter, selectedParameter) in families {
                let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125, -0.125], baseSampleRate: 8363,
                    loopStart: 0, loopLength: 4, loopType: 1)
                let selected = (0..<4).map { row in makePlaybackRow(index: row,
                    note: UInt8(56 + row), instrument: 1, effectType: row == 2 ? effect : 0,
                    effectParam: row == 2 ? selectedParameter : 0) }
                let instruments = [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
                let song = makePlaybackSong(orderPatternIndices: [0, 1], patternRowsByIndex: [
                    0: [makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: effect, effectParam: prefixParameter)],
                    1: selected], instrumentsByIndex: instruments, initialTiming: .init(speed: 6, bpm: 125),
                    usesLinearFrequencyTable: linear)
                let isolated = makePlaybackSong(orderPatternIndices: [1], patternRowsByIndex: [1: selected],
                    instrumentsByIndex: instruments, initialTiming: song.initialTiming, usesLinearFrequencyTable: linear)
                let writer = TestRuntimeCMixerTraceWriter()
                let native = RuntimeCMixerAudioEngine(sampleRate: rate, channelCount: 1,
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]),
                    startsOutputHostOnDemand: false, traceWriter: writer)
                let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false)
                let context = PlaybackStartContext(moduleTitle: song.title, songPosition: 1, patternIndex: 1, row: 0)
                engine.load(song: song, startContext: context)
                engine.play(from: context)
                let reference = RuntimeCMixerAdapterEventPlan.make(song: isolated, sampleRate: rate)
                let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1),
                    outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
                _ = core.configureAdapterEventSchedule(reference.eventStorage, runtimeFrameOffset: 0)
                let expectedRows = effect == 14 && selectedParameter == 0x61 ? [0, 1, 2, 0, 1, 2, 3] : [0, 1, 2, 3]
                let end = try XCTUnwrap(reference.plannedSongEndFrame)
                var actual = [Float](), expected = [Float]()
                while actual.count < end {
                    let frames = min(257, end - actual.count)
                    actual += native.renderForTesting(frameCount: frames)
                    expected += renderRuntimePCM(core, frames: frames)
                }
                XCTAssertNil(zip(actual, expected).first { $0 != $1 }, "effect=\(effect) linear=\(linear) rate=\(rate)")
                let births = writer.events.filter { $0.runtimeAction == "c_mixer_add_voice" }
                let expectedBirthRows = effect == 27 ? [0, 1, 2, 2, 2, 2, 2, 2, 3] : expectedRows
                XCTAssertEqual(births.map(\.plannedSourceRowIndex), expectedBirthRows.map(Optional.some))
                XCTAssertTrue(births.allSatisfy { $0.plannedSourceOrderIndex == 1 })
                let referenceBirths = reference.events.filter { if case .noteTrigger = $0.action { return true }; return false }
                XCTAssertEqual(births.map(\.plannedEventID), referenceBirths.map { Optional($0.id) })
                XCTAssertEqual(births.map(\.eventAppliedFrame), referenceBirths.map { Optional(UInt64($0.scheduledFrame)) })
                XCTAssertTrue(births.allSatisfy { $0.plannedVsAppliedDelta == 0 })
                engine.stop()
                engine.play(from: context)
                XCTAssertTrue(engine.state.isPlaying)
                engine.stop(); engine.load(song: nil)
            }
        } }
    }

    @MainActor
    func testStoppedSelectionInvalidatesObsoletePlanBeforeReplacementAndReusesMatchingOrigin() throws {
        let scheduler = TestRuntimeAdapterPlanPrewarmScheduler()
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        let song = makePlaybackSong(orderPatternIndices: [0, 1], patternRowsByIndex: [
            0: [makePlaybackRow(index: 0)], 1: [makePlaybackRow(index: 0)]])
        engine.load(song: song)
        let context = PlaybackStartContext(moduleTitle: song.title, songPosition: 1, patternIndex: 1, row: 0)
        engine.prepare(from: context)
        XCTAssertEqual(scheduler.jobs[0].cancelCount, 1)
        scheduler.complete(at: 0)
        XCTAssertEqual(output.generatedConfigureCount, 0)
        engine.play(from: context)
        XCTAssertEqual(output.plan?.plan?.diagnostics.rowMappings.first?.source.orderIndex, 1)
        engine.stop(); engine.play(from: context)
        XCTAssertEqual(scheduler.requests.count, 2)
        engine.stop(); engine.load(song: nil)
    }

    func testCancellationAbortsWithinRowsWithoutPublishingPartialPlan() {
        let rows = (0..<256).map { makePlaybackRow(index: $0, note: 49, instrument: 1) }
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: rows])
        for cancelAt in [1, 2, 4, 8] {
            var polls = 0
            let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000,
                isCancelled: { polls += 1; return polls == cancelAt })
            XCTAssertFalse(plan.generated)
            XCTAssertEqual(polls, cancelAt)
        }
    }
}

extension SelectedOriginConsumerTests {
    func testFreshRuntimeConstructionRetiresFullRowsBeforeAssembly() {
        struct WeakRow { weak var value: PlaybackXMChannelRow? }
        var rows = [WeakRow](), observedAssembly = false
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowCounts: [0: 8])
        let probe = RuntimeCMixerAdapterPlanLifetimeProbe(captureRows: { captured in
            rows = captured.map { WeakRow(value: $0) }
            XCTAssertEqual(rows.count, 8)
            XCTAssertTrue(rows.allSatisfy { $0.value != nil })
        }, beforeAssembly: {
            observedAssembly = true
            XCTAssertFalse(rows.isEmpty)
            XCTAssertTrue(rows.allSatisfy { $0.value == nil })
        })
        let result = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000,
            rowCaptureRetention: .runtimeFinalized, lifetimeProbe: probe)
        XCTAssertTrue(result.generated)
        XCTAssertTrue(observedAssembly)
        XCTAssertEqual(result.plan!.$xmChannelRows.count, 8)
    }

    func testAssemblyNeedsNoFullRowObjectsAfterSemanticConstruction() {
        struct WeakRow { weak var value: PlaybackXMChannelRow? }
        let sample = makePlaybackSample(pcm: [0.25, -0.25], loopStart: 0, loopLength: 2, loopType: 1)
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowCounts: [0: 8],
            instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], note: 49, instrument: 1)
        var source = PlaybackSongSyntheticAdapter.adapt(song, startOrderIndex: 0, orderCount: 1, sampleRate: 48_000)
        let weakRows = source.xmChannelRows.map { WeakRow(value: $0) }
        let expected = { () -> RuntimeCMixerAdapterEventStorage in
            RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000, preparedPlan: source).eventStorage
        }()
        source.$xmChannelRows.finalizeForRuntime()
        XCTAssertTrue(weakRows.allSatisfy { $0.value == nil })
        let result = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000,
            preparedPlan: source, rowCaptureRetention: .runtimeFinalized)
        XCTAssertEqual(result.events, expected.events)
        XCTAssertEqual(result.eventStorage.ordering, expected.ordering)
        XCTAssertFalse(result.plan!.$xmChannelRows.isFullCapture)
        XCTAssertEqual(result.plan!.$xmChannelRows.count, weakRows.count)
    }
}

extension SelectedOriginConsumerTests {
    @MainActor
    func testActualCoreAudioNormalSelectedPlayDeliversColdLoopAndExactPCM() async throws {
        let directory = URL(fileURLWithPath: "/private/tmp/vtx-selected-host-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("selected.wav")
        let sample = makePlaybackSample(pcm: Array(repeating: 0.25, count: 256), baseSampleRate: 8363,
            loopStart: 0, loopLength: 256, loopType: 1)
        let selected = (0..<4).map { makePlaybackRow(index: $0, note: UInt8(56 + $0), instrument: 1,
            effectType: $0 == 2 ? 14 : 0, effectParam: $0 == 2 ? 0x61 : 0) }
        let song = makePlaybackSong(orderPatternIndices: [0, 1], patternRowsByIndex: [
            0: [makePlaybackRow(index: 0, note: 49, instrument: 1, effectType: 14, effectParam: 0x60)],
            1: selected], instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))])
        let trace = TestRuntimeCMixerTraceWriter()
        let native = RuntimeCMixerAudioEngine(sampleRate: 48_000,
            outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]),
            captureConfiguration: .init(url: url, pathName: "selected.wav", seconds: 1,
                secondsPolicy: "test_explicit", configurationWarning: nil),
            callbackDiagnostics: .init(minimalCallbackMode: false, outputBufferVerificationEnabled: true), traceWriter: trace)
        let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false)
        defer { engine.stop(); engine.load(song: nil) }
        let context = PlaybackStartContext(moduleTitle: song.title, songPosition: 1, patternIndex: 1, row: 0)
        engine.load(song: song, startContext: context)
        let gestureStart = DispatchTime.now().uptimeNanoseconds
        engine.play(from: context)
        let apiReturn = DispatchTime.now().uptimeNanoseconds
        let start = try XCTUnwrap(trace.events.last { $0.runtimeAction == "backend_start" })
        XCTAssertEqual(start.runtimeOutputHostStartStatus, 0)
        var lastSilentObservation = gestureStart
        var firstCopiedNonzeroObservation: UInt64?
        let outputDeadline = Date().addingTimeInterval(5)
        while Date() < outputDeadline {
            let observationStart = DispatchTime.now().uptimeNanoseconds
            let observed = native.snapshotForTesting()
            let observationEnd = DispatchTime.now().uptimeNanoseconds
            if observed.capture.outputPeak > 0 && observed.outputBufferCopyScratchOutputHashMatches == true {
                firstCopiedNonzeroObservation = observationEnd
                break
            }
            if observed.capture.outputPeak == 0 { lastSilentObservation = observationStart }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        let firstOutput = try XCTUnwrap(firstCopiedNonzeroObservation)
        let frames = 7 * 6 * 960
        let deadline = Date().addingTimeInterval(5)
        while native.snapshotForTesting().capture.capturedFrameCount < frames && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
            native.consumeRuntimeAdapterEvents(context: .init(orderIndex: 1, patternIndex: 1, rowIndex: 0, tickInRow: 0),
                patternLoopRange: nil, timingSession: nil)
        }
        let snapshot = native.snapshotForTesting()
        XCTAssertGreaterThanOrEqual(snapshot.capture.capturedFrameCount, frames)
        XCTAssertEqual(snapshot.outputBufferCopyFailureCount, 0)
        XCTAssertEqual(snapshot.outputBufferCopyScratchOutputHashMatches, true)
        engine.stop()
        let captured = try parsePCM16WAV(Data(contentsOf: url))
        let runtime = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000,
            initialPosition: song.position(orderIndex: 1, rowIndex: 0))
        let offline = PlaybackSongOfflineRenderer(preparedPlan: runtime.plan)
            .render(.init(song: song, config: .init(sampleRate: 48_000), frames: frames))
        let expected = try parsePCM16WAV(MixerWAVExporter.pcm16WAVData(from: offline.block))
        XCTAssertEqual(Array(captured.samples.prefix(expected.samples.count)), expected.samples)
        let firstNonzeroFrame = captured.samples.firstIndex(where: { $0 != 0 }).map { $0 / 2 }
        XCTAssertEqual(firstNonzeroFrame, 1)
        let births = trace.events.filter { $0.runtimeAction == "c_mixer_add_voice" }
        XCTAssertEqual(births.map(\.plannedSourceRowIndex), [0, 1, 2, 0, 1, 2, 3].map(Optional.some))
        XCTAssertTrue(births.allSatisfy { $0.plannedVsAppliedDelta == 0 && $0.plannedSourceOrderIndex == 1 })
        if let path = ProcessInfo.processInfo.environment["VTX_PLANNING_EVIDENCE_ROOT"] {
            let root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard root.path.hasPrefix("/private/tmp/vtx-") || root.path.hasPrefix("/tmp/vtx-") else {
                XCTFail("Planning evidence must use the designated temporary evidence root")
                return
            }
            let report: [String: Any] = ["fixture": "public-selected-e6-v1", "sample_rate": 48_000,
                "first_play_api_ms": Double(apiReturn - gestureStart) / 1_000_000,
                "first_nonzero_host_buffer_lower_ms": Double(lastSilentObservation - gestureStart) / 1_000_000,
                "first_nonzero_host_buffer_upper_ms": Double(firstOutput - gestureStart) / 1_000_000,
                "first_pcm16_nonzero_frame": firstNonzeroFrame as Any,
                "output_copy_hash_matches": true,
                "endpoint": "polling interval containing first nonzero CoreAudio buffer copy; excludes DAC presentation"]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: root.appendingPathComponent("host-onset-\(UUID().uuidString).json"), options: .withoutOverwriting)
        }
    }
}

extension SelectedOriginConsumerTests {
    @MainActor
    func testCachedCycleAnalysisCannotBecomeLiveEndAndTransportControlsStillWin() async throws {
        for rate in [44_100.0, 48_000] { for origin in [0, 1] {
            let song = try makeAuthoredBxxTestSong()
            let native = RuntimeCMixerAudioEngine(sampleRate: rate, channelCount: 1, startsOutputHostOnDemand: false)
            let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false)
            defer { engine.stop(); engine.load(song: nil) }
            let context = PlaybackStartContext(moduleTitle: song.title, songPosition: origin, patternIndex: origin, row: 0)
            engine.load(song: song, startContext: context)
            for _ in 0..<500 {
                if engine.runtimeAdapterPlanDurationSeconds != nil { break }
                try await Task.sleep(for: .milliseconds(2))
            }
            XCTAssertNotNil(engine.runtimeAdapterPlanDurationSeconds, "Exercise an admitted compatible full analysis plan")
            XCTAssertNil(PlaybackSongDuration.seconds(for: song))
            XCTAssertEqual(ControlPanelDisplayState.songTimeDisplay(durationSeconds: nil), "--:--")
            let ready = expectation(description: "Known cycle enters bounded live continuation")
            engine.requestPlay(from: context, loopEnabled: false, timingSession: nil) { started in
                XCTAssertTrue(started); ready.fulfill()
            }
            await fulfillment(of: [ready], timeout: 5)
            XCTAssertTrue(native.hasRuntimeUserLoop)
            XCTAssertFalse(engine.isPatternLoopPlaybackActive, "Authored Bxx never turns on user Loop")
            var frames = 0
            let target = Int(rate * 0.48)
            while frames < target {
                let count = min(257, target - frames)
                _ = native.renderForTesting(frameCount: count); frames += count
            }
            engine.advanceOneTick()
            XCTAssertTrue(engine.state.isPlaying)
            XCTAssertEqual(engine.currentPosition?.orderIndex, 1)
            XCTAssertNil(native.consumeRuntimeSongContinuationCompletion())
            engine.pause()
            XCTAssertEqual(engine.state.mode, .paused)
            let resume = engine.currentPosition
            engine.togglePlayPause(from: nil)
            XCTAssertTrue(engine.state.isPlaying); XCTAssertEqual(engine.currentPosition, resume)
            XCTAssertTrue(native.hasRuntimeUserLoop)
            _ = engine.seek(to: .init(orderIndex: 1, rowIndex: 2), autoplay: true)
            XCTAssertEqual(engine.currentPosition?.rowIndex, 2)
            XCTAssertTrue(native.hasRuntimeUserLoop)
            let stopStart = DispatchTime.now().uptimeNanoseconds
            engine.stop()
            XCTAssertLessThan(DispatchTime.now().uptimeNanoseconds - stopStart, 1_000_000_000)
            XCTAssertFalse(engine.state.isPlaying); XCTAssertFalse(native.hasRuntimeUserLoop)
            XCTAssertTrue(native.renderForTesting(frameCount: 257).allSatisfy { $0 == 0 })
            engine.play(from: context)
            XCTAssertTrue(engine.state.isPlaying); XCTAssertTrue(native.hasRuntimeUserLoop)
            engine.load(song: try makeAuthoredBxxTestSong(passes: 2))
            XCTAssertFalse(engine.state.isPlaying); XCTAssertFalse(native.hasRuntimeUserLoop)
            XCTAssertEqual(PlaybackSongDuration.seconds(for: try makeAuthoredBxxTestSong(passes: 2)), 0.36)
        } }
    }

    func testOneShotCancellationInsideLongEnvelopeFoldCannotPublishPartialHistory() {
        let sample = makePlaybackSample(pcm: [0.25, -0.25], loopStart: 0, loopLength: 2, loopType: 1)
        let envelope = PlaybackVolumeEnvelope(enabled: true, points: [.init(tick: 0, value: 64), .init(tick: 12, value: 32)],
            sustainPointIndex: nil, loopStartPointIndex: nil, loopEndPointIndex: nil, typeFlags: 1, fadeout: 0)
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: (0..<256).map {
            makePlaybackRow(index: $0, note: $0 == 0 ? 49 : 0, instrument: $0 == 0 ? 1 : 0)
        }], instrumentsByIndex: [1: .init(index: 1, samples: [sample], volumeEnvelope: envelope, noteSampleMap: Array(repeating: 0, count: 96))])
        for cancelAt in [12, 20, 30] {
            var polls = 0
            let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000,
                isCancelled: { polls += 1; return polls == cancelAt })
            XCTAssertFalse(plan.generated)
            XCTAssertEqual(polls, cancelAt)
        }
    }

    @MainActor
    func testAdapterOnlyOutputPreservesLegacyLoopTemplateAPI() throws {
        let probe = ProductionPreparationTestProbe()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks))
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowCounts: [0: 4])
        let context = PlaybackStartContext(moduleTitle: song.title, songPosition: 0, patternIndex: 0, row: 2)
        engine.load(song: song, startContext: context, loopEnabled: true)
        engine.play(from: context, loopEnabled: true, timingSession: nil)
        XCTAssertEqual(engine.currentPosition?.rowIndex, 2)
        XCTAssertEqual(output.plan?.plan?.diagnostics.rowMappings.first?.source.rowIndex, 0)
        XCTAssertEqual(probe.values.filter { $0.kind == "constructorStarted" }.count, 1)
        engine.stop(); engine.load(song: nil)
    }
}

extension SelectedOriginConsumerTests {
    /// Delivery feasibility only: a complete oracle supplies commands; this does not
    /// establish bounded semantic checkpoint extraction or production loop admission.
    func testPreparedSuccessorDeliveryKeepsNativeSourceCursorAndExactPCM() throws {
        let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125, -0.125], baseSampleRate: 8363,
            loopStart: 0, loopLength: 4, loopType: 1)
        let rows = (0..<10).map { row in makePlaybackRow(index: row,
            note: row % 4 == 0 ? 49 : 0, instrument: row % 4 == 0 ? 1 : 0,
            effectType: row % 4 == 2 ? 1 : 0, effectParam: row % 4 == 2 ? 1 : 0) }
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: rows],
            instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 3, bpm: 125))
        let plan = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
        let cores = (0..<2).map { _ in RuntimeCMixerRenderCore(config: .init(sampleRate: 48_000, channelCount: 1)) }
        _ = cores[0].configureAdapterEventSchedule(plan.eventStorage, runtimeFrameOffset: 0)
        var delivered = [Int](), firstDifference: Int?
        for range in [0..<5_760, 5_760..<17_280, 17_280..<28_800] {
            let events = plan.events.filter { range.contains($0.scheduledFrame) }
            _ = cores[1].configureAdapterEventSchedule(.init(events: events), runtimeFrameOffset: 0)
            var frame = range.lowerBound
            while frame < range.upperBound {
                let count = min(257, range.upperBound - frame)
                let expected = renderRuntimePCM(cores[0], frames: count)
                let actual = renderRuntimePCM(cores[1], frames: count)
                if firstDifference == nil, let index = zip(actual, expected).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset {
                    firstDifference = frame + index
                }
                frame += count
            }
            let applied = cores[1].drainAppliedAdapterEventDiagnostics()
            delivered += applied.map { $0.event.id }
            XCTAssertTrue(applied.allSatisfy { $0.eventFrameDelta == 0 })
        }
        XCTAssertNil(firstDifference)
        XCTAssertEqual(delivered, cores[0].drainAppliedAdapterEventDiagnostics().map { $0.event.id })
    }
}

extension SelectedOriginConsumerTests {
    @MainActor
    func testStopRevokesActualConstructionAndRetiresAllProducerRoots() throws {
        let sample = makePlaybackSample(pcm: [0.25, -0.25], loopStart: 0, loopLength: 2, loopType: 1)
        let cell = PlaybackCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 4, effectParam: 0x47)
        let rows = (0..<64).map { PlaybackRow(index: $0, cells: Array(repeating: cell, count: 8)) }
        let song = makePlaybackSong(orderPatternIndices: Array(repeating: 0, count: 64), patternRowsByIndex: [0: rows],
            instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))])
        let probe = ProductionPreparationTestProbe()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks))
        engine.load(song: song)
        XCTAssertTrue(probe.wait("constructorStarted"))
        Thread.sleep(forTimeInterval: 0.01)
        engine.stop()
        XCTAssertTrue(probe.wait("retired"))
        XCTAssertEqual(output.generatedConfigureCount, 0)
        XCTAssertEqual(probe.liveRoots.sources, 0)
        XCTAssertEqual(probe.liveRoots.results, 0)
        XCTAssertFalse(engine.state.isPlaying)
        engine.load(song: nil)
    }

    func testMalformedExplicitProducerOriginCannotFallBackToOrderZero() throws {
        let song = makePlaybackSong(orderPatternIndices: [0], patternRowCounts: [0: 4])
        let key = try XCTUnwrap(PlaybackPreparationKey(instanceEpoch: UUID(), documentID: UUID(),
            sampleRate: 48_000, origin: .cold(order: 0, row: 999)))
        XCTAssertNil(RuntimeAdapterPlanPreparationHooks().makePlan(song, 48_000, nil, key, .init()))
    }
}

extension SelectedOriginConsumerTests {
    /// Bounded semantic PoC for ordinary 1xx/2xx only. Envelope/modulation/traversal
    /// checkpointing and production batch identity remain separate unqualified gates.
    func testCompactPitchContinuationReusesInterpreterAcrossOneThousandLoops() throws {
        typealias Adapter = PlaybackSongSyntheticAdapter
        for linear in [true, false] { for rate in [44_100.0, 48_000] { for effect: UInt8 in [1, 2] {
        for carriesSourceAcrossIterations in [false, true] {
            let sample = makePlaybackSample(pcm: [0.25, -0.25], baseSampleRate: 8363,
                loopStart: 0, loopLength: 2, loopType: 1)
            let pattern = [makePlaybackRow(index: 0, effectType: effect, effectParam: 1),
                makePlaybackRow(index: 1), makePlaybackRow(index: 2, note: 49, instrument: 1), makePlaybackRow(index: 3)]
            let visits = [2, 3] + (0..<1000).flatMap { _ in [0, 1, 2, 3] }
            let executedRows = visits.enumerated().map { ordinal, row in
                carriesSourceAcrossIterations && ordinal > 0 && row == 2
                    ? makePlaybackRow(index: row) : pattern[row]
            }
            let expandedRows = executedRows.enumerated().map { PlaybackRow(index: $0.offset, cells: $0.element.cells) }
            let instruments = [1: PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))]
            let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: pattern],
                instrumentsByIndex: instruments, initialTiming: .init(speed: 3, bpm: 125), usesLinearFrequencyTable: linear)
            let expanded = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: expandedRows],
                instrumentsByIndex: instruments, initialTiming: song.initialTiming, usesLinearFrequencyTable: linear)
            let oracle = Adapter.adapt(expanded, startOrderIndex: 0, orderCount: 1, sampleRate: rate)
            let expectedSlides = Dictionary(uniqueKeysWithValues: oracle.diagnostics.portamentoSlideEffects.map { ($0.syntheticRow, $0) })
            var state = Adapter.ChannelState(), retainedEvent: SyntheticTrackerEvent?
            var retainedMapping: PlaybackSongSyntheticEventMapping?
            var buffers = [Adapter.MixerSampleBufferCacheKey: MixerSampleBuffer]()
            var sourceBirth = -1, maximumScratchSources = 0
            let rowFrames = 3 * Int(rate / 50)
            for (ordinal, row) in visits.enumerated() {
                var scratch = Adapter.AdapterRowContext()
                scratch.channelStates = [state]; scratch.mixerSampleBuffers = buffers
                if let retainedEvent, let mapping = retainedMapping {
                    scratch.events = [retainedEvent]
                    // Import a lookup record into scratch slot 0 without emitting a birth.
                    scratch.eventMappings = [Adapter.retriggeredEventMapping(from: mapping,
                        source: mapping.source, channelIndex: mapping.channelIndex, syntheticRow: mapping.syntheticRow,
                        syntheticTick: mapping.syntheticTick, eventIndex: 0, effectType: mapping.effectType,
                        effectParam: mapping.effectParam, volumeColumn: mapping.volumeColumn,
                        effectiveVolumeValue: mapping.effectiveVolumeValue,
                        effectiveGlobalVolumeValue: mapping.effectiveGlobalVolumeValue,
                        effectiveGlobalVolumeMultiplier: mapping.effectiveGlobalVolumeMultiplier, effectivePan: mapping.effectivePan)]
                }
                let imported = scratch.events.count, frame = ordinal * rowFrames
                let source = PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: row)
                let timing = PlaybackSongFxxTimingPlan(sampleRate: rate, initialSpeed: 3, initialBPM: 125,
                    rowTimings: [.init(source: source, syntheticRow: 0, rowStartExactFrame: Double(frame),
                        rowEndExactFrame: Double(frame + rowFrames), effectiveSpeed: 3, effectiveBPM: 125)],
                    timingChanges: [], finalSpeed: 3, finalBPM: 125, endExactFrame: Double(frame + rowFrames))
                _ = Adapter.appendEvents(from: executedRows[ordinal], source: source, syntheticRow: 0, song: song,
                    timingConfig: .init(speed: 3, bpm: 125, sampleRate: rate), timingPlan: timing,
                    scheduledStartFrame: frame, context: &scratch)
                if scratch.events.count > imported {
                    sourceBirth += 1
                    XCTAssertEqual(scratch.events.count - imported, 1)
                    XCTAssertEqual(scratch.events.last?.playbackStep, oracle.pattern.events[sourceBirth].playbackStep)
                }
                if let expected = expectedSlides[ordinal] {
                    let actual = try XCTUnwrap(scratch.portamentoSlideEffects.last)
                    XCTAssertEqual(actual.stepUpdates, expected.stepUpdates)
                    XCTAssertEqual(actual.currentPlaybackStepBefore, expected.currentPlaybackStepBefore)
                    XCTAssertEqual(actual.currentPlaybackStepAfter, expected.currentPlaybackStepAfter)
                    XCTAssertEqual(sourceBirth, expected.activeEventIndex)
                }
                state = scratch.channelStates[0]
                if let index = state.activeEventIndex { retainedEvent = scratch.events[index] }
                if let index = state.activeEventMappingIndex { retainedMapping = scratch.eventMappings[index] }
                state.activeEventIndex = retainedEvent == nil ? nil : 0
                state.activeEventMappingIndex = retainedMapping == nil ? nil : 0
                buffers = scratch.mixerSampleBuffers
                maximumScratchSources = max(maximumScratchSources, scratch.events.count)
                XCTAssertLessThanOrEqual(scratch.events.count, 2)
                XCTAssertLessThanOrEqual(scratch.eventMappings.count, 2)
                XCTAssertLessThanOrEqual(scratch.xmChannelRows.count, 1)
                XCTAssertLessThanOrEqual(scratch.portamentoSlideEffects.count, 1)
                XCTAssertLessThanOrEqual(buffers.count, 1)
            }
            XCTAssertEqual(sourceBirth + 1, oracle.pattern.events.count)
            XCTAssertEqual(sourceBirth + 1, carriesSourceAcrossIterations ? 1 : 1001)
            XCTAssertEqual(maximumScratchSources, carriesSourceAcrossIterations ? 1 : 2)
        } } } }
    }
}

extension SelectedOriginConsumerTests {
    @MainActor
    func testEditableAudioValueReusePreservesGenerationButNeverCrossesDocumentOrEdit() {
        let scheduler = TestRuntimeAdapterPlanPrewarmScheduler(), output = ProductionPreparationTestAudioOutput()
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        let identity = UUID(), nextIdentity = UUID(), song = makeRuntimeAdapterPlaybackSong(patternIndex: 0)
        engine.loadEditableSnapshot(song: song, identity: identity, startContext: nil, loopEnabled: false, timingSession: nil)
        engine.play(from: nil); engine.stop()
        let firstGeneration = scheduler.requests[0].key.sourceGeneration
        engine.loadEditableSnapshot(song: song, identity: identity, startContext: nil, loopEnabled: false, timingSession: nil)
        engine.play(from: nil); engine.stop()
        XCTAssertEqual(scheduler.requests.count, 1)
        engine.loadEditableSnapshot(song: song, identity: nextIdentity, startContext: nil, loopEnabled: false, timingSession: nil)
        engine.play(from: nil); engine.stop()
        XCTAssertEqual(scheduler.requests.count, 2)
        XCTAssertNotEqual(scheduler.requests[1].key.sourceGeneration, firstGeneration)
        let edited = makeRuntimeAdapterPlaybackSong(patternIndex: 7)
        engine.loadEditableSnapshot(song: edited, identity: nextIdentity, startContext: nil, loopEnabled: false, timingSession: nil)
        engine.play(from: nil); engine.stop()
        XCTAssertEqual(scheduler.requests.count, 3)
        XCTAssertNotEqual(scheduler.requests[2].key.sourceGeneration, scheduler.requests[1].key.sourceGeneration)
        engine.load(song: nil)
    }
}

@MainActor
private func makeBlockedNormalPlayScheduler(
    hooks: RuntimeAdapterPlanPreparationHooks = .init()
) -> (DispatchQueueRuntimeAdapterPlanPrewarmScheduler, PreparationOwnerTestGate) {
    let worker = DispatchQueue(label: "public.normal-play.admission.worker")
    let gate = PreparationOwnerTestGate()
    worker.async { _ = gate.enterAndWait() }
    XCTAssertTrue(gate.waitUntilEntered())
    return (DispatchQueueRuntimeAdapterPlanPrewarmScheduler(workerQueue: worker, hooks: hooks), gate)
}

private func makeAsyncNormalPlaySong() -> PlaybackSong {
    let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125, -0.125], baseSampleRate: 8363,
        loopStart: 0, loopLength: 4, loopType: 1)
    return makePlaybackSong(orderPatternIndices: [0, 1], patternRowsByIndex: [
        0: [makePlaybackRow(index: 0, note: 49, instrument: 1),
            makePlaybackRow(index: 1, note: 52, instrument: 1),
            makePlaybackRow(index: 2, effectType: 15, effectParam: 4)],
        1: [makePlaybackRow(index: 0, note: 55, instrument: 1), makePlaybackRow(index: 1)]],
        instrumentsByIndex: [1: .init(index: 1, samples: [sample],
            noteSampleMap: Array(repeating: 0, count: 96))],
        initialTiming: .init(speed: 3, bpm: 125))
}

private func makeZeroTailFiniteSong() -> PlaybackSong {
    func cell(_ effect: UInt8 = 0, _ parameter: UInt8 = 0,
              note: UInt8 = 0, instrument: UInt8 = 0) -> PlaybackCell {
        .init(note: note, instrument: instrument, volumeColumn: 0,
            effectType: effect, effectParam: parameter)
    }
    let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125, -0.125], baseSampleRate: 8363,
        loopStart: 0, loopLength: 4, loopType: 1)
    let envelope = PlaybackVolumeEnvelope(enabled: true, points: [.init(tick: 0, value: 64)],
        sustainPointIndex: nil, loopStartPointIndex: nil, loopEndPointIndex: nil,
        typeFlags: 1, fadeout: 0)
    let instrument = PlaybackInstrument(index: 1, samples: [sample], volumeEnvelope: envelope,
        noteSampleMap: Array(repeating: 0, count: 96))
    return makePlaybackSong(orderPatternIndices: [0, 1], patternRowsByIndex: [
        0: [PlaybackRow(index: 0, cells: [cell(), cell(14, 0x60), cell()]),
            PlaybackRow(index: 1, cells: [cell(1, 1), cell(), cell()]),
            PlaybackRow(index: 2, cells: [cell(note: 49, instrument: 1), cell(14, 0x61), cell(17, 1)]),
            PlaybackRow(index: 3, cells: [cell(11, 1), cell(13, 1), cell()])],
        1: [PlaybackRow(index: 0, cells: [cell(), cell(), cell()]),
            PlaybackRow(index: 1, cells: [cell(1, 0), cell(15, 3), cell(17, 0)]),
            PlaybackRow(index: 2, cells: [cell(note: 53, instrument: 1), cell(), cell()]),
            PlaybackRow(index: 3, cells: [cell(), cell(), cell(17, 0)])]],
        instrumentsByIndex: [1: instrument], initialTiming: .init(speed: 3, bpm: 125))
}

extension SelectedOriginConsumerTests {
    func testFiniteZeroTailCoreExecutesEndWriterBeforeClearAndMatchesPCM() throws {
        let rate = 48_000.0, input = makeZeroTailFiniteSong()
        let origin = PlaybackPosition(orderIndex: 0, patternIndex: 0, rowIndex: 2)
        let oracle = RuntimeCMixerAdapterEventPlan.make(song: input, sampleRate: rate,
            initialPosition: origin)
        let end = try XCTUnwrap(oracle.plannedSongEndFrame)
        let endEvents = oracle.events.filter { $0.scheduledFrame == end }
        XCTAssertFalse(endEvents.isEmpty)
        let zeroTail = RuntimeCMixerSongEndTailPolicy(tailSeconds: 0,
            tailPolicy: "test_zero_tail", configurationWarning: nil)
        let full = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1),
            songEndTailPolicy: zeroTail)
        _ = full.configureAdapterEventSchedule(oracle.eventStorage, runtimeFrameOffset: 0,
            plannedSongEndFrame: end)
        var expected = [Float](), applied = [RuntimeCMixerAppliedAdapterEventDiagnostic]()
        while expected.count < end + 1 {
            let frames = min(257, end + 1 - expected.count)
            var block = [Float](repeating: 0, count: frames)
            XCTAssertTrue(block.withUnsafeMutableBufferPointer { full.render(into: $0, frameCount: frames) })
            expected += block
            applied += full.drainAppliedAdapterEventDiagnostics()
        }
        XCTAssertEqual(applied.filter { $0.event.scheduledFrame == end }.map { $0.event.id },
            endEvents.map(\.id), "Full Core applies the end writer before its zero-tail clear")
        XCTAssertTrue(expected.dropLast().contains { $0 != 0 })
        XCTAssertEqual(expected.last, 0)

        let scope = RuntimeLoopNativeScope(documentHigh: 1, documentLow: 2,
            sourceGeneration: 7, transportEpoch: 9, sampleRateBits: rate.bitPattern,
            semanticVersion: 2, linearFrequencyMode: true, order: 0, pattern: 0,
            firstRow: 0, lastRow: 3, transportKind: .finiteSong)
        let session = RuntimeLoopPlanningSession(song: input, origin: origin,
            scope: scope, workerQueue: .init(label: "public.finite.zero-tail.core"),
            horizonFrames: Int.max, maximumRows: 128, finiteSongTailFrames: 0)
        guard case let .ready(ready) = session.waitForPreparation(timeout: 5) else {
            session.cancelAndWait(); return XCTFail("Finite zero-tail preparation must be ready")
        }
        let native = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1),
            songEndTailPolicy: zeroTail)
        native.configureNativeLoopDelivery(channel: ready.channel, scope: scope,
            trackerChannelCount: ready.trackerChannelCount, keepingAlive: session, recordsOccurrences: true)
        defer { native.stopAll(); session.cancelAndWait() }
        var actual = [Float]()
        while actual.count < end + 1 {
            let frames = min(257, end + 1 - actual.count)
            var block = [Float](repeating: 0, count: frames)
            XCTAssertTrue(block.withUnsafeMutableBufferPointer { native.render(into: $0, frameCount: frames) })
            actual += block
        }
        XCTAssertEqual(actual, expected)
        let completed = try XCTUnwrap(native.consumeRuntimeSongContinuationCompletion())
        XCTAssertEqual(completed.musicalEndFrame, UInt64(end))
        XCTAssertEqual(completed.runtimeEndFrame, UInt64(end))
        let atEnd = native.drainNativeLoopOccurrences().events.filter { $0.plannedFrame == UInt64(end) }
        XCTAssertEqual(atEnd.count, endEvents.count)
        XCTAssertTrue(atEnd.allSatisfy { $0.appliedFrame == UInt64(end) })
    }

    @MainActor
    func testNormalPlayRequestKeepsMainResponsiveWhileSharedWorkerIsBlocked() async {
        let (scheduler, gate) = makeBlockedNormalPlayScheduler()
        let native = RuntimeCMixerAudioEngine(sampleRate: 48_000, channelCount: 1,
            startsOutputHostOnDemand: false)
        let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { gate.release(); engine.stop(); engine.load(song: nil) }
        let song = makeAsyncNormalPlaySong()
        let context = PlaybackStartContext(moduleTitle: song.title, songPosition: 0, patternIndex: 0, row: 1)
        engine.load(song: song, startContext: context)
        let completed = expectation(description: "finite normal Play admitted after worker release")
        var started = false
        let begin = DispatchTime.now().uptimeNanoseconds
        engine.requestPlay(from: context, loopEnabled: false, timingSession: nil) { value in
            started = value; completed.fulfill()
        }
        XCTAssertLessThan(DispatchTime.now().uptimeNanoseconds - begin, 1_000_000_000)
        let heartbeat = expectation(description: "Main run loop remains responsive")
        DispatchQueue.main.async { heartbeat.fulfill() }
        await fulfillment(of: [heartbeat], timeout: 2)
        XCTAssertTrue(engine.isPreparingPlayback)
        XCTAssertFalse(engine.state.isPlaying)
        XCTAssertFalse(native.hasRuntimeUserLoop)
        gate.release()
        await fulfillment(of: [completed], timeout: 5)
        XCTAssertTrue(started)
        XCTAssertTrue(engine.state.isPlaying)
        XCTAssertFalse(engine.isPreparingPlayback)
        XCTAssertTrue(native.hasRuntimeUserLoop)
    }

    @MainActor
    func testNormalPlayStopCancelsBlockedPreparationExactlyOnce() async throws {
        let (scheduler, gate) = makeBlockedNormalPlayScheduler()
        let native = RuntimeCMixerAudioEngine(sampleRate: 48_000, channelCount: 1,
            startsOutputHostOnDemand: false)
        let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { gate.release(); engine.load(song: nil) }
        let song = makeAsyncNormalPlaySong()
        engine.load(song: song)
        let completed = expectation(description: "Stop rejects pending Play")
        var results = [Bool]()
        engine.requestPlay(from: .init(moduleTitle: song.title, songPosition: 0, patternIndex: 0, row: 1),
            loopEnabled: false, timingSession: nil) { value in results.append(value); completed.fulfill() }
        XCTAssertTrue(engine.isPreparingPlayback)
        engine.stop()
        await fulfillment(of: [completed], timeout: 2)
        XCTAssertEqual(results, [false])
        gate.release()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(results, [false])
        XCTAssertFalse(engine.isPreparingPlayback)
        XCTAssertFalse(engine.state.isPlaying)
        XCTAssertFalse(native.hasRuntimeUserLoop)
    }

    @MainActor
    func testNormalPlayRejectsStaleAdmissionGuardAndReplacementSource() async throws {
        for replaceSource in [false, true] {
            let (scheduler, gate) = makeBlockedNormalPlayScheduler()
            let native = RuntimeCMixerAudioEngine(sampleRate: 48_000, channelCount: 1,
                startsOutputHostOnDemand: false)
            let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false,
                runtimeAdapterPlanPrewarmScheduler: scheduler)
            defer { gate.release(); engine.load(song: nil) }
            let song = makeAsyncNormalPlaySong()
            engine.load(song: song)
            let completed = expectation(description: "stale Play rejected")
            var admissionIsCurrent = true, results = [Bool]()
            engine.requestPlay(from: .init(moduleTitle: song.title, songPosition: 0, patternIndex: 0, row: 1),
                loopEnabled: false, timingSession: nil,
                admissionIsCurrent: { admissionIsCurrent }) { value in
                    results.append(value); completed.fulfill()
                }
            XCTAssertTrue(engine.isPreparingPlayback)
            if replaceSource { engine.load(song: makeAsyncNormalPlaySong()) }
            else { admissionIsCurrent = false }
            gate.release()
            await fulfillment(of: [completed], timeout: 5)
            try await Task.sleep(nanoseconds: 50_000_000)
            XCTAssertEqual(results, [false])
            XCTAssertFalse(engine.isPreparingPlayback)
            XCTAssertFalse(engine.state.isPlaying)
            XCTAssertFalse(native.hasRuntimeUserLoop)
        }
    }

    @MainActor
    func testNormalPlayAdmissionPredicateCannotInstallReenteredSource() {
        let (scheduler, gate) = makeBlockedNormalPlayScheduler()
        let native = RuntimeCMixerAudioEngine(sampleRate: 48_000, channelCount: 1,
            startsOutputHostOnDemand: false)
        let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { gate.release(); engine.load(song: nil) }
        let song = makeAsyncNormalPlaySong()
        engine.load(song: song)
        var predicateCalls = 0, results = [Bool]()
        engine.requestPlay(from: .init(moduleTitle: song.title, songPosition: 0, patternIndex: 0, row: 1),
            loopEnabled: false, timingSession: nil, admissionIsCurrent: {
                predicateCalls += 1
                engine.load(song: makeAsyncNormalPlaySong())
                return true
            }) { results.append($0) }
        XCTAssertEqual(predicateCalls, 1)
        XCTAssertEqual(results, [false])
        XCTAssertFalse(engine.isPreparingPlayback)
        XCTAssertFalse(engine.state.isPlaying)
        XCTAssertFalse(native.hasRuntimeUserLoop)
    }

    @MainActor
    func testNormalPlayPositionObserverReplacementStartsNewestNativeGeneration() async {
        let probe = ProductionPreparationTestProbe()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let (scheduler, gate) = makeBlockedNormalPlayScheduler(hooks: hooks)
        let native = RuntimeCMixerAudioEngine(sampleRate: 48_000, channelCount: 1,
            startsOutputHostOnDemand: false)
        let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { gate.release(); engine.stop(); engine.load(song: nil) }
        let song = makeAsyncNormalPlaySong()
        let original = PlaybackStartContext(moduleTitle: song.title, songPosition: 0, patternIndex: 0, row: 1)
        let replacement = PlaybackStartContext(moduleTitle: song.title, songPosition: 1, patternIndex: 1, row: 0)
        engine.load(song: song, startContext: original)
        let oldFinished = expectation(description: "superseded Play completes false once")
        let newFinished = expectation(description: "observer replacement Play starts")
        var oldResults = [Bool](), newResults = [Bool](), observerCalls = 0
        engine.positionDidChange = { _ in
            observerCalls += 1
            engine.positionDidChange = nil
            engine.requestPlay(from: replacement, loopEnabled: false, timingSession: nil) { started in
                newResults.append(started); newFinished.fulfill()
            }
        }
        engine.requestPlay(from: original, loopEnabled: false, timingSession: nil) { started in
            oldResults.append(started); oldFinished.fulfill()
        }
        XCTAssertTrue(engine.isPreparingPlayback)
        gate.release()
        await fulfillment(of: [oldFinished, newFinished], timeout: 5)
        XCTAssertEqual(observerCalls, 1)
        XCTAssertEqual(oldResults, [false])
        XCTAssertEqual(newResults, [true])
        XCTAssertEqual(engine.currentPosition, song.position(orderIndex: 1, rowIndex: 0))
        XCTAssertTrue(engine.state.isPlaying)
        XCTAssertTrue(native.hasRuntimeUserLoop)
        XCTAssertEqual(probe.values.filter { $0.kind == "constructorStarted" }.count, 0)
    }

    @MainActor
    func testNormalPlayReadyPredicateReentryCannotAdmitSupersededPreparation() async {
        let (scheduler, gate) = makeBlockedNormalPlayScheduler()
        let native = RuntimeCMixerAudioEngine(sampleRate: 48_000, channelCount: 1,
            startsOutputHostOnDemand: false)
        let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { gate.release(); engine.stop(); engine.load(song: nil) }
        let song = makeAsyncNormalPlaySong()
        let firstContext = PlaybackStartContext(moduleTitle: song.title, songPosition: 0, patternIndex: 0, row: 1)
        let secondContext = PlaybackStartContext(moduleTitle: song.title, songPosition: 0, patternIndex: 0, row: 2)
        engine.load(song: song, startContext: firstContext)
        let oldFinished = expectation(description: "ready-time predicate supersession rejects old Play")
        let newFinished = expectation(description: "same-pattern new row starts")
        var predicateCalls = 0, oldResults = [Bool](), newResults = [Bool]()
        engine.requestPlay(from: firstContext, loopEnabled: false, timingSession: nil,
            admissionIsCurrent: {
                predicateCalls += 1
                if predicateCalls == 2 {
                    engine.requestPlay(from: secondContext, loopEnabled: false, timingSession: nil) { started in
                        newResults.append(started); newFinished.fulfill()
                    }
                }
                return true
            }) { started in oldResults.append(started); oldFinished.fulfill() }
        XCTAssertEqual(predicateCalls, 1)
        gate.release()
        await fulfillment(of: [oldFinished, newFinished], timeout: 5)
        XCTAssertEqual(predicateCalls, 2)
        XCTAssertEqual(oldResults, [false])
        XCTAssertEqual(newResults, [true])
        XCTAssertEqual(engine.currentPosition, song.position(orderIndex: 0, rowIndex: 2))
        XCTAssertTrue(engine.state.isPlaying)
        XCTAssertTrue(native.hasRuntimeUserLoop)
    }

    @MainActor
    func testNormalPlayFiniteSelectedRowPCMMatchesFullOracleWithoutFullConstructorOnRestart() async throws {
        let probe = ProductionPreparationTestProbe()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let (scheduler, gate) = makeBlockedNormalPlayScheduler(hooks: hooks)
        let policy = RuntimeCMixerOutputPolicy.resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"])
        let trace = TestRuntimeCMixerTraceWriter()
        let native = RuntimeCMixerAudioEngine(sampleRate: 48_000, channelCount: 1,
            outputPolicy: policy, startsOutputHostOnDemand: false, traceWriter: trace)
        let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: scheduler)
        defer { gate.release(); engine.stop(); engine.load(song: nil) }
        let song = makeAsyncNormalPlaySong()
        let context = PlaybackStartContext(moduleTitle: song.title, songPosition: 0, patternIndex: 0, row: 1)
        engine.load(song: song, startContext: context)
        let first = expectation(description: "selected row finite Play")
        var firstStarted = false
        engine.requestPlay(from: context, loopEnabled: false, timingSession: nil) { value in
            firstStarted = value; first.fulfill()
        }
        XCTAssertTrue(engine.isPreparingPlayback)
        gate.release()
        await fulfillment(of: [first], timeout: 5)
        XCTAssertTrue(firstStarted)
        XCTAssertEqual(engine.currentPosition, song.position(orderIndex: 0, rowIndex: 1))
        XCTAssertTrue(native.hasRuntimeUserLoop)
        XCTAssertEqual(probe.values.filter { $0.kind == "constructorStarted" }.count, 0)

        let full = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000,
            initialPosition: song.position(orderIndex: 0, rowIndex: 1))
        XCTAssertTrue(full.generated)
        let core = RuntimeCMixerRenderCore(config: .init(sampleRate: 48_000, channelCount: 1),
            outputPolicy: policy)
        _ = core.configureAdapterEventSchedule(full.eventStorage, runtimeFrameOffset: 0,
            plannedSongEndFrame: full.plannedSongEndFrame)
        let musicalEnd = try XCTUnwrap(full.plannedSongEndFrame)
        let total = musicalEnd + RuntimeCMixerSongEndTailPolicy.defaultPolicy.tailFrames(sampleRate: 48_000) + 1
        var frame = 0
        while frame < total {
            let count = min(257, total - frame)
            let actual = native.renderForTesting(frameCount: count)
            let expected = renderRuntimePCM(core, frames: count)
            XCTAssertEqual(actual, expected, "finite PCM differs from full plan at frame \(frame)")
            frame += count
        }
        engine.advanceOneTick()
        XCTAssertEqual(engine.state, .stopped, "native finite completion must stop Engine")
        XCTAssertFalse(native.hasRuntimeUserLoop)
        engine.stop()
        // Finite playback publishes versioned native occurrences after host quiescence.
        let births = trace.events.compactMap { record -> RuntimeLoopNativeTraceOccurrence? in
            guard record.schemaVersion == 2, record.nativeTransportKind == "finite_song",
                  record.runtimeAction == "ordinary_native_occurrence",
                  let occurrence = record.loopOccurrence, occurrence.opcode == 0 else { return nil }
            return occurrence
        }
        let fullBirths = full.events.filter { if case .noteTrigger = $0.action { return true }; return false }
        XCTAssertEqual(births.count, fullBirths.count)
        XCTAssertEqual(births.map(\.sourceOrder), [0, 1])
        XCTAssertEqual(births.map(\.sourceRow), [1, 0])
        XCTAssertEqual(births.map(\.plannedRuntimeFrame), fullBirths.map { UInt64($0.scheduledFrame) })
        XCTAssertTrue(births.allSatisfy { $0.plannedRuntimeFrame == $0.appliedRuntimeFrame &&
            $0.disposition == 0 && $0.sourceAfter != nil })
        let second = expectation(description: "finite restart")
        var secondStarted = false
        engine.requestPlay(from: context, loopEnabled: false, timingSession: nil) { value in
            secondStarted = value; second.fulfill()
        }
        await fulfillment(of: [second], timeout: 5)
        XCTAssertTrue(secondStarted)
        XCTAssertTrue(native.hasRuntimeUserLoop)
        XCTAssertEqual(probe.values.filter { $0.kind == "constructorStarted" }.count, 0)
    }
}

extension SelectedOriginConsumerTests {
    @MainActor
    func testActualCoreAudioExecutedUserLoopContinuesWhileMainActorIsDelayed() throws {
        for rate in [44_100.0, 48_000] {
            let directory = URL(fileURLWithPath: "/private/tmp/vtx-general-loop-host-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent("loop.wav")
            let rows = [makePlaybackRow(index: 0, effectType: 1, effectParam: 1), makePlaybackRow(index: 1),
                makePlaybackRow(index: 2, note: 49, instrument: 1), makePlaybackRow(index: 3)]
            let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125, -0.125], baseSampleRate: 8363,
                loopStart: 0, loopLength: 4, loopType: 1)
            let instrument = PlaybackInstrument(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))
            let song = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: rows],
                instrumentsByIndex: [1: instrument], initialTiming: .init(speed: 3, bpm: 125))
            let trace = TestRuntimeCMixerTraceWriter()
            let output = RuntimeCMixerAudioEngine(sampleRate: rate, channelCount: 1,
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]),
                captureConfiguration: .init(url: url, pathName: "loop.wav", seconds: 2,
                    secondsPolicy: "test_explicit", configurationWarning: nil),
                callbackDiagnostics: .init(minimalCallbackMode: false, outputBufferVerificationEnabled: true), traceWriter: trace)
            let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false)
            defer { engine.stop(); engine.load(song: nil) }
            let context = PlaybackStartContext(moduleTitle: song.title, songPosition: 0, patternIndex: 0, row: 2)
            engine.load(song: song, startContext: context, loopEnabled: true)
            engine.play(from: context, loopEnabled: true, timingSession: nil)
            XCTAssertTrue(engine.isPatternLoopPlaybackActive)
            XCTAssertTrue(output.hasRuntimeUserLoop)
            XCTAssertEqual(trace.events.last { $0.runtimeAction == "backend_start" }?.runtimeOutputHostStartStatus, 0)
            // No MainActor tick/notification can refill or acknowledge during this delay.
            Thread.sleep(forTimeInterval: 1.2)
            let follow = try XCTUnwrap(output.runtimeUserLoopPosition())
            XCTAssertGreaterThan(follow.nativeFrame, UInt64(rate))
            XCTAssertNil(output.consumeRuntimeUserLoopFailure())
            engine.advanceOneTick()
            let snapshot = output.quiescedSnapshotForTesting()
            XCTAssertEqual(snapshot.callbackLockFailureCount, 0)
            XCTAssertEqual(snapshot.failedRenderCount, 0)
            XCTAssertEqual(snapshot.outputBufferCopyFailureCount, 0)
            XCTAssertEqual(snapshot.outputBufferCopyScratchOutputHashMatches, true)
            XCTAssertGreaterThan(snapshot.outputBufferCopyAttemptCount, 0)
            engine.stop()
            let captured = try parsePCM16WAV(Data(contentsOf: url))
            let visits = [2, 3] + (0..<3).flatMap { _ in [0, 1, 2, 3] }
            let expanded = makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: visits.enumerated().map {
                PlaybackRow(index: $0.offset, cells: rows[$0.element].cells)
            }], instrumentsByIndex: [1: instrument], initialTiming: .init(speed: 3, bpm: 125))
            let oracle = RuntimeCMixerAdapterEventPlan.make(song: expanded, sampleRate: rate)
            let core = RuntimeCMixerRenderCore(config: .init(sampleRate: rate, channelCount: 1),
                outputPolicy: .resolve(environment: [RuntimeCMixerOutputPolicy.gainEnvironmentKey: "1"]))
            _ = core.configureAdapterEventSchedule(oracle.eventStorage, runtimeFrameOffset: 0)
            let total = try XCTUnwrap(oracle.plannedSongEndFrame)
            var pcm = [Float]()
            while pcm.count < total { pcm += renderRuntimePCM(core, frames: min(997, total - pcm.count)) }
            let expected = try parsePCM16WAV(MixerWAVExporter.pcm16WAVData(from:
                .init(config: .init(sampleRate: rate, channelCount: 1), frameCount: pcm.count, interleavedPCM: pcm)))
            XCTAssertEqual(Array(captured.samples.prefix(expected.samples.count)), expected.samples)
        }
    }

    /// Negative control: the rejected frozen iteration has a reproducible stale
    /// source target. This pins the design gap; it does not qualify user Loop.
    func testFrozenIterationCounterexampleRetainsFrame18241Witness() throws {
        let sample = makePlaybackSample(pcm: [0.25, -0.25, 0.125, -0.125], baseSampleRate: 8363,
            loopStart: 0, loopLength: 4, loopType: 1)
        let pattern = [makePlaybackRow(index: 0, effectType: 1, effectParam: 1), makePlaybackRow(index: 1),
            makePlaybackRow(index: 2, note: 49, instrument: 1), makePlaybackRow(index: 3)]
        func song(_ visits: [Int]) -> PlaybackSong {
            makePlaybackSong(orderPatternIndices: [0], patternRowsByIndex: [0: visits.enumerated().map {
                PlaybackRow(index: $0.offset, cells: pattern[$0.element].cells)
            }], instrumentsByIndex: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))], initialTiming: .init(speed: 3, bpm: 125))
        }
        let templateSong = song([2, 3, 0, 1, 2, 3])
        let template = RuntimeCMixerAdapterEventPlan.make(song: templateSong, sampleRate: 48_000)
        let oracle = RuntimeCMixerAdapterEventPlan.make(song: song([2, 3, 0, 1, 2, 3, 0, 1, 2, 3]), sampleRate: 48_000)
        let cores = (0..<2).map { _ in RuntimeCMixerRenderCore(config: .init(sampleRate: 48_000, channelCount: 1)) }
        let loop = RuntimeCMixerAdapterEventLoopRange(
            playbackRange: try XCTUnwrap(templateSong.patternLoopRange(containing: templateSong.startPosition!)),
            plannedStartFrame: 5_760, plannedEndFrame: 17_280,
            events: template.events.filter { $0.scheduledFrame >= 5_760 })
        _ = cores[0].configureAdapterEventSchedule(template.eventStorage, runtimeFrameOffset: 0, loopRange: loop)
        _ = cores[1].configureAdapterEventSchedule(oracle.eventStorage, runtimeFrameOffset: 0)
        var firstDifference: Int?
        for row in 0..<10 {
            let actual = renderRuntimePCM(cores[0], frames: 2_880), expected = renderRuntimePCM(cores[1], frames: 2_880)
            if firstDifference == nil, let index = zip(actual, expected).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset {
                firstDifference = row * 2_880 + index
            }
        }
        XCTAssertEqual(firstDifference, 18_241)
    }
}

extension SelectedOriginConsumerTests {
    func testImmutableSemanticOwnerPreservesValueEqualityCoWAndFinalAliasRetirement() throws {
        let song = makeRuntimeAdapterPlaybackSong(patternIndex: 0)
        var runtime: RuntimeCMixerAdapterEventPlan? = .make(song: song, sampleRate: 48_000)
        let independentlyEqual = RuntimeCMixerAdapterEventPlan.make(song: song, sampleRate: 48_000)
        XCTAssertEqual(runtime, independentlyEqual)
        var alias = runtime
        weak var owner = runtime?.semanticPlanOwnerForTesting
        XCTAssertNotNil(owner)
        var extracted = runtime?.plan
        extracted?.noteOnlyEventIndices.insert(999)
        var different: RuntimeCMixerAdapterEventPlan? = .init(generated: true, sampleRate: 48_000,
            plannedSongEndFrame: runtime?.plannedSongEndFrame, plannedEventCount: runtime!.plannedEventCount,
            events: runtime!.events, categories: runtime!.categories, plan: extracted)
        XCTAssertNotEqual(runtime, different)
        XCTAssertFalse(runtime!.plan!.noteOnlyEventIndices.contains(999))
        XCTAssertFalse(alias!.plan!.noteOnlyEventIndices.contains(999))
        different = nil; extracted = nil
        runtime = nil
        XCTAssertNotNil(owner)
        alias = nil
        XCTAssertNil(owner)
    }

    @MainActor
    func testKnownSelectedLaunchOriginUsesOneActualConstructor() throws {
        let song = makePlaybackSong(orderPatternIndices: [0, 1], patternRowCounts: [0: 4, 1: 4])
        let output = ProductionPreparationTestAudioOutput(), probe = ProductionPreparationTestProbe()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let engine = PlaybackEngine(audioEngine: output, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks))
        let request = PlaybackDebugStartRequest(orderIndex: 1, rowIndex: 2)
        let context = try XCTUnwrap(engine.startContext(for: request, in: song))
        engine.load(song: song, startContext: context)
        engine.seek(to: request, autoplay: true)
        XCTAssertEqual(probe.values.filter { $0.kind == "constructorStarted" }.count, 1)
        XCTAssertEqual(output.plan?.plan?.diagnostics.rowMappings.first?.source, .init(orderIndex: 1, patternIndex: 1, rowIndex: 2))
        engine.stop(); engine.load(song: nil)
    }
}

extension SelectedOriginConsumerTests {
    @MainActor
    func testPublicCompositionEditsReuseAndRebuildThroughNativeConsumer() throws {
        let base = BlankTrackerDocument.makeDefault(), identity = UUID()
        let sample = makePlaybackSample(pcm: [0.25, -0.25], baseSampleRate: 8363,
            loopStart: 0, loopLength: 2, loopType: 1)
        let cells = (0..<64).map { _ in (0..<4).map { _ in
            XMPatternEventCell(note: 49, instrument: 1, volumeColumn: 0, effectType: 4, effectParam: 0x47)
        } }
        var document = BlankTrackerDocument(title: "Public composition workflow v1", songLength: 16,
            currentPosition: 0, restartPosition: 0, currentPatternIndex: 0, tempo: 125, speed: 6,
            orderTable: Array(0..<16), selection: base.selection,
            instrumentPalette: [1: .init(index: 1, samples: [sample], noteSampleMap: Array(repeating: 0, count: 96))],
            patterns: (0..<16).map { .init(index: $0, rowCount: 64, channels: 4, rows: cells) })
        let native = RuntimeCMixerAudioEngine(sampleRate: 48_000, channelCount: 1, startsOutputHostOnDemand: false)
        let probe = ProductionPreparationTestProbe()
        var hooks = RuntimeAdapterPlanPreparationHooks(); hooks.receipt = { probe.record($0) }
        let engine = PlaybackEngine(audioEngine: native, startsRealtimeTimer: false,
            runtimeAdapterPlanPrewarmScheduler: DispatchQueueRuntimeAdapterPlanPrewarmScheduler(hooks: hooks))
        let editor = EditableDocumentEditCoordinator(contextProvider: {
            .editable(document: document, isPlaybackActive: engine.state.isPlaying)
        }, documentApplyHandler: { document = $0 })
        var measurements = [[String: Any]]()
        func run(_ name: String, order: Int = 0, expectedConstructors: Int, edit: () -> Void = {}) {
            let before = probe.values.filter { $0.kind == "constructorStarted" }.count
            let start = DispatchTime.now().uptimeNanoseconds
            edit()
            let song = EditablePlaybackSongBuilder.build(from: document)
            let context = PlaybackStartContext(moduleTitle: song.title, songPosition: order, patternIndex: order, row: 0)
            engine.loadEditableSnapshot(song: song, identity: identity, startContext: context,
                loopEnabled: false, timingSession: nil)
            engine.play(from: context)
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            XCTAssertTrue(engine.state.isPlaying)
            XCTAssertEqual(engine.currentPosition?.orderIndex, order)
            XCTAssertTrue(native.renderForTesting(frameCount: 64).contains { $0 != 0 })
            engine.stop()
            let constructors = probe.values.filter { $0.kind == "constructorStarted" }.count - before
            XCTAssertEqual(constructors, expectedConstructors)
            measurements.append(["scenario": name, "edit_build_load_play_api_ms": elapsed,
                "constructors": constructors, "start_order": order])
        }
        run("initial", expectedConstructors: 1)
        for iteration in 0..<5 {
            run("unchanged_replay", expectedConstructors: 0)
            run("early_edit_to_early_play", expectedConstructors: 1) {
                var updated = document
                XCTAssertTrue(updated.enterNote(trackerKey: iteration % 2 == 0 ? "w" : "e", octave: 4,
                    row: 0, channel: 0, patternIndex: 0))
                XCTAssertTrue(editor.applyEdit(label: "Enter Note") { document in
                    document = updated
                    return true
                })
            }
            run("late_edit_to_early_play", expectedConstructors: 1) {
                var updated = document
                XCTAssertTrue(updated.enterNote(trackerKey: iteration % 2 == 0 ? "w" : "e", octave: 4,
                    row: 63, channel: 0, patternIndex: 15))
                XCTAssertTrue(editor.applyEdit(label: "Enter Note") { document in
                    document = updated
                    return true
                })
            }
            run("sample_volume_to_selected_late_play", order: 15, expectedConstructors: 1) {
                XCTAssertTrue(editor.setSampleVolume(instrumentAt: 0, sampleAt: 0, volume: UInt8(40 + iteration)))
            }
            run("selected_late_replay", order: 15, expectedConstructors: 0)
            // Three document edits coalesce into one source preparation at next Play.
            run("rapid_edits_to_early_play", expectedConstructors: 1) {
                for row in 1...3 {
                    var updated = document
                    XCTAssertTrue(updated.enterNote(trackerKey: iteration % 2 == 0 ? "w" : "e", octave: 4,
                        row: row, channel: 0, patternIndex: 0))
                    XCTAssertTrue(editor.applyEdit(label: "Enter Note") { document in
                        document = updated
                        return true
                    })
                }
            }
        }
        XCTAssertFalse(editor.applyEdit(label: "No-op") { document in
            document = document
            return true
        })
        engine.load(song: nil)
        if let path = ProcessInfo.processInfo.environment["VTX_PLANNING_EVIDENCE_ROOT"] {
            let root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard root.path.hasPrefix("/private/tmp/vtx-") || root.path.hasPrefix("/tmp/vtx-") else {
                XCTFail("Planning evidence must use the designated temporary evidence root")
                return
            }
            let report: [String: Any] = ["fixture": "public-composition-workflow-v1", "orders": 16,
                "rows_per_pattern": 64, "channels": 4, "rate": 48_000, "actual_host": false,
                "endpoint": "synchronous edit + builder + load + Play API; native test consumer", "measurements": measurements]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: root.appendingPathComponent("workflow-\(UUID().uuidString).json"), options: .withoutOverwriting)
        }
    }
}
