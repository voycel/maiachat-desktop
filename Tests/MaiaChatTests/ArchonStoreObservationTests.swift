import Foundation
import Observation
import os
import Testing
@testable import MaiaChat
@testable import MaiaCore

@MainActor
struct ArchonStoreObservationTests {
    private func makeIsolatedApp() -> AppModel {
        let suite = "com.maiachat.tests.archon.\(UUID().uuidString)"
        let app = AppModel()
        app.studioStore.useIsolatedWorkspaceManager(defaultsSuiteName: suite)
        app.archonStore.configure(app: app)
        return app
    }

    @Test func discoveryOfferDoesNotMutateObservableStateOrTriggerRenderLoop() {
        let app = makeIsolatedApp()
        let archon = app.archonStore
        archon.config.offerInlineDelegate = true

        var session = LocalSession(
            title: "Transient Failure Session",
            modelID: "qwen4-35b",
            workspacePath: "/tmp/archon-test"
        )
        session.lastStatus = .failed
        session.lastError = "HTTP 429 rate limit exceeded"
        app.studioStore.sessions = [session]
        app.studioStore.activeSessionID = session.id

        let invalidations = OSAllocatedUnfairLock(initialState: 0)
        var offer: ArchonDiscoveryOffer?

        withObservationTracking {
            _ = archon.watchedSessions
            offer = archon.discoveryOffer(for: session)
        } onChange: {
            invalidations.withLock { $0 += 1 }
        }

        // Calling discoveryOffer(for:) inside a SwiftUI body render pass must NEVER invalidate watchedSessions.
        #expect(invalidations.withLock { $0 } == 0)
        #expect(offer != nil)
        #expect(offer?.capability == .transientErrorRecovery)
        #expect(archon.watchedSessions.isEmpty)

        // Repeated calls during consecutive render passes also must never mutate or invalidate.
        for _ in 0..<25 {
            let next = archon.discoveryOffer(for: session)
            #expect(next?.sessionID == session.id)
        }
        #expect(invalidations.withLock { $0 } == 0)
    }

    @Test func refreshWatchedSessionsIsIdempotentWhenStateUnchanged() {
        let app = makeIsolatedApp()
        let archon = app.archonStore

        let session = LocalSession(
            title: "Idle Session",
            modelID: "qwen4-35b",
            workspacePath: "/tmp/archon-idle"
        )
        app.studioStore.sessions = [session]
        archon.refreshWatchedSessions()
        #expect(archon.watchedSessions.count == 1)

        let invalidations = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = archon.watchedSessions
            _ = archon.unreadDigest
        } onChange: {
            invalidations.withLock { $0 += 1 }
        }

        archon.refreshWatchedSessions()
        #expect(invalidations.withLock { $0 } == 0)
    }
}
