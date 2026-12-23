// Contract tests for EventHook matching, locked store persistence, and config defaults.
// Verifies wildcard dedupe, stateChanged semantics, corrupt hooks.json protection, and legacy config decode.

import ExteroCore
import Foundation
import XCTest

final class HookTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeTempStore() throws -> TimelineStore {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("extero-hook-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return TimelineStore(homeURL: url)
    }

    func testHasStateChange() {
        let base = DesktopState(timestamp: t0, presence: .active, audioMode: .none, place: .deskDocked, idleSeconds: 1, frontmostApp: "Xcode")
        XCTAssertFalse(EventHook.hasStateChange(state: base, previousState: nil))

        let sameTriplet = DesktopState(timestamp: t0.addingTimeInterval(5), presence: .active, audioMode: .none, place: .deskDocked, idleSeconds: 12, frontmostApp: "Safari")
        XCTAssertFalse(EventHook.hasStateChange(state: sameTriplet, previousState: base))

        let presenceDiff = DesktopState(timestamp: t0.addingTimeInterval(5), presence: .idle, audioMode: .none, place: .deskDocked)
        XCTAssertTrue(EventHook.hasStateChange(state: presenceDiff, previousState: base))

        let audioDiff = DesktopState(timestamp: t0.addingTimeInterval(5), presence: .active, audioMode: .micInput, place: .deskDocked)
        XCTAssertTrue(EventHook.hasStateChange(state: audioDiff, previousState: base))

        let placeDiff = DesktopState(timestamp: t0.addingTimeInterval(5), presence: .active, audioMode: .none, place: .mobile)
        XCTAssertTrue(EventHook.hasStateChange(state: placeDiff, previousState: base))
    }

    func testEventHookMatchesEventsWildcardAndStateChanged() {
        let hooks = [
            EventHook(id: "exact", on: ["userLeft"], command: "echo left"),
            EventHook(id: "wild", on: ["*", "userLeft"], command: "echo all"),
            EventHook(id: "state", on: ["stateChanged"], command: "echo state")
        ]
        let s0 = DesktopState(timestamp: t0, presence: .active, audioMode: .none, place: .deskDocked)
        let s1 = DesktopState(timestamp: t0.addingTimeInterval(5), presence: .away, audioMode: .none, place: .deskDocked)
        let evt = StateEvent(timestamp: t0.addingTimeInterval(5), kind: .userLeft, fromPresence: .active, toPresence: .away)

        // With previousState == nil, stateChanged must not fire; exact + wild fire once each
        let first = EventHook.match(hooks: hooks, events: [evt], state: s1, previousState: nil)
        XCTAssertEqual(first.map(\.hook.id), ["exact", "wild"])
        XCTAssertEqual(first.map(\.payload.trigger), ["userLeft", "userLeft"])

        // Identical state emits nothing
        XCTAssertTrue(EventHook.match(hooks: hooks, events: [], state: s1, previousState: s1).isEmpty)

        // Presence/audioMode/place change triggers stateChanged only (not "*")
        let changed = EventHook.match(hooks: hooks, events: [], state: s1, previousState: s0)
        XCTAssertEqual(changed.map(\.hook.id), ["state"])
        XCTAssertEqual(changed.first?.payload.trigger, "stateChanged")
        XCTAssertNil(changed.first?.payload.event)

        let audioChanged = DesktopState(timestamp: t0.addingTimeInterval(10), presence: .active, audioMode: .duplex, place: .deskDocked)
        XCTAssertEqual(EventHook.match(hooks: hooks, events: [], state: audioChanged, previousState: s0).map(\.hook.id), ["state"])

        let placeChanged = DesktopState(timestamp: t0.addingTimeInterval(12), presence: .active, audioMode: .none, place: .mobile)
        XCTAssertEqual(EventHook.match(hooks: hooks, events: [], state: placeChanged, previousState: s0).map(\.hook.id), ["state"])
    }

    func testHookStoreCRUDAndCorruptFileThrowsWithoutWiping() throws {
        let store = try makeTempStore()
        XCTAssertTrue(try store.loadHooksOrThrow().isEmpty)
        try store.upsertHook(EventHook(id: "h1", on: ["userLeft"], command: "echo 1"))
        XCTAssertEqual(try store.loadHooksOrThrow().count, 1)

        try store.upsertHook(EventHook(id: "h1", on: ["*"], command: "echo 2"))
        XCTAssertEqual(store.loadHooks().count, 1)
        XCTAssertEqual(store.loadHooks().first?.command, "echo 2")

        XCTAssertTrue(try store.deleteHook(id: "h1"))
        XCTAssertFalse(try store.deleteHook(id: "h1"))
        XCTAssertTrue(store.loadHooks().isEmpty)

        let corrupt = "{broken json"
        try corrupt.write(to: store.hooksURL, atomically: true, encoding: .utf8)
        XCTAssertNil(TimelineStore.decodeHooks(store.hooksRawData()))
        XCTAssertThrowsError(try store.loadHooksOrThrow())
        XCTAssertThrowsError(try store.upsertHook(EventHook(id: "h2", on: ["*"], command: "echo 3")))
        XCTAssertThrowsError(try store.deleteHook(id: "h2"))
        XCTAssertEqual(try String(contentsOf: store.hooksURL, encoding: .utf8), corrupt)
    }

    func testLegacyConfigIgnoresWebhookCommandAndDefaultsAllowHooksTrue() throws {
        let store = try makeTempStore()
        try store.ensureDirectories()
        try #"{"sampleIntervalSeconds": 2.0, "webhookCommand": "echo old"}"#.write(to: store.configURL, atomically: true, encoding: .utf8)
        let cfg = store.loadConfig()
        XCTAssertEqual(cfg.sampleIntervalSeconds, 2.0)
        XCTAssertTrue(cfg.allowHooks)

        try #"{"allowTriggerCommands": false}"#.write(to: store.configURL, atomically: true, encoding: .utf8)
        XCTAssertFalse(store.loadConfig().allowHooks)
    }
}
