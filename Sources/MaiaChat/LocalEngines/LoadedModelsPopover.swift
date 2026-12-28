import AppKit
import MaiaCore
import SwiftUI

/// Single-place unified memory & loaded-model inspector reachable from the composer bar,
/// top-right UMA HUD, and sidebar footer. Shows every model currently held in RAM across
/// all live local engines (with exact per-model GB footprint, engine name/port, origin,
/// idle/active state, 1-click Eject / Eject All, and 1-click Quick Load).
struct LoadedModelsPopover: View {
    let dismiss: () -> Void

    @Environment(AppModel.self) private var app
    @ViewState private var filterQuery = ""

    private var engineStore: LocalEngineStore { app.engineStore }

    private var loadedItems: [LoadedLocalModelItem] {
        engineStore.loadedLocalModels
    }

    private var availableUnloaded: [(engine: EngineStatus, modelID: String)] {
        let q = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [(EngineStatus, String)] = []
        var seen = Set<String>()
        for engine in engineStore.liveEngines where LocalEngineStore.supportsMultiModelCoResidency(engine.id) {
            let loadedSet = Set((engine.loadedModelIDs + engine.loadingModelIDs).map { $0.lowercased() })
            for modelID in engine.availableModelIDs {
                let low = modelID.lowercased()
                guard !loadedSet.contains(low),
                      LocalEngineStore.isChatCapableModelID(modelID),
                      seen.insert("\(engine.id.rawValue)::\(low)").inserted else { continue }
                if q.isEmpty
                    || modelID.localizedCaseInsensitiveContains(q)
                    || engine.descriptor.displayName.localizedCaseInsensitiveContains(q) {
                    out.append((engine, modelID))
                }
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
            Divider().overlay(Theme.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.space3) {
                    loadedModelsSection
                    if !engineStore.liveEngines.isEmpty {
                        quickLoadSection
                    }
                }
                .padding(Theme.space3)
            }

            Divider().overlay(Theme.hairline)
            footerSection
        }
        .frame(width: 450, height: 470)
        .background(Theme.windowBackground)
        .onAppear {
            Task { await engineStore.refreshLiveEngines() }
        }
    }

    private var headerSection: some View {
        let mem = engineStore.memory
        let freeGB = Double(mem.availableMemoryBytes) / 1_073_741_824.0
        let barColor: Color = mem.utilizationFraction >= 0.88
            ? Theme.danger
            : (mem.utilizationFraction >= 0.72 ? Theme.working : Theme.accent)
        let loadedCount = engineStore.totalLoadedLocalModelCount
        let isEjectingAny = !engineStore.unloadingModelKeys.isEmpty
        let engineModelBytes = engineStore.reportedEngineModelMemoryBytes

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "memorychip")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(barColor)
                Text("Memory & Loaded Models")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Button {
                    Task { await engineStore.refreshLiveEngines() }
                } label: {
                    if engineStore.isRefreshingLiveEngines || engineStore.isScanning {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.textSecondary)
                .help("Refresh live engines and memory")

                if loadedCount > 0 {
                    Button {
                        Task { await engineStore.unloadAllModels() }
                    } label: {
                        HStack(spacing: 4) {
                            if isEjectingAny {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "eject.fill")
                                    .font(.system(size: 10))
                            }
                            Text(loadedCount > 1 ? "Eject All" : "Eject")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(isEjectingAny)
                    .help("Eject all loaded local models to immediately free unified memory")
                }
            }

            // Proportional UMA usage bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Theme.hairlineStrong)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(barColor)
                        .frame(width: max(4, geo.size.width * mem.utilizationFraction))
                }
            }
            .frame(height: 6)

            HStack(spacing: 8) {
                Text(String(format: "%.1f / %.0f GB used", mem.usedGB, mem.totalGB))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                Text("·")
                    .foregroundStyle(Theme.textMuted)
                Text(String(format: "%.1f GB free", freeGB))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(freeGB < 16 ? Theme.danger : (freeGB < 32 ? Theme.working : Theme.done))
                Spacer(minLength: 4)
                if engineModelBytes > 0 {
                    Text("AI engines: \(MacMemoryTelemetry.formatBytesGB(UInt64(engineModelBytes)))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textMuted)
                }
            }
        }
        .padding(Theme.space3)
        .background(Theme.cardBackground)
    }

    private var loadedModelsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Loaded in Memory")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                if !loadedItems.isEmpty {
                    StudioTag(
                        text: "\(loadedItems.count)",
                        foreground: Theme.done,
                        background: Theme.done.opacity(0.12),
                        border: Theme.done.opacity(0.3),
                        monospaced: true
                    )
                }
                Spacer()
            }

            if loadedItems.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.done)
                        Text("No local models currently loaded in memory")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    if engineStore.memory.utilizationFraction >= 0.75 {
                        Text("Current memory is held by other Mac apps or an external process outside detected engines.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if engineStore.liveEngines.isEmpty {
                        Text("No local engines are running right now. Start oMLX, Ollama, or LM Studio in Local Engines.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.hairline))
            } else {
                VStack(spacing: 6) {
                    ForEach(loadedItems) { item in
                        loadedModelRow(item)
                    }
                }
            }

            if let err = engineStore.error, !err.isEmpty {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func loadedModelRow(_ item: LoadedLocalModelItem) -> some View {
        let isUnloading = engineStore.isUnloadingModel(item.modelID, on: item.engine.id)
        let activeReqs = item.engine.metrics?.activeRequests ?? 0

        return HStack(alignment: .center, spacing: 10) {
            if item.isLoading {
                ProgressView().controlSize(.mini)
            } else {
                StatusDot(color: Theme.done, size: 7)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.modelID)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.modelID)

                HStack(spacing: 6) {
                    Text("\(item.engine.descriptor.displayName) :\(String(item.engine.effectivePort))")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.accentInk)
                    if let memStr = item.formattedMemory {
                        Text("· \(memStr)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Text("· \(item.originLabel)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textMuted)
                    if item.isLoading {
                        Text("· Loading…")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.working)
                    } else if activeReqs > 0 {
                        Text("· \(activeReqs) active")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.working)
                    } else {
                        Text("· Idle")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textMuted)
                    }
                }
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if !item.isLoading {
                Button {
                    Task { await engineStore.unloadModel(item.modelID, on: item.engine.id) }
                } label: {
                    HStack(spacing: 4) {
                        if isUnloading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "eject.fill")
                                .font(.system(size: 10))
                        }
                        Text(isUnloading ? "Ejecting" : "Eject")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isUnloading)
                .help("Eject \(item.modelID) from \(item.engine.descriptor.displayName) to free RAM")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.hairlineStrong))
    }

    @ViewBuilder private var quickLoadSection: some View {
        let unloaded = availableUnloaded
        if !unloaded.isEmpty || !filterQuery.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Quick Load on Running Engines")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    if unloaded.count > 4 || !filterQuery.isEmpty {
                        TextField("Filter…", text: $filterQuery)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.mini)
                            .frame(width: 140)
                    }
                }

                VStack(spacing: 4) {
                    ForEach(unloaded.prefix(20), id: \.modelID) { pair in
                        let isLoading = engineStore.isLoadingModel(pair.modelID, on: pair.engine.id)
                        HStack(spacing: 8) {
                            Text(pair.modelID)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(pair.engine.descriptor.displayName)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.textMuted)
                            Button {
                                Task {
                                    _ = await engineStore.loadModelByID(
                                        pair.modelID,
                                        on: pair.engine.id,
                                        exclusiveGPUSlot: false
                                    )
                                }
                            } label: {
                                if isLoading {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Label("Load", systemImage: "arrow.down.circle")
                                        .font(.system(size: 11))
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(isLoading)
                            .help("Load \(pair.modelID) into memory on \(pair.engine.descriptor.displayName)")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.raisedBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }

    private var footerSection: some View {
        let liveNames = engineStore.liveEngines.map { "\($0.descriptor.displayName) :\($0.effectivePort)" }
        return HStack(spacing: 8) {
            StatusDot(color: liveNames.isEmpty ? Theme.textMuted : Theme.done, size: 6)
            Text(liveNames.isEmpty ? "No live engines" : liveNames.joined(separator: " · "))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.textMuted)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button("Local Engines…") {
                dismiss()
                app.pendingSelection = .localEngines
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 8)
        .background(Theme.cardBackground)
    }
}
