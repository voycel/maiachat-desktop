import AppKit
import MaiaCore
import SwiftUI

/// Model loading & Apple Silicon acceleration configuration sheet.
/// Supports Acceleration Presets (`Balanced`, `Max Speed`, `Max Context`, `Looped Reasoning`),
/// DFlash2 draft model selection, MTP, Burst Edit, Looped T=2, ANE Prefill, KV Quant, Exclusive GPU Slot,
/// Context Length, and 1-click "Load & Open in Code Studio".
struct ModelLoaderSheet: View {
    let initialModel: LocalModelEntry?
    let initialEngineID: EngineID?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    enum Preset: String, CaseIterable, Identifiable {
        case balanced = "Balanced"
        case maxSpeed = "Max Speed"
        case maxContext = "Max Context"
        case loopedReasoning = "Looped Reasoning"

        var id: String { rawValue }

        var detail: String {
            switch self {
            case .balanced: "MTP + ANE prefill, max available context"
            case .maxSpeed: "DFlash2 + MTP + Burst Edit, Q8 KV"
            case .maxContext: "Max available context, Q4 KV cache"
            case .loopedReasoning: "Looped T=2 reasoning passes"
            }
        }

        var options: AccelerationOptions {
            switch self {
            case .balanced: .balanced
            case .maxSpeed: .maxSpeed
            case .maxContext: .maxContext
            case .loopedReasoning: .loopedReasoning
            }
        }
    }

    private static let contextChoices: [(label: String, tokens: Int)] = [
        ("32K", 32_768),
        ("64K", 65_536),
        ("128K", 131_072),
        ("256K", 262_144),
        ("512K", 524_288),
        ("1M", 1_048_576),
    ]

    @ViewState private var selectedEngineID: EngineID = .omlx
    @ViewState private var selectedModelID: String = ""
    @ViewState private var selectedPreset: Preset = .balanced
    @ViewState private var options = AccelerationOptions.balanced
    @ViewState private var draftModelPath = ""
    @ViewState private var loopAdapterPath = ""
    @ViewState private var loading = false
    @ViewState private var error: String?

    private var store: LocalEngineStore { app.engineStore }

    private var activeDescriptor: EngineDescriptor {
        EngineDescriptor.descriptor(for: selectedEngineID)
    }

    private var candidateModels: [LocalModelEntry] {
        let nonDraft = store.models.filter { !$0.isDraftModel }
        if let initialModel {
            return [initialModel]
        }
        let compatible = nonDraft.filter { $0.compatibleEngines.contains(selectedEngineID) }
        return compatible.isEmpty ? nonDraft : compatible
    }

    private var selectedModel: LocalModelEntry? {
        if let initialModel { return initialModel }
        return candidateModels.first { $0.id == selectedModelID } ?? candidateModels.first
    }

    private var candidateEngines: [EngineDescriptor] {
        if let initialModel {
            let compatible = initialModel.compatibleEngines.map { EngineDescriptor.descriptor(for: $0) }
            let installed = compatible.filter { store.status(for: $0.id)?.isInstalled == true }
            return installed.isEmpty ? compatible : installed
        }
        return EngineDescriptor.all.filter { store.status(for: $0.id)?.isInstalled == true }
    }

    private var compatibleDraftModels: [LocalModelEntry] {
        store.draftModels.filter { $0.compatibleEngines.contains(selectedEngineID) }
    }

    private struct UMAFitAssessment {
        let label: String
        let detail: String
        let foreground: Color
        let background: Color
        let border: Color
    }

    private var umaFitAssessment: UMAFitAssessment? {
        guard let model = selectedModel, model.sizeBytes > 0 else { return nil }
        let estimatedNeededBytes = Double(model.sizeBytes) * 1.15
        let availableBytes = Double(store.memory.availableMemoryBytes)
        let gpuMaxBytes = store.memory.gpuRecommendedMaxBytes > 0
            ? Double(store.memory.gpuRecommendedMaxBytes)
            : Double(store.memory.totalMemoryBytes)
        let neededGB = estimatedNeededBytes / 1_073_741_824.0
        let freeGB = availableBytes / 1_073_741_824.0
        let ceilingGB = gpuMaxBytes / 1_073_741_824.0

        if estimatedNeededBytes <= availableBytes * 0.85 && estimatedNeededBytes <= gpuMaxBytes {
            return UMAFitAssessment(
                label: String(format: "Fits UMA · %.1f / %.0f GB free", neededGB, freeGB),
                detail: String(format: "Fits with KV cache inside %.0f GB GPU ceiling", ceilingGB),
                foreground: Theme.done,
                background: Theme.done.opacity(0.12),
                border: Theme.done.opacity(0.32)
            )
        } else if estimatedNeededBytes <= gpuMaxBytes {
            return UMAFitAssessment(
                label: String(format: "Tight fit · %.1f / %.0f GB free", neededGB, freeGB),
                detail: "Enable Exclusive GPU Slot to release resident models first",
                foreground: Theme.working,
                background: Theme.working.opacity(0.14),
                border: Theme.working.opacity(0.35)
            )
        } else {
            return UMAFitAssessment(
                label: String(format: "Exceeds GPU ceiling · %.1f / %.0f GB", neededGB, ceilingGB),
                detail: "Exceeds Metal GPU working set; choose a smaller quant or KV precision",
                foreground: Theme.danger,
                background: Theme.danger.opacity(0.12),
                border: Theme.danger.opacity(0.35)
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Theme.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: Theme.space4) {
                    targetSection
                    presetSection
                    togglesSection
                    memorySection

                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.danger)
                    }
                }
                .padding(Theme.space5)
            }

            Divider().overlay(Theme.hairline)
            footer
        }
        .frame(width: 580, height: 660)
        .background(Theme.windowBackground)
        .onAppear { configureInitialState() }
        .onChange(of: selectedEngineID) { _, _ in
            syncForSelectedEngine()
        }
        .onChange(of: selectedModelID) { _, _ in
            syncDraftAndPresetForCurrentSelection()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack(spacing: Theme.space3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(initialModel != nil ? "Load model" : "Start \(activeDescriptor.displayName)")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text(selectedModel?.name ?? activeDescriptor.tagline)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                if let model = selectedModel {
                    StudioTag(text: model.formattedSize, monospaced: true)
                        .fixedSize()
                    if let ctx = model.contextLength, ctx > 0 {
                        StudioTag(
                            text: "\(LocalModelEntry.formatContextLength(ctx)) ctx",
                            foreground: Theme.accentInk,
                            background: Theme.accentSubtle,
                            monospaced: true
                        )
                        .fixedSize()
                    }
                    StudioTag(text: model.format.rawValue)
                        .fixedSize()
                }
            }

            if let fit = umaFitAssessment {
                HStack(alignment: .center, spacing: Theme.space2) {
                    StudioTag(
                        text: fit.label,
                        foreground: fit.foreground,
                        background: fit.background,
                        border: fit.border,
                        monospaced: true
                    )
                    .fixedSize()
                    Text(fit.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, Theme.space5)
        .padding(.vertical, Theme.space4)
        .background(Theme.cardBackground)
    }

    private var targetSection: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Target engine & model")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            HStack(spacing: Theme.space3) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Engine")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                    Picker("Engine", selection: $selectedEngineID) {
                        ForEach(candidateEngines) { descriptor in
                            let live = store.status(for: descriptor.id)?.isLive == true
                            Text("\(descriptor.displayName) · :\(String(descriptor.managedPort))\(live ? " (Live)" : "")")
                                .tag(descriptor.id)
                        }
                    }
                    .labelsHidden()
                }

                if initialModel == nil {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Model")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMuted)
                        Picker("Model", selection: $selectedModelID) {
                            ForEach(candidateModels) { model in
                                Text("\(model.name) (\(model.formattedSize))").tag(model.id)
                            }
                        }
                        .labelsHidden()
                    }
                }
            }
        }
        .studioCard()
    }

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Acceleration preset")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: Theme.space2) {
                ForEach(Preset.allCases) { preset in
                    let isSelected = selectedPreset == preset
                    Button {
                        applyPreset(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(preset.rawValue)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(isSelected ? Theme.accentInk : Theme.textPrimary)
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                            Text(preset.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textMuted)
                                .lineLimit(1)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isSelected ? Theme.accentSubtle : Theme.raisedBackground,
                            in: RoundedRectangle(cornerRadius: Theme.controlRadius)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.controlRadius)
                                .strokeBorder(isSelected ? Theme.accent.opacity(0.6) : Theme.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .studioCard()
    }

    private var togglesSection: some View {
        let caps = activeDescriptor.capabilities
        return VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Apple Silicon acceleration")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            VStack(spacing: Theme.space2) {
                toggleRow(
                    title: "DFlash2 speculative decoding",
                    detail: caps.contains(.dflash2) ? "Block diffusion drafting for 2–3× decode speedup" : "Not advertised by \(activeDescriptor.displayName)",
                    isOn: $options.dflash2,
                    enabled: caps.contains(.dflash2)
                )

                if options.dflash2 && caps.contains(.dflash2) {
                    HStack(spacing: Theme.space2) {
                        Text("Draft model")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                        if !compatibleDraftModels.isEmpty {
                            Picker("Draft model", selection: $draftModelPath) {
                                Text("Engine default").tag("")
                                ForEach(compatibleDraftModels) { draft in
                                    Text("\(draft.name) (\(draft.formattedSize))").tag(draft.path)
                                }
                            }
                            .labelsHidden()
                        } else {
                            PrivateTextField(title: "Optional draft model path", text: $draftModelPath)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                        }
                    }
                    .padding(.leading, 12)
                }

                toggleRow(
                    title: "Multi-Token Prediction (MTP)",
                    detail: "Predict multiple tokens per forward pass when supported by weights",
                    isOn: $options.mtp,
                    enabled: caps.contains(.mtp)
                )

                toggleRow(
                    title: "Burst Edit",
                    detail: "Speculative verification optimized for repeated code blocks and diffs",
                    isOn: $options.burstEdit,
                    enabled: caps.contains(.burstEdit)
                )

                toggleRow(
                    title: "Looped T=2 reasoning",
                    detail: "Run two latent refinement passes per token on supported adapters",
                    isOn: $options.loopedT2,
                    enabled: caps.contains(.loopedT2)
                )

                if options.loopedT2 && caps.contains(.loopedT2) {
                    PrivateTextField(title: "Optional loop adapter path", text: $loopAdapterPath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .padding(.leading, 12)
                }

                toggleRow(
                    title: "ANE Prefill",
                    detail: "Offload prompt prefill to the Apple Neural Engine where supported",
                    isOn: $options.anePrefill,
                    enabled: caps.contains(.anePrefill)
                )
            }
        }
        .studioCard()
    }

    private var memorySection: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            Text("Context & UMA memory")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textPrimary)

            HStack(spacing: Theme.space4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Context length")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                    Picker("Context length", selection: $options.contextLength) {
                        Text(maxAvailableContextLabel).tag(AccelerationOptions.maxAvailableContext)
                        ForEach(Self.contextChoices, id: \.tokens) { choice in
                            Text(choice.label).tag(choice.tokens)
                        }
                    }
                    .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("KV cache quantization")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMuted)
                    Picker("KV quant", selection: $options.kvQuant) {
                        ForEach(KVQuantization.allCases) { kv in
                            Text(kv.displayName).tag(kv)
                        }
                    }
                    .labelsHidden()
                }
            }

            toggleRow(
                title: "Exclusive GPU slot",
                detail: "Release competing resident models on other local engines before loading to prevent UMA paging",
                isOn: $options.exclusiveGPUSlot,
                enabled: true
            )
        }
        .studioCard()
    }

    private var maxAvailableContextLabel: String {
        if let maxCtx = selectedModel?.contextLength, maxCtx > 0 {
            return "Max Available (\(LocalModelEntry.formatContextLength(maxCtx)))"
        }
        return "Max Available (Auto)"
    }

    private func toggleRow(title: String, detail: String, isOn: Binding<Bool>, enabled: Bool) -> some View {
        HStack(alignment: .center, spacing: Theme.space3) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(enabled ? Theme.textPrimary : Theme.textMuted)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!enabled)
        }
        .padding(.vertical, 2)
    }

    private var footer: some View {
        HStack(spacing: Theme.space2) {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)

            Spacer()

            Button(loading ? "Loading…" : "Load model") {
                performLoad(openInCodeStudio: false)
            }
            .buttonStyle(.bordered)
            .disabled(loading || selectedModel == nil)

            Button(loading ? "Loading…" : "Load & Open in Code Studio") {
                performLoad(openInCodeStudio: true)
            }
            .buttonStyle(StudioPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(loading || selectedModel == nil)
        }
        .padding(.horizontal, Theme.space5)
        .padding(.vertical, Theme.space3)
        .background(Theme.cardBackground)
    }

    private func configureInitialState() {
        if let initialEngineID {
            selectedEngineID = initialEngineID
        } else if let pref = initialModel?.preferredEngineID {
            selectedEngineID = pref
        } else if let first = candidateEngines.first {
            selectedEngineID = first.id
        }

        if let initialModel {
            selectedModelID = initialModel.id
        } else if let first = candidateModels.first {
            selectedModelID = first.id
        }

        syncDraftAndPresetForCurrentSelection()
    }

    private func syncForSelectedEngine() {
        if initialModel == nil {
            if !candidateModels.contains(where: { $0.id == selectedModelID }) {
                selectedModelID = candidateModels.first?.id ?? ""
            }
        }
        syncDraftAndPresetForCurrentSelection()
    }

    private func syncDraftAndPresetForCurrentSelection() {
        let matchingBest = activeDescriptor.bestSpeedOptions(for: selectedModel, availableModels: store.models)
        if let matchedDraft = matchingBest.draftModelPath,
           compatibleDraftModels.contains(where: { $0.path == matchedDraft }) {
            draftModelPath = matchedDraft
        } else if !compatibleDraftModels.contains(where: { $0.path == draftModelPath }) {
            draftModelPath = ""
        }
        applyPreset(selectedPreset)
    }

    private func applyPreset(_ preset: Preset) {
        selectedPreset = preset
        var next: AccelerationOptions
        if preset == .maxSpeed {
            next = activeDescriptor.bestSpeedOptions(for: selectedModel, availableModels: store.models)
            if let matchedDraft = next.draftModelPath, !matchedDraft.isEmpty {
                draftModelPath = matchedDraft
            }
        } else {
            next = preset.options
            let caps = activeDescriptor.capabilities
            if !caps.contains(.dflash2) { next.dflash2 = false }
            if !caps.contains(.mtp) { next.mtp = false }
            if !caps.contains(.burstEdit) { next.burstEdit = false }
            if !caps.contains(.loopedT2) { next.loopedT2 = false }
            if !caps.contains(.anePrefill) { next.anePrefill = false }
            next.draftModelPath = draftModelPath.isEmpty ? nil : draftModelPath
            next.loopAdapterPath = loopAdapterPath.isEmpty ? nil : loopAdapterPath
        }
        options = next
    }

    private func performLoad(openInCodeStudio: Bool) {
        guard let model = selectedModel else { return }
        loading = true
        error = nil
        var resolvedOptions = options
        resolvedOptions.draftModelPath = draftModelPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : draftModelPath
        resolvedOptions.loopAdapterPath = loopAdapterPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : loopAdapterPath

        Task {
            let ok = await store.loadModel(model, on: selectedEngineID, options: resolvedOptions)
            loading = false
            if ok {
                if openInCodeStudio {
                    let liveStatus = store.status(for: selectedEngineID)
                    let activeModelID = liveStatus?.loadedModelIDs.first ?? model.id
                    app.openInCodeStudio(engineID: selectedEngineID, modelID: activeModelID)
                }
                dismiss()
            } else {
                error = store.error ?? "Failed to load \(model.name)."
            }
        }
    }
}
