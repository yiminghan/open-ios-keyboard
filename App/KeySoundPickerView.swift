import KeyboardCore
import SwiftUI

/// Unified studio for customizing mechanical keycaps, switch sound, and volume.
struct KeySoundPickerView: View {
    private enum Filter: Hashable {
        case all
        case category(KeySound.Category)

        var label: String {
            switch self {
            case .all: "All"
            case .category(let category): category.shortTitle
            }
        }
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Binding var selectedSound: KeySound
    @Binding var mechanicalThemeSound: KeySound
    @Binding var mechanicalKeycaps: Bool
    @Binding var volume: Double

    @State private var previewPlayer = KeySoundPlayer()
    @State private var activeFilter: Filter = .all
    @State private var auditioningSound: KeySound?
    @State private var auditionTask: Task<Void, Never>?
    @State private var selectionFeedbackCounter = 0

    private var isSoundEnabled: Bool {
        selectedSound != .off
    }

    private var activePreset: KeySound {
        selectedSound != .off ? selectedSound : mechanicalThemeSound
    }

    private var soundEnabledBinding: Binding<Bool> {
        Binding(
            get: { isSoundEnabled },
            set: { enabled in
                if enabled {
                    let restored = mechanicalThemeSound == .off ? KeyboardSettings.defaultKeySound : mechanicalThemeSound
                    selectedSound = restored
                    audition(restored)
                } else {
                    if selectedSound != .off {
                        mechanicalThemeSound = selectedSound
                    }
                    auditionTask?.cancel()
                    auditioningSound = nil
                    selectedSound = .off
                    previewPlayer.configure(sound: .off, volume: volume)
                }
                selectionFeedbackCounter += 1
            }
        )
    }

    private var cardColumns: [GridItem] {
        let count = horizontalSizeClass == .regular ? 2 : 1
        return Array(repeating: GridItem(.flexible(), spacing: 16), count: count)
    }

    private var visibleCategories: [KeySound.Category] {
        switch activeFilter {
        case .all: KeySound.Category.ordered
        case .category(let category): [category]
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                controlsCard

                filterBar

                ForEach(visibleCategories, id: \.self) { category in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(category.title)
                            .font(.title3.weight(.bold))
                            .padding(.horizontal, 4)

                        LazyVGrid(columns: cardColumns, spacing: 14) {
                            ForEach(category.sounds, id: \.self) { sound in
                                KeyboardSoundCard(
                                    sound: sound,
                                    isSelected: activePreset == sound,
                                    isAuditioning: auditioningSound == sound,
                                    onTap: { select(sound) }
                                )
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Style & Sound")
        .navigationBarTitleDisplayMode(.large)
        .sensoryFeedback(.selection, trigger: selectionFeedbackCounter)
        .onAppear {
            if selectedSound != .off && mechanicalThemeSound != selectedSound {
                mechanicalThemeSound = selectedSound
            }
            previewPlayer.configure(sound: selectedSound, volume: volume)
            previewPlayer.activate()
        }
        .onDisappear {
            auditionTask?.cancel()
            auditioningSound = nil
            previewPlayer.deactivate()
        }
        .onChange(of: volume) {
            previewPlayer.configure(sound: selectedSound, volume: volume)
        }
    }

    private var controlsCard: some View {
        let accent = activePreset.presentation?.accentColor ?? .accentColor
        return VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: $mechanicalKeycaps) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mechanical Keycaps")
                        .font(.body.weight(.medium))
                    Text("Styles your keys to match the preset below.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            Toggle(isOn: soundEnabledBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Key Sounds")
                        .font(.body.weight(.medium))
                    Text(isSoundEnabled ? activePreset.displayName : "Muted — visual style still applies")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if isSoundEnabled {
                Divider()

                HStack(spacing: 10) {
                    Image(systemName: "speaker.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Slider(value: $volume, in: 0...1) {
                        Text("Volume")
                    } onEditingChanged: { isEditing in
                        if !isEditing {
                            audition(activePreset)
                        }
                    }
                    .tint(accent)

                    Image(systemName: "speaker.wave.3.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        audition(activePreset)
                    } label: {
                        Image(systemName: auditioningSound == activePreset ? "waveform" : "play.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(accent))
                            .symbolEffect(.variableColor.iterative, isActive: auditioningSound == activePreset)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Replay \(activePreset.displayName) preview")
                }

                Text("Tap any preset below to select and hear it. Sounds require Full Access and follow Silent Mode.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(.all)
                ForEach(KeySound.Category.ordered, id: \.self) { category in
                    filterChip(.category(category))
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    private func filterChip(_ filter: Filter) -> some View {
        let isSelected = activeFilter == filter
        return Button {
            withAnimation(.snappy(duration: 0.25)) {
                activeFilter = filter
            }
            selectionFeedbackCounter += 1
        } label: {
            Text(filter.label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color(uiColor: .systemBackground) : .primary)
                .padding(.horizontal, 15)
                .padding(.vertical, 9)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? Color.primary : Color(uiColor: .secondarySystemGroupedBackground))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.primary.opacity(isSelected ? 0 : 0.10), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select(_ sound: KeySound) {
        auditionTask?.cancel()
        auditioningSound = nil
        mechanicalThemeSound = sound
        if isSoundEnabled {
            selectedSound = sound
            audition(sound)
        }
        selectionFeedbackCounter += 1
    }

    /// Plays a natural short typing burst for the given switch without needing to leave the gallery.
    private func audition(_ sound: KeySound) {
        auditionTask?.cancel()
        guard sound != .off else {
            auditioningSound = nil
            previewPlayer.configure(sound: .off, volume: volume)
            return
        }

        auditioningSound = sound
        previewPlayer.configure(sound: sound, volume: volume)
        previewPlayer.activate()

        let player = previewPlayer
        let hasRelease = sound.hasReleaseSound
        auditionTask = Task {
            let phrase: [(KeySoundKeyClass, Duration)] = [
                (.regular, .milliseconds(92)),
                (.regular, .milliseconds(84)),
                (.regular, .milliseconds(102)),
                (.regular, .milliseconds(88)),
                (.space, .milliseconds(115)),
                (.regular, .milliseconds(88)),
                (.regular, .milliseconds(96)),
                (.enter, .milliseconds(0)),
            ]

            for (keyClass, gap) in phrase {
                player.play(.down, keyClass: keyClass)
                if hasRelease {
                    try? await Task.sleep(for: .milliseconds(55))
                    guard !Task.isCancelled else { return }
                    player.play(.up, keyClass: keyClass)
                    try? await Task.sleep(for: gap)
                } else {
                    try? await Task.sleep(for: gap + .milliseconds(35))
                }
                guard !Task.isCancelled else { return }
            }

            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            auditioningSound = nil
        }
    }
}

private struct KeyboardSoundCard: View {
    let sound: KeySound
    let isSelected: Bool
    let isAuditioning: Bool
    let onTap: () -> Void

    private var presentation: KeySoundPresentation? {
        sound.presentation
    }

    private var highlightColor: Color {
        presentation?.accentColor ?? .accentColor
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 0) {
                heroPhoto
                cardFooter
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        isSelected ? highlightColor : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? 2 : 0.5
                    )
            )
            .shadow(
                color: isSelected ? highlightColor.opacity(0.16) : Color.black.opacity(0.055),
                radius: isSelected ? 9 : 6,
                x: 0,
                y: isSelected ? 6 : 3
            )
            .animation(.snappy(duration: 0.22), value: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var heroPhoto: some View {
        ZStack(alignment: .top) {
            Color(red: 0.09, green: 0.095, blue: 0.11)
                .aspectRatio(1.92, contentMode: .fit)
                .overlay {
                    if let presentation {
                        Image(presentation.imageName)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .clipped()

            LinearGradient(
                colors: [
                    Color.black.opacity(0.24),
                    Color.clear,
                    Color.black.opacity(0.22),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack {
                if let presentation {
                    Text(presentation.feelLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                        .environment(\.colorScheme, .dark)
                }

                Spacer()

                if isSelected {
                    Label("Selected", systemImage: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(highlightColor, in: Capsule(style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(12)
        }
    }

    private var cardFooter: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sound.displayName)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(sound.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isAuditioning {
                Image(systemName: "waveform")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(highlightColor)
                    .symbolEffect(.variableColor.iterative, isActive: true)
                    .frame(width: 28, height: 28)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
