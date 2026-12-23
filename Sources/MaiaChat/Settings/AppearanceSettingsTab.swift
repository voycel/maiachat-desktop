import MaiaCore
import SwiftUI

/// Dedicated `Appearance` tab in MaiaChat Settings:
/// One-click Display Presets (including 4K Recording +25%), Typography controls (UI scale, code size,
/// monospace font discovery), 7 visual Theme Palette cards, 6 curated Accent swatches, and a Live Preview box.
struct AppearanceSettingsTab: View {
    @Environment(AppModel.self) private var app
    @ViewState private var fontFamilies: [String] = StudioFontCatalog.builtInFamilies

    private var store: WorkspaceStudioStore { app.studioStore }
    private var palette: StudioThemePalette { store.activePalette }

    private static let featuredPresets: [StudioDisplayPreset] = [
        .default100,
        .recording4K,
        .compact90,
        .highContrast4K,
    ]

    var body: some View {
        @Bindable var studio = app.studioStore
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.space4) {
                presentationSection
                themeSection
                presetsSection
                typographySection(studio: $studio)
                accentSection
                livePreviewSection
            }
            .padding(Theme.space5)
        }
        .background(palette.windowBackground)
        .onAppear {
            fontFamilies = StudioFontCatalog.availableMonospaceFamilies()
        }
    }

    private var presentationSection: some View {
        @Bindable var app = app
        return VStack(alignment: .leading, spacing: Theme.space3) {
            HStack(spacing: Theme.space3) {
                Image(systemName: "video")
                    .font(.title2)
                    .foregroundStyle(palette.accentInk)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recording Mode")
                        .font(store.uiFont(15, weight: .semibold))
                    Text(app.recordingMode
                         ? "Privacy is on. Theme and type changes are temporary until recording mode ends."
                         : "Warm charcoal, larger type and Broadcast Clean Mode. Hides MaiaChat alerts and badges.")
                        .font(store.uiFont(12))
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text("⌘⇧R").foregroundStyle(palette.textSecondary)
                Toggle("Recording Mode", isOn: $app.recordingMode)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            Divider().overlay(palette.hairline)
            HStack {
                Text("Broadcast Clean Mode").font(store.uiFont(13, weight: .medium))
                Text(app.recordingMode ? "Required while recording" : "Masks paths, email addresses and key hints")
                    .font(store.uiFont(11.5))
                    .foregroundStyle(palette.textSecondary)
                Spacer()
                Text("⌘⇧B").foregroundStyle(palette.textSecondary)
                Toggle("Broadcast Clean Mode", isOn: $app.broadcastCleanMode)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(app.recordingMode)
            }
        }
        .studioCard()
    }

    // MARK: - 1. One-Click Display Presets

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            sectionHeader(
                title: "Display presets",
                subtitle: "Choose text sizes independently of recording privacy"
            )

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 148, maximum: 220), spacing: Theme.space2)],
                spacing: Theme.space2
            ) {
                ForEach(Self.featuredPresets) { preset in
                    let isActive = isPresetActive(preset)
                    Button {
                        store.applyDisplayPreset(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: presetIcon(for: preset))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(isActive ? palette.accentInk : palette.textSecondary)
                                Text(preset.displayName)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(palette.textPrimary)
                                    .lineLimit(1)
                            }
                            Text("UI \(Int((preset.uiFontScale * 100).rounded()))% · \(formatPt(preset.codeFontSize))")
                                .font(.system(size: 10.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(palette.textMuted)
                        }
                        .padding(Theme.space3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            isActive ? palette.accentSubtle.opacity(0.65) : palette.cardBackground,
                            in: RoundedRectangle(cornerRadius: Theme.controlRadius)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.controlRadius)
                                .strokeBorder(isActive ? palette.accent.opacity(0.6) : palette.hairline, lineWidth: isActive ? 1.25 : 1)
                        )
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 2. Typography Controls

    private func typographySection(studio: Bindable<WorkspaceStudioStore>) -> some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            sectionHeader(
                title: "Typography",
                subtitle: "Applies live across Code Studio, diffs, code blocks, terminal, and file tree (⌘+ / ⌘- / ⌘0)"
            )

            VStack(alignment: .leading, spacing: Theme.space3) {
                // UI Font Scale Slider
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("UI font scale")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        HStack(spacing: 4) {
                            Button("⌘-") { store.zoomOut() }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            Button("⌘0") { store.resetZoom() }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            Button("⌘+") { store.zoomIn() }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                        Text("\(Int((store.uiFontScale * 100).rounded()))%")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(palette.accentInk)
                            .frame(width: 44, alignment: .trailing)
                    }
                    Slider(value: studio.uiFontScale, in: 0.85...1.50, step: 0.05)
                }

                Divider().overlay(palette.hairline)

                // Code & Diff Font Size Slider
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Code & diff font size")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                        Spacer()
                        Text(formatPt(store.codeFontSize))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(palette.accentInk)
                            .frame(width: 54, alignment: .trailing)
                    }
                    Slider(value: studio.codeFontSize, in: 11.0...22.0, step: 0.5)
                }

                Divider().overlay(palette.hairline)

                // Monospace Font Family Picker
                HStack(spacing: Theme.space3) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Monospace font family")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(palette.textPrimary)
                        Text("Includes built-in macOS fonts and installed developer fonts")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textMuted)
                    }
                    Spacer()
                    Picker("Monospace font family", selection: studio.codeFontFamily) {
                        ForEach(fontFamilies, id: \.self) { family in
                            Text(family).tag(family)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 196)
                }
            }
            .padding(Theme.space4)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .strokeBorder(palette.hairline, lineWidth: 1)
            )
        }
    }

    // MARK: - 3. Theme Cards & Accent Swatches

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            HStack {
                Text("Appearance").font(store.uiFont(14, weight: .semibold))
                Text("⌘⇧D").foregroundStyle(palette.textSecondary)
                Spacer()
                @Bindable var app = app
                Picker("Appearance", selection: $app.appearance) {
                    ForEach(AppAppearance.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 284)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 154, maximum: 220), spacing: Theme.space2)],
                spacing: Theme.space2
            ) {
                ForEach(StudioThemePreset.allCases) { preset in
                    let selected = store.themePreset == preset
                    let swatch = StudioThemePalette.resolve(theme: preset, accent: store.accentPreset, recording: app.recordingMode)
                    Button {
                        store.themePreset = preset
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            // Miniature window chrome preview
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(swatch.sidebarBackground)
                                    .frame(width: 24, height: 34)
                                    .overlay(
                                        VStack(spacing: 3) {
                                            Circle().fill(swatch.accent).frame(width: 5, height: 5)
                                            RoundedRectangle(cornerRadius: 1).fill(swatch.textMuted.opacity(0.45)).frame(width: 12, height: 2)
                                            RoundedRectangle(cornerRadius: 1).fill(swatch.textMuted.opacity(0.3)).frame(width: 10, height: 2)
                                        }
                                    )
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 3) {
                                        RoundedRectangle(cornerRadius: 1.5).fill(swatch.syntaxKeyword).frame(width: 18, height: 3)
                                        RoundedRectangle(cornerRadius: 1.5).fill(swatch.syntaxType).frame(width: 24, height: 3)
                                        RoundedRectangle(cornerRadius: 1.5).fill(swatch.syntaxString).frame(width: 20, height: 3)
                                    }
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(swatch.diffAddedBackground)
                                        .frame(height: 6)
                                        .overlay(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 1).fill(swatch.diffAddedInk).frame(width: 38, height: 2).padding(.leading, 3)
                                        }
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(swatch.diffRemovedBackground)
                                        .frame(height: 6)
                                        .overlay(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 1).fill(swatch.diffRemovedInk).frame(width: 28, height: 2).padding(.leading, 3)
                                        }
                                }
                                .padding(5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: 34)
                                .background(swatch.codeBackground, in: RoundedRectangle(cornerRadius: 3))
                            }
                            .padding(4)
                            .background(swatch.windowBackground, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(swatch.hairlineStrong, lineWidth: 0.75)
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text(app.recordingMode && preset == .studioGraphite ? "Warm charcoal" : preset.displayName)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(palette.textPrimary)
                                        .lineLimit(1)
                                    Spacer(minLength: 2)
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(palette.accent)
                                    }
                                }
                            }
                        }
                        .padding(Theme.space2)
                        .background(
                            selected ? palette.accentSubtle.opacity(0.45) : palette.cardBackground,
                            in: RoundedRectangle(cornerRadius: Theme.controlRadius)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.controlRadius)
                                .strokeBorder(selected ? palette.accent : palette.hairline, lineWidth: selected ? 1.5 : 1)
                        )
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(preset.shortDescription)
                }
            }
        }
    }

    private var accentSection: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            Text("Accent color")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(palette.textPrimary)

            HStack(spacing: Theme.space2) {
                ForEach(StudioAccentPreset.allCases) { accent in
                    let selected = store.accentPreset == accent
                    let swatchColor = StudioThemePalette.accentSwatchColor(for: accent)
                    Button {
                        store.accentPreset = accent
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(swatchColor)
                                .frame(width: 11, height: 11)
                            Text(accent.displayName)
                                .font(.system(size: 11.5, weight: selected ? .medium : .regular))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            selected ? palette.raisedBackground : palette.cardBackground,
                            in: RoundedRectangle(cornerRadius: Theme.chipRadius)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.chipRadius)
                                .strokeBorder(selected ? swatchColor : palette.hairline, lineWidth: selected ? 1.25 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - 4. Live Preview Box

    private var livePreviewSection: some View {
        VStack(alignment: .leading, spacing: Theme.space2) {
            sectionHeader(
                title: "Live preview",
                subtitle: "Updates immediately as you change scale, monospace font, theme, or accent"
            )

            VStack(alignment: .leading, spacing: Theme.space3) {
                // UI label sample
                HStack(spacing: Theme.space2) {
                    StatusDot(color: palette.done, size: 7)
                    Text("Orchestrator + Local Coder")
                        .font(store.uiFont(13, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                    Text("256 tok/s")
                        .font(store.uiMonospacedFont(11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.accentInk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(palette.accentSubtle, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
                    Spacer()
                    Text("\(store.themePreset.displayName) · \(store.codeFontFamily)")
                        .font(store.uiFont(11))
                        .foregroundStyle(palette.textMuted)
                }

                // Code preview sample
                let sampleSwift = """
                // Fast local Apple Silicon streaming client
                struct PlateEncoder: Sendable {
                    func encode(plate: String, year: Int = 2026) -> String {
                        return "\\(plate.uppercased())-\\(year)"
                    }
                }
                """
                VStack(alignment: .leading, spacing: 0) {
                    Text(StudioSyntaxRenderer.render(sampleSwift, language: "swift", palette: palette))
                        .font(store.codeFont())
                        .lineSpacing(3)
                        .padding(Theme.space3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.codeBackground)

                    Divider().overlay(palette.hairline)

                    // Unified diff sample
                    let sampleDiffLines = [
                        "@@ -12,3 +12,4 @@ def lookup_plate(reg: str):",
                        "-    return {\"plate\": reg, \"cached\": False}",
                        "+    # Serve directly from local SQLite + oMLX cache",
                        "+    return {\"plate\": reg.upper(), \"cached\": True}",
                    ]
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(sampleDiffLines.enumerated()), id: \.offset) { _, line in
                            let kind = StudioSyntaxHighlighter.classifyDiffLine(line)
                            let bg: Color = switch kind {
                            case .addition: palette.diffAddedBackground
                            case .deletion: palette.diffRemovedBackground
                            case .hunkHeader: palette.diffHunkBackground
                            case .fileHeader: palette.diffHeaderBackground
                            case .context: .clear
                            }
                            Text(StudioSyntaxRenderer.renderDiffLine(line, language: "python", palette: palette))
                                .font(store.codeFont(sizeDelta: -0.5))
                                .padding(.horizontal, Theme.space3)
                                .padding(.vertical, 2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(bg)
                        }
                    }
                    .padding(.vertical, 4)
                    .background(palette.codeBackground)
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.controlRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.controlRadius)
                        .strokeBorder(palette.hairlineStrong, lineWidth: 1)
                )
            }
            .padding(Theme.space4)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .strokeBorder(palette.hairline, lineWidth: 1)
            )
        }
    }

    private func sectionHeader(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(palette.textSecondary)
        }
    }

    private func isPresetActive(_ preset: StudioDisplayPreset) -> Bool {
        let scaleMatch = abs(store.uiFontScale - preset.uiFontScale) < 0.01
        let codeMatch = abs(store.codeFontSize - preset.codeFontSize) < 0.1
        if let recTheme = preset.recommendedThemePreset {
            return scaleMatch && codeMatch && store.themePreset == recTheme
        }
        return scaleMatch && codeMatch
    }

    private func presetIcon(for preset: StudioDisplayPreset) -> String {
        switch preset {
        case .default100: "display"
        case .recording4K: "video"
        case .compact90: "arrow.down.right.and.arrow.up.left"
        case .comfortable115: "textformat.size"
        case .large140: "textformat.size.larger"
        case .highContrast4K: "circle.lefthalf.filled"
        }
    }

    private func formatPt(_ size: Double) -> String {
        size == floor(size) ? String(format: "%.0f pt", size) : String(format: "%.1f pt", size)
    }
}

/// Compact `Aa` quick-appearance popover mounted in Code Studio's top control bar
/// for 1-click 4K Recording (+25%), font scaling, and theme switching without opening Settings.
struct StudioQuickAppearancePopover: View {
    @Environment(AppModel.self) private var app
    let dismiss: () -> Void

    private var store: WorkspaceStudioStore { app.studioStore }
    private var palette: StudioThemePalette { store.activePalette }

    var body: some View {
        @Bindable var studio = app.studioStore
        @Bindable var app = app
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text("Display & theme")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                Spacer()
                Text("⌘+ / ⌘- / ⌘0")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(palette.textMuted)
            }

            Toggle("Recording Mode  ⌘⇧R", isOn: $app.recordingMode)
                .toggleStyle(.switch)
                .font(store.uiFont(13, weight: .medium))

            // 1-click display presets
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                ForEach([StudioDisplayPreset.default100, .recording4K, .compact90, .highContrast4K]) { preset in
                    let active = abs(store.uiFontScale - preset.uiFontScale) < 0.01
                        && abs(store.codeFontSize - preset.codeFontSize) < 0.1
                        && (preset.recommendedThemePreset == nil || store.themePreset == preset.recommendedThemePreset)
                    Button {
                        store.applyDisplayPreset(preset)
                    } label: {
                        Text(preset.displayName)
                            .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? palette.accentInk : palette.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background(
                                active ? palette.accentSubtle : palette.raisedBackground,
                                in: RoundedRectangle(cornerRadius: Theme.chipRadius)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.chipRadius)
                                    .strokeBorder(active ? palette.accent.opacity(0.55) : palette.hairline, lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().overlay(palette.hairline)

            // Quick Sliders
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("UI scale")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                    Spacer()
                    Text("\(Int((store.uiFontScale * 100).rounded()))%")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.textPrimary)
                }
                Slider(value: $studio.uiFontScale, in: 0.85...1.50, step: 0.05)

                HStack {
                    Text("Code & diff")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                    Spacer()
                    Text(String(format: "%.1f pt", store.codeFontSize))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.textPrimary)
                }
                Slider(value: $studio.codeFontSize, in: 11.0...22.0, step: 0.5)

                HStack {
                    Text("Right dock")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.textSecondary)
                    Spacer()
                    Text("\(Int(store.rightInspectorWidth.rounded())) pt")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.textPrimary)
                    Button(store.rightInspectorVisible ? "Hide" : "Show") {
                        withAnimation(.easeOut(duration: 0.16)) {
                            store.rightInspectorVisible.toggle()
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.accentInk)
                }
                Slider(value: $studio.rightInspectorWidth, in: 260...720, step: 10)
                    .disabled(!store.rightInspectorVisible)
            }

            Divider().overlay(palette.hairline)

            // Quick Theme Swatches
            VStack(alignment: .leading, spacing: 6) {
                Text("Theme")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                WrappingTagLayout(spacing: 5) {
                    ForEach(StudioThemePreset.allCases) { preset in
                        let active = store.themePreset == preset
                        let swatch = StudioThemePalette.resolve(theme: preset, accent: store.accentPreset, recording: app.recordingMode)
                        Button {
                            store.themePreset = preset
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(swatch.windowBackground)
                                    .frame(width: 9, height: 9)
                                    .overlay(Circle().strokeBorder(swatch.textPrimary.opacity(0.4), lineWidth: 0.75))
                                Text(app.recordingMode && preset == .studioGraphite ? "Warm charcoal" : preset.displayName)
                                    .font(.system(size: 11, weight: active ? .medium : .regular))
                                    .foregroundStyle(active ? palette.accentInk : palette.textPrimary)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(
                                active ? palette.accentSubtle : palette.raisedBackground,
                                in: RoundedRectangle(cornerRadius: Theme.tagRadius)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.tagRadius)
                                    .strokeBorder(active ? palette.accent.opacity(0.55) : palette.hairline, lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().overlay(palette.hairline)

            HStack {
                Button("All Appearance Settings…") {
                    dismiss()
                    app.openSettings(tab: .appearance)
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.accentInk)

                Spacer()

                Button("Reset") {
                    store.resetZoom()
                    store.themePreset = .system
                    store.accentPreset = .default
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
                .foregroundStyle(palette.textMuted)
            }
        }
        .padding(Theme.space3)
        .frame(width: 316)
        .background(palette.cardBackground)
    }
}
