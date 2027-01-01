import AppKit
import Foundation
import MaiaCore

/// Multi-session background runtime helpers and Archon integration bridge on `WorkspaceStudioStore`.
extension WorkspaceStudioStore {
    // MARK: - Multi-Session Runtime Snapshot / Restore

    func snapshotActiveRuntimeToBackground() {
        guard let activeID = activeSessionID, executionTarget == .thisMac else { return }
        var rt = sessionRuntimes[activeID] ?? StudioSessionRuntime(sessionID: activeID)
        rt.isRunning = isRunning
        if isRunning {
            rt.status = pendingApproval != nil ? .waitingApproval : .running
        } else if error != nil {
            rt.status = .failed
        } else if pausedRunNotice != nil {
            rt.status = .paused
        } else {
            rt.status = .idle
        }
        rt.currentIteration = currentIteration
        rt.currentMaxIterations = currentMaxIterations
        rt.currentRole = currentRole
        rt.currentPhaseSummary = currentPhaseSummary
        rt.currentRouteLabel = currentRouteLabel
        rt.runStatusNotice = runStatusNotice
        rt.pausedRunNotice = pausedRunNotice
        rt.streamingText = streamingText
        rt.streamingReasoning = streamingReasoning
        rt.activeToolSteps = activeToolSteps
        rt.pendingApproval = pendingApproval
        rt.workspaceApprovedTools = workspaceApprovedTools
        rt.verificationNote = verificationNote
        rt.escalationNote = escalationNote
        rt.error = error
        rt.isQuotaErrorBanner = isQuotaErrorBanner
        rt.lastSubmittedPrompt = lastSubmittedPrompt
        rt.messages = messages
        rt.workspacePath = workspaceURL?.path
        rt.routeTarget = primaryRoute
        sessionRuntimes[activeID] = rt
    }

    func restoreForeground(from rt: StudioSessionRuntime, fallbackMessages: [LocalChatMessage]) {
        isRunning = rt.isRunning
        currentIteration = rt.currentIteration
        currentMaxIterations = rt.currentMaxIterations
        currentRole = rt.currentRole
        currentPhaseSummary = rt.currentPhaseSummary
        currentRouteLabel = rt.currentRouteLabel
        runStatusNotice = rt.runStatusNotice
        pausedRunNotice = rt.pausedRunNotice
        streamingText = rt.streamingText
        streamingReasoning = rt.streamingReasoning
        activeToolSteps = rt.activeToolSteps
        pendingApproval = rt.pendingApproval
        workspaceApprovedTools = rt.workspaceApprovedTools
        verificationNote = rt.verificationNote
        escalationNote = rt.escalationNote
        error = rt.error
        isQuotaErrorBanner = rt.isQuotaErrorBanner
        lastSubmittedPrompt = rt.lastSubmittedPrompt
        messages = rt.messages.isEmpty ? fallbackMessages : rt.messages
    }

    func updateToolStep(id: String, state: StudioToolStep.State, forSessionID sessionID: String) {
        if let idx = sessionRuntimes[sessionID]?.activeToolSteps.firstIndex(where: { $0.id == id }) {
            sessionRuntimes[sessionID]?.activeToolSteps[idx].state = state
        }
        if activeSessionID == sessionID,
           let idx = activeToolSteps.firstIndex(where: { $0.id == id }) {
            activeToolSteps[idx].state = state
        }
    }

    func recordRunError(_ message: String, forSessionID sessionID: String) {
        sessionRuntimes[sessionID]?.error = message
        sessionRuntimes[sessionID]?.isQuotaErrorBanner = StudioErrorClassifier.isQuotaOrRateLimitError(message)
        sessionRuntimes[sessionID]?.status = .failed
        sessionRuntimes[sessionID]?.lastStoppedAt = Date()
        if activeSessionID == sessionID {
            error = message
            isQuotaErrorBanner = StudioErrorClassifier.isQuotaOrRateLimitError(message)
        }
        onSessionNeedsArchonCheck?(sessionID)
    }

    func stopSessionRun(sessionID: String) {
        resolvePendingApprovalIfNeeded(false, forSessionID: sessionID)
        sessionTasks[sessionID]?.cancel()
        sessionTasks.removeValue(forKey: sessionID)
        if activeSessionID == sessionID {
            runTask = nil
            pendingApproval = nil
        }

        if var rt = sessionRuntimes[sessionID], rt.isRunning {
            if !rt.streamingText.isEmpty {
                rt.messages.append(LocalChatMessage(
                    role: .assistant,
                    content: rt.streamingText,
                    reasoning: rt.streamingReasoning.isEmpty ? nil : rt.streamingReasoning,
                    authorLabel: rt.currentRouteLabel
                ))
            }
            rt.streamingText = ""
            rt.streamingReasoning = ""
            rt.currentRole = nil
            rt.currentPhaseSummary = nil
            rt.runStatusNotice = nil
            rt.pendingApproval = nil
            rt.isRunning = false
            rt.status = .paused
            rt.lastStoppedAt = Date()
            sessionRuntimes[sessionID] = rt
            if activeSessionID == sessionID {
                messages = rt.messages
                streamingText = ""
                streamingReasoning = ""
                currentRole = nil
                currentPhaseSummary = nil
                runStatusNotice = nil
                isRunning = false
            }
            persistSessionRuntime(sessionID: sessionID)
        } else if activeSessionID == sessionID && isRunning {
            if !streamingText.isEmpty {
                messages.append(LocalChatMessage(
                    role: .assistant,
                    content: streamingText,
                    reasoning: streamingReasoning.isEmpty ? nil : streamingReasoning,
                    authorLabel: currentRouteLabel,
                    telemetry: liveTelemetry
                ))
            }
            streamingText = ""
            streamingReasoning = ""
            currentRole = nil
            currentPhaseSummary = nil
            runStatusNotice = nil
            isRunning = false
            persistSessionRuntime(sessionID: sessionID)
        }
    }

    func finishSessionRun(sessionID: String, workspaceURL: URL?, archonSentLast: Bool) {
        sessionTasks.removeValue(forKey: sessionID)
        resolvePendingApprovalIfNeeded(false, forSessionID: sessionID)
        if var rt = sessionRuntimes[sessionID] {
            rt.isRunning = false
            rt.currentRole = nil
            rt.currentPhaseSummary = nil
            rt.pendingApproval = nil
            rt.lastStoppedAt = Date()
            if rt.error != nil {
                rt.status = .failed
            } else if rt.pausedRunNotice != nil {
                rt.status = .paused
            } else {
                rt.status = .idle
            }
            sessionRuntimes[sessionID] = rt
        }
        if activeSessionID == sessionID {
            isRunning = false
            currentRole = nil
            currentPhaseSummary = nil
            pendingApproval = nil
            runTask = nil
        }
        let shouldMarkUnread = activeSessionID != sessionID || !isCodeStudioVisible
        if shouldMarkUnread {
            if let idx = sessions.firstIndex(where: { $0.id == sessionID }) {
                sessions[idx].hasUnread = true
            }
        }
        persistSessionRuntime(
            sessionID: sessionID,
            archonSentLast: archonSentLast,
            markUnread: shouldMarkUnread ? true : nil
        )
        onSessionNeedsArchonCheck?(sessionID)
    }

    func persistSessionRuntime(
        sessionID: String,
        archonSentLast: Bool? = nil,
        markUnread: Bool? = nil
    ) {
        let runtime = sessionRuntimes[sessionID]
        let msgs = runtime?.messages ?? (activeSessionID == sessionID ? messages : nil)
        let routeComp = (runtime?.routeTarget ?? (activeSessionID == sessionID ? primaryRoute : nil))?.persistedComponents
        Task { [weak self] in
            guard let self else { return }
            let existing = await self.sessionStore.session(id: sessionID)
            guard var updated = existing else { return }
            if let msgs { updated.messages = msgs }
            if let rt = runtime {
                updated.lastStoppedAt = rt.lastStoppedAt
                updated.lastError = rt.error
                updated.lastStatus = rt.status
                if let wp = rt.workspacePath { updated.workspacePath = wp }
            } else {
                updated.lastStoppedAt = Date()
            }
            if let archonSentLast {
                updated.lastSenderIsArchon = archonSentLast
            }
            if let markUnread {
                updated.hasUnread = markUnread
            }
            if let routeComp {
                updated.routeEndpointID = routeComp.endpointID
                updated.routeProvider = routeComp.provider
                updated.routeLabel = routeComp.label
                updated.modelID = routeComp.modelID
            }
            try? await self.sessionStore.upsert(updated)
            let reloaded = await self.sessionStore.loadAll().filter { s in
                guard let path = s.workspacePath, !path.isEmpty else { return true }
                return !WorkspaceManager.isInternalAgentDirectory(path)
            }
            self.sessions = reloaded
        }
    }

    // MARK: - Pinning, Unread State & Sidebar Session Groups

    /// Preloads persisted local coding threads on app startup so Archon and the sidebar
    /// display Pinned / Active / Idle sessions immediately on launch.
    func preloadSessionsForArchon() async {
        guard sessions.isEmpty else { return }
        let all = await sessionStore.loadAll()
        sessions = all.filter { s in
            guard let path = s.workspacePath, !path.isEmpty else { return true }
            return !WorkspaceManager.isInternalAgentDirectory(path)
        }
    }

    func isSessionActive(_ session: LocalSession) -> Bool {
        let status = sessionStatus(for: session)
        return status == .running || status == .waitingApproval
    }

    var pinnedSidebarSessions: [LocalSession] {
        sessions
            .filter { $0.pinned && !$0.archived }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var activeSidebarSessions: [LocalSession] {
        sessions
            .filter { !$0.pinned && !$0.archived && isSessionActive($0) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var idleSidebarSessions: [LocalSession] {
        sessions
            .filter { session in
                guard !session.pinned && !session.archived && !isSessionActive(session) else { return false }
                let hasContent = !session.messages.isEmpty || session.hasUnread
                let hasCustomTitle = session.title != "New Local Chat" && session.title != "New Coding Thread" && session.title != "New Chat"
                return hasContent || hasCustomTitle
            }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    var archivedSidebarSessions: [LocalSession] {
        sessions
            .filter(\.archived)
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Returns all non-archived sessions associated with a local project folder (for the expandable Projects tree).
    func sessions(forWorkspacePath path: String) -> [LocalSession] {
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        return sessions
            .filter { session in
                guard !session.archived, let ws = session.workspacePath, !ws.isEmpty else { return false }
                let candidate = URL(fileURLWithPath: ws).standardizedFileURL.path
                guard candidate == normalized else { return false }
                let hasContent = !session.messages.isEmpty || session.hasUnread || session.pinned || isSessionActive(session)
                let hasCustomTitle = session.title != "New Local Chat" && session.title != "New Coding Thread" && session.title != "New Chat"
                return hasContent || hasCustomTitle
            }
            .sorted { lhs, rhs in
                if lhs.pinned != rhs.pinned { return lhs.pinned }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    func renameSession(id sessionID: String, title rawTitle: String) {
        let cleaned = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        if let idx = sessions.firstIndex(where: { $0.id == sessionID }) {
            sessions[idx].title = cleaned
        }
        Task { [weak self] in
            guard let self, var target = await self.sessionStore.session(id: sessionID) else { return }
            target.title = cleaned
            try? await self.sessionStore.upsert(target)
            self.sessions = await self.sessionStore.loadAll().filter { s in
                guard let path = s.workspacePath, !path.isEmpty else { return true }
                return !WorkspaceManager.isInternalAgentDirectory(path)
            }
        }
    }

    func toggleUnreadSession(_ sessionID: String) {
        if let current = sessions.first(where: { $0.id == sessionID }), current.hasUnread {
            markSessionRead(sessionID)
        } else {
            markSessionUnread(sessionID)
        }
    }

    func setSessionArchived(_ sessionID: String, archived: Bool) {
        if let idx = sessions.firstIndex(where: { $0.id == sessionID }) {
            sessions[idx].archived = archived
            if archived { sessions[idx].pinned = false }
        }
        notice = archived ? "Conversation archived" : "Conversation restored from archive"
        Task { [weak self] in
            guard let self, var target = await self.sessionStore.session(id: sessionID) else { return }
            target.archived = archived
            if archived { target.pinned = false }
            try? await self.sessionStore.upsert(target)
            self.sessions = await self.sessionStore.loadAll().filter { s in
                guard let path = s.workspacePath, !path.isEmpty else { return true }
                return !WorkspaceManager.isInternalAgentDirectory(path)
            }
        }
    }

    /// Forks a session by copying its messages, workspace, mode, and model route into a new session.
    @discardableResult
    func forkSession(_ sessionID: String) async -> LocalSession? {
        let fetched: LocalSession?
        if let local = sessions.first(where: { $0.id == sessionID }) {
            fetched = local
        } else {
            fetched = await sessionStore.session(id: sessionID)
        }
        guard let source = fetched else { return nil }
        snapshotActiveRuntimeToBackground()
        let baseTitle = source.title.hasSuffix(" (Fork)") ? source.title : "\(source.title) (Fork)"
        let forked = LocalSession(
            title: baseTitle,
            engineID: source.engineID,
            modelID: source.modelID,
            mode: source.mode,
            workspacePath: source.workspacePath,
            executionTarget: source.executionTarget,
            cloudProjectID: source.cloudProjectID,
            cloudTaskKey: nil,
            messages: source.messages,
            pinned: false,
            archived: false,
            hasUnread: false,
            routeEndpointID: source.routeEndpointID,
            routeProvider: source.routeProvider,
            routeLabel: source.routeLabel
        )
        try? await sessionStore.upsert(forked)
        sessions = await sessionStore.loadAll().filter { s in
            guard let path = s.workspacePath, !path.isEmpty else { return true }
            return !WorkspaceManager.isInternalAgentDirectory(path)
        }
        selectSession(forked, syncWorkspace: true)
        notice = "Forked session “\(source.title)”"
        return forked
    }

    /// Splits a session into a clean continuation thread carrying the latest exchange as context.
    @discardableResult
    func splitSession(_ sessionID: String) async -> LocalSession? {
        let fetched: LocalSession?
        if let local = sessions.first(where: { $0.id == sessionID }) {
            fetched = local
        } else {
            fetched = await sessionStore.session(id: sessionID)
        }
        guard let source = fetched else { return nil }
        snapshotActiveRuntimeToBackground()
        let tailMessages = Array(source.messages.suffix(4))
        let split = LocalSession(
            title: "\(source.title) (Split)",
            engineID: source.engineID,
            modelID: source.modelID,
            mode: source.mode,
            workspacePath: source.workspacePath,
            executionTarget: source.executionTarget,
            cloudProjectID: source.cloudProjectID,
            cloudTaskKey: nil,
            messages: tailMessages,
            pinned: false,
            archived: false,
            hasUnread: false,
            routeEndpointID: source.routeEndpointID,
            routeProvider: source.routeProvider,
            routeLabel: source.routeLabel
        )
        try? await sessionStore.upsert(split)
        sessions = await sessionStore.loadAll().filter { s in
            guard let path = s.workspacePath, !path.isEmpty else { return true }
            return !WorkspaceManager.isInternalAgentDirectory(path)
        }
        selectSession(split, syncWorkspace: true)
        notice = "Split into a new thread from “\(source.title)”"
        return split
    }

    private func resolvedMessages(for sessionID: String) -> (title: String, messages: [LocalChatMessage])? {
        guard let source = sessions.first(where: { $0.id == sessionID }) else { return nil }
        if sessionID == activeSessionID && !messages.isEmpty {
            return (source.title, messages)
        }
        if let rtMessages = sessionRuntimes[sessionID]?.messages, !rtMessages.isEmpty {
            return (source.title, rtMessages)
        }
        return (source.title, source.messages)
    }

    func copySessionTranscript(_ sessionID: String, includeReasoning: Bool? = nil) {
        guard let resolved = resolvedMessages(for: sessionID) else { return }
        let md = ChatTranscriptExporter.exportLocalSessionMarkdown(
            title: resolved.title,
            messages: resolved.messages,
            includeReasoning: includeReasoning ?? showReasoning
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(md, forType: .string)
        notice = "Copied entire chat as Markdown"
    }

    func exportSessionAsMarkdown(_ sessionID: String, includeReasoning: Bool? = nil) {
        guard let resolved = resolvedMessages(for: sessionID) else { return }
        let md = ChatTranscriptExporter.exportLocalSessionMarkdown(
            title: resolved.title,
            messages: resolved.messages,
            includeReasoning: includeReasoning ?? showReasoning
        )
        if let url = ExportFileSaver.saveMarkdownOrText(
            md,
            suggestedTitle: resolved.title,
            fallbackBaseName: "maiachat-chat",
            panelTitle: "Export Chat as Markdown"
        ) {
            notice = "Exported \(url.lastPathComponent)"
        }
    }

    func copyLastAssistantReply(_ sessionID: String) {
        guard let resolved = resolvedMessages(for: sessionID),
              let last = resolved.messages.last(where: { $0.role == .assistant && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            notice = "No assistant reply to copy yet"
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(last.content, forType: .string)
        notice = "Copied last reply to clipboard"
    }

    func markSessionUnread(_ sessionID: String) {
        if let idx = sessions.firstIndex(where: { $0.id == sessionID }) {
            sessions[idx].hasUnread = true
        }
        Task { [weak self] in
            guard let self, var target = await self.sessionStore.session(id: sessionID) else { return }
            guard !target.hasUnread else { return }
            target.hasUnread = true
            try? await self.sessionStore.upsert(target)
        }
    }

    func markSessionRead(_ sessionID: String) {
        let needsPersist = sessions.first(where: { $0.id == sessionID })?.hasUnread == true
        if let idx = sessions.firstIndex(where: { $0.id == sessionID }), sessions[idx].hasUnread {
            sessions[idx].hasUnread = false
        }
        guard needsPersist else { return }
        Task { [weak self] in
            guard let self, var target = await self.sessionStore.session(id: sessionID) else { return }
            guard target.hasUnread else { return }
            target.hasUnread = false
            try? await self.sessionStore.upsert(target)
        }
    }

    func togglePinSession(_ sessionID: String) {
        if let idx = sessions.firstIndex(where: { $0.id == sessionID }) {
            sessions[idx].pinned.toggle()
        }
        Task { [weak self] in
            guard let self, var target = await self.sessionStore.session(id: sessionID) else { return }
            target.pinned.toggle()
            try? await self.sessionStore.upsert(target)
            self.sessions = await self.sessionStore.loadAll().filter { s in
                guard let path = s.workspacePath, !path.isEmpty else { return true }
                return !WorkspaceManager.isInternalAgentDirectory(path)
            }
        }
    }

    @discardableResult
    func openSessionByID(_ sessionID: String) -> Bool {
        if let local = sessions.first(where: { $0.id == sessionID }) {
            selectSession(local, syncWorkspace: true)
            return true
        }
        if let cloudTask = cloudTasks.first(where: { $0.id == sessionID || $0.taskKey == sessionID }) {
            selectCloudTask(cloudTask, api: nil)
            return true
        }
        return false
    }

    func sessionStatus(for sessionID: String) -> WatchedSessionStatus {
        if let session = sessions.first(where: { $0.id == sessionID }) {
            return sessionStatus(for: session)
        }
        if let rt = sessionRuntimes[sessionID] {
            if rt.pendingApproval != nil { return .waitingApproval }
            if rt.isRunning { return .running }
            return rt.status
        }
        return .idle
    }

    func sessionStatus(for session: LocalSession) -> WatchedSessionStatus {
        if let rt = sessionRuntimes[session.id] {
            if rt.pendingApproval != nil { return .waitingApproval }
            if rt.isRunning { return .running }
            return rt.status
        }
        if activeSessionID == session.id {
            if pendingApproval != nil { return .waitingApproval }
            if isRunning { return .running }
            if error != nil { return .failed }
            if pausedRunNotice != nil { return .paused }
        }
        if let saved = session.lastStatus {
            return saved == .running ? .idle : saved
        }
        if let err = session.lastError, !err.isEmpty { return .failed }
        return .idle
    }

    // MARK: - Unified Archon Session Snapshots & Background Actions

    /// Produces a normalized Archon snapshot for a single local Code Studio session without scanning other sessions or cloud tasks.
    func watchedSessionSnapshot(for session: LocalSession) -> WatchedSessionSnapshot {
        let rt = sessionRuntimes[session.id]
        let isFg = session.id == activeSessionID
        let liveMsgs = rt?.messages ?? (isFg ? messages : session.messages)
        let status = sessionStatus(for: session)
        let liveApproval = rt?.pendingApproval ?? (isFg ? pendingApproval : nil)
        let watchedApproval: WatchedPendingApproval? = liveApproval.map { pending in
            WatchedPendingApproval(
                toolCallID: pending.request.toolCallID,
                toolName: pending.request.toolName,
                summary: pending.request.summary,
                argumentsJSON: pending.request.argumentsJSON,
                isMutating: pending.request.isMutating
            )
        }
        let projectName: String = {
            if session.executionTarget == .maiaCloud,
               let pid = session.cloudProjectID,
               let proj = cloudProjects.first(where: { $0.id == pid }) {
                return proj.name
            }
            if let wp = session.workspacePath, !wp.isEmpty {
                return URL(fileURLWithPath: wp).lastPathComponent
            }
            return "Code Studio"
        }()
        let excerpts = liveMsgs.suffix(12).map { m in
            WatchedSessionMessageExcerpt(
                role: m.role.rawValue,
                authorLabel: m.authorLabel,
                content: m.content,
                createdAt: m.createdAt
            )
        }
        let branch = session.workspacePath.flatMap { workspaceBranches[$0] }
        return WatchedSessionSnapshot(
            id: session.id,
            title: session.title,
            projectName: projectName,
            workspacePath: session.workspacePath,
            source: session.executionTarget == .maiaCloud ? .maiaCloud : .localStudio,
            status: status,
            pinned: session.pinned,
            lastStoppedAt: rt?.lastStoppedAt ?? session.lastStoppedAt ?? session.updatedAt,
            updatedAt: session.updatedAt,
            lastError: rt?.error ?? session.lastError,
            lastSenderIsArchon: session.lastSenderIsArchon,
            modelLabel: rt?.currentRouteLabel ?? session.routeLabel ?? session.modelID,
            pendingApproval: watchedApproval,
            recentMessages: excerpts,
            gitBranch: branch
        )
    }

    private static func parseCloudTaskDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: raw) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }

    /// Produces normalized snapshots of all Local Code Studio sessions + MaiaChat Cloud autonomous tasks for Archon.
    func watchedSessionSnapshots(cloudApprovals: [Approval] = []) -> [WatchedSessionSnapshot] {
        var snapshots: [WatchedSessionSnapshot] = []
        var coveredCloudTaskKeys: Set<String> = []

        for session in sessions {
            if let key = session.cloudTaskKey, !key.isEmpty {
                coveredCloudTaskKeys.insert(key)
            }
            snapshots.append(watchedSessionSnapshot(for: session))
        }

        // Also surface any MaiaChat Cloud autonomous tasks that aren't already mirrored as a local session
        let approvalsByConv = Dictionary(
            grouping: cloudApprovals.filter { $0.conversationId != nil },
            by: { $0.conversationId! }
        )
        for task in cloudTasks where !coveredCloudTaskKeys.contains(task.taskKey) {
            let matchingApproval = task.conversationId.flatMap { approvalsByConv[$0]?.first }
            let mappedStatus: WatchedSessionStatus = {
                if matchingApproval != nil { return .waitingApproval }
                switch task.status.lowercased() {
                case "running", "pending": return .running
                case "failed", "error": return .failed
                case "paused", "aborted", "timeout": return .paused
                case "completed", "complete": return .completed
                default: return .idle
                }
            }()
            let watchedApproval: WatchedPendingApproval? = matchingApproval.map { app in
                WatchedPendingApproval(
                    toolCallID: app.id,
                    toolName: "run_command",
                    summary: app.fullCommand.isEmpty ? (app.riskReason ?? "Cloud command approval") : app.fullCommand,
                    argumentsJSON: "{\"command\":\(Self.jsonEscaped(app.fullCommand))}",
                    isMutating: true,
                    cloudApprovalID: app.id
                )
            }
            var excerpts: [WatchedSessionMessageExcerpt] = [
                WatchedSessionMessageExcerpt(role: "user", content: task.initialPrompt),
            ]
            if let out = task.finalOutput ?? task.progressSummary ?? task.errorMessage, !out.isEmpty {
                excerpts.append(WatchedSessionMessageExcerpt(role: "assistant", authorLabel: task.modelId, content: out))
            }
            let deterministicDate =
                Self.parseCloudTaskDate(task.completedAt)
                ?? Self.parseCloudTaskDate(task.lastActivityAt)
                ?? Self.parseCloudTaskDate(task.startedAt)
                ?? Self.parseCloudTaskDate(task.createdAt)
                ?? .distantPast
            snapshots.append(WatchedSessionSnapshot(
                id: "cloud:\(task.taskKey)",
                title: task.displayTitle,
                projectName: "MaiaChat Cloud",
                workspacePath: nil,
                source: .maiaCloud,
                status: mappedStatus,
                pinned: false,
                lastStoppedAt: deterministicDate,
                updatedAt: deterministicDate,
                lastError: task.errorMessage,
                lastSenderIsArchon: false,
                modelLabel: task.modelId,
                pendingApproval: watchedApproval,
                recentMessages: excerpts
            ))
        }

        return snapshots
    }

    /// Dispatches a message from Archon directly into ANY local or cloud coding session and runs it concurrently.
    func sendPromptToSession(
        sessionID: String,
        prompt: String,
        authorLabel: String,
        app: AppModel
    ) async throws {
        // Cloud autonomous task steer path
        if sessionID.hasPrefix("cloud:") {
            let taskKey = String(sessionID.dropFirst("cloud:".count))
            guard app.signedIn else {
                throw LocalDirectClientError.invalidEndpoint("Sign in to MaiaChat Cloud to unblock cloud sessions.")
            }
            try await app.api.steerAutonomousTask(taskKey: taskKey, message: prompt)
            await refreshCloudTasks(api: app.api)
            return
        }

        let resolvedSession: LocalSession?
        if let cached = sessions.first(where: { $0.id == sessionID }) {
            resolvedSession = cached
        } else {
            resolvedSession = await sessionStore.session(id: sessionID)
        }
        guard let session = resolvedSession else {
            throw LocalDirectClientError.invalidEndpoint("Coding session not found.")
        }

        if session.executionTarget == .maiaCloud, let taskKey = session.cloudTaskKey, !taskKey.isEmpty, app.signedIn {
            try await app.api.steerAutonomousTask(taskKey: taskKey, message: prompt)
            let archonMsg = LocalChatMessage(role: .user, content: prompt, authorLabel: authorLabel)
            _ = try? await sessionStore.appendMessage(archonMsg, toSessionID: session.id)
            if activeSessionID == session.id {
                messages.append(archonMsg)
            }
            return
        }

        if sessionRuntimes[session.id]?.isRunning == true || (activeSessionID == session.id && isRunning) {
            throw LocalDirectClientError.invalidEndpoint("Session \"\(session.title)\" is already running.")
        }

        let targetRoute: StudioRouteTarget? = {
            if let saved = StudioRouteTarget.fromPersisted(
                endpointID: session.routeEndpointID,
                provider: session.routeProvider,
                modelID: session.modelID,
                label: session.routeLabel
            ) {
                return saved
            }
            if let eng = session.engineID, let mod = session.modelID, !mod.isEmpty {
                return .localEngine(engineID: eng, modelID: mod)
            }
            return primaryRoute ?? app.engineStore.liveEngines.first.map {
                .localEngine(engineID: $0.id, modelID: app.engineStore.defaultModelID(for: $0))
            }
        }()

        guard let targetRoute else {
            throw LocalDirectClientError.invalidEndpoint("No model route configured to resume \"\(session.title)\".")
        }

        let endpoint = try await resolveEndpoint(for: targetRoute, app: app)
        let rootURL: URL = {
            if let wp = session.workspacePath, !wp.isEmpty, FileManager.default.fileExists(atPath: wp) {
                return URL(fileURLWithPath: wp, isDirectory: true)
            }
            return workspaceURL ?? WorkspaceManager.defaultProjectsParentURL
        }()

        let priorMessages = sessionRuntimes[session.id]?.messages
            ?? (activeSessionID == session.id ? messages : session.messages)
        let archonMsg = LocalChatMessage(role: .user, content: prompt, authorLabel: authorLabel)
        let updatedMessages = priorMessages + [archonMsg]

        var rt = sessionRuntimes[session.id] ?? StudioSessionRuntime(sessionID: session.id)
        rt.isRunning = true
        rt.status = .running
        rt.currentIteration = 1
        rt.currentMaxIterations = turnLimit.fixedLimit
        rt.currentRouteLabel = targetRoute.shortLabel
        rt.streamingText = ""
        rt.streamingReasoning = ""
        rt.activeToolSteps = []
        rt.pendingApproval = nil
        rt.error = nil
        rt.pausedRunNotice = nil
        rt.messages = updatedMessages
        rt.workspacePath = rootURL.path
        rt.routeTarget = targetRoute
        sessionRuntimes[session.id] = rt

        if activeSessionID == session.id {
            messages = updatedMessages
            isRunning = true
            currentRouteLabel = targetRoute.shortLabel
            streamingText = ""
            streamingReasoning = ""
            activeToolSteps = []
            pendingApproval = nil
            error = nil
            pausedRunNotice = nil
        }

        // Persist the Archon message immediately with `lastSenderIsArchon = true`
        var saved = session
        saved.messages = updatedMessages
        saved.lastSenderIsArchon = true
        saved.lastStatus = .running
        try? await sessionStore.upsert(saved)
        sessions = await sessionStore.loadAll().filter { s in
            guard let path = s.workspacePath, !path.isEmpty else { return true }
            return !WorkspaceManager.isInternalAgentDirectory(path)
        }

        let mediaBridge = await prepareMediaStudioBridge(app: app)

        let config = AgentLoopConfiguration(
            mode: session.mode,
            workspaceURL: rootURL,
            routing: HybridRoutingConfig(primaryLocal: endpoint),
            turnLimit: turnLimit,
            autoApproveReadOnlyTools: autoApproveReadOnly,
            approvalPolicy: approvalPolicy,
            localThinkingEffort: localThinkingEffort,
            activeContextLimitTokens: activeContextLimitTokens,
            computerControlScope: computerControlScope,
            mediaStudioCapabilities: mediaBridge.summary
        )

        let sid = session.id
        sessionTasks[sid]?.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            let runner = LocalAgentLoopRunner(client: self.directClient)
            let stream = await runner.run(
                prompt: prompt,
                history: priorMessages,
                configuration: config,
                approveTool: { [weak self] request in
                    guard let self else { return false }
                    return await self.requestToolApproval(request, forSessionID: sid)
                },
                mediaToolHandler: mediaBridge.handler
            )
            for await event in stream {
                if Task.isCancelled { break }
                self.handleAgentEvent(event, forSessionID: sid)
            }
            self.finishSessionRun(sessionID: sid, workspaceURL: rootURL, archonSentLast: true)
            if self.workspaceURL?.path == rootURL.path {
                await self.refreshWorkspace()
            }
        }
        sessionTasks[sid] = task
        if activeSessionID == sid {
            runTask = task
        }
    }

    /// Retries a stalled or failed coding session on behalf of Archon.
    func retrySessionFromArchon(
        sessionID: String,
        guidance: String?,
        authorLabel: String,
        app: AppModel
    ) async throws {
        let text: String = {
            if let g = guidance?.trimmingCharacters(in: .whitespacesAndNewlines), !g.isEmpty {
                return g
            }
            return "Continue from where the previous turn stopped, fix any transient error, and finish the remaining work cleanly."
        }()
        try await sendPromptToSession(sessionID: sessionID, prompt: text, authorLabel: authorLabel, app: app)
    }

    /// Resolves a pending tool approval prompt on ANY local or cloud session on behalf of Archon.
    func resolveApprovalFromArchon(
        sessionID: String,
        toolCallID: String?,
        approve: Bool,
        feedback: String?,
        app: AppModel
    ) async throws {
        // Cloud approval path
        if sessionID.hasPrefix("cloud:") {
            let taskKey = String(sessionID.dropFirst("cloud:".count))
            if let task = cloudTasks.first(where: { $0.taskKey == taskKey }),
               let convID = task.conversationId,
               let approval = app.approvals.first(where: { $0.conversationId == convID }) {
                await app.decide(approval, approve: approve)
                return
            }
            throw LocalDirectClientError.invalidEndpoint("No matching cloud approval found.")
        }

        guard let pending = sessionRuntimes[sessionID]?.pendingApproval
            ?? (activeSessionID == sessionID ? pendingApproval : nil) else {
            throw LocalDirectClientError.invalidEndpoint("No active tool approval pending on this session.")
        }

        resolveApproval(approve ? .allowOnce : .deny, forSessionID: sessionID)

        // Append a crisp audit notice message in the session so the user sees Archon's decision transparently
        let actionWord = approve ? "Approved" : "Denied"
        let noteBody = feedback.map { " — \($0)" } ?? ""
        let auditText = "\(actionWord) `\(pending.request.toolName)` (\(pending.request.summary))\(noteBody)"
        let auditMsg = LocalChatMessage(
            role: .assistant,
            content: auditText,
            authorLabel: "Archon · Approval"
        )
        sessionRuntimes[sessionID]?.messages.append(auditMsg)
        if activeSessionID == sessionID {
            messages.append(auditMsg)
        }
        persistSessionRuntime(sessionID: sessionID, archonSentLast: true)
    }

    private static func jsonEscaped(_ raw: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [raw]),
              let arr = String(data: data, encoding: .utf8),
              arr.count >= 2 else {
            return "\"\""
        }
        return String(arr.dropFirst().dropLast())
    }
}
