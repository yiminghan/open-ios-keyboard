import KeyboardCore
import SwiftUI

/// Dedicated visual studio for browsing, auditioning, and selecting mechanical switch sounds.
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
    @Binding var volume: Double
    @Binding var mechanicalKeycaps: Bool
    let previewPlayer: KeySoundPlayer

    @State private var activeFilter: Filter = .all
    @State private var auditioningSound: KeySound?
    @State private var auditionTask: Task<Void, Never>?
    @State private var selectionFeedbackCounter = 0
    @State private var testText = ""
    @FocusState private var isTesting: Bool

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
            VStack(alignment: .leading, spacing: 24) {
                filterBar

                VStack(spacing: 0) {
                    mechanicalStyleCard
                    if activeFilter == .all {
                        Divider().padding(.leading, 70)
                        offOptionCard
                    }
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.07), lineWidth: 0.5))

                ForEach(visibleCategories, id: \.self) { category in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(category.title)
                            .font(.title3.weight(.bold))
                            .padding(.horizontal, 4)

                        LazyVGrid(columns: cardColumns, spacing: 14) {
                            ForEach(category.sounds, id: \.self) { sound in
                                KeyboardSoundCard(
                                    sound: sound,
                                    isSelected: selectedSound == sound,
                                    isAuditioning: auditioningSound == sound,
                                    onSelect: { select(sound) },
                                    onAudition: { audition(sound) }
                                )
                            }
                        }
                    }
                }

                Text("Key sounds follow the silent switch and media volume, and require Allow Full Access.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Key Sounds")
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selectedSound != .off {
                acousticControlDock
            }
        }
        .sensoryFeedback(.selection, trigger: selectionFeedbackCounter)
        .onChange(of: selectionFeedbackCounter) {
            isTesting = selectedSound != .off
        }
        .onAppear {
            previewPlayer.configure(sound: selectedSound, volume: volume)
            previewPlayer.activate()
        }
        .onDisappear {
            auditionTask?.cancel()
            auditioningSound = nil
        }
        .onChange(of: volume) {
            previewPlayer.configure(sound: selectedSound, volume: volume)
        }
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

    private var mechanicalStyleCard: some View {
        let tintColor = selectedSound.presentation?.accentColor ?? Color.accentColor
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(mechanicalKeycaps ? tintColor.opacity(0.20) : Color(uiColor: .tertiarySystemGroupedBackground))
                    .frame(width: 44, height: 34)
                Image(systemName: "keyboard.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(mechanicalKeycaps ? tintColor : .secondary)
            }

            Toggle("Mechanical Keycaps", isOn: $mechanicalKeycaps)
                .font(.headline)
                .tint(tintColor)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .animation(.snappy(duration: 0.2), value: mechanicalKeycaps)
    }

    private var offOptionCard: some View {
        let isSelected = selectedSound == .off
        return Button {
            select(.off)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(uiColor: .tertiarySystemGroupedBackground))
                        .frame(width: 44, height: 34)
                    Image(systemName: "speaker.slash.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Text(KeySound.off.displayName)
                    .font(.headline)
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.45))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var acousticControlDock: some View {
        let accent = selectedSound.presentation?.accentColor ?? .accentColor
        return VStack(spacing: 4) {
            HStack(spacing: 10) {
                if let presentation = selectedSound.presentation {
                    Image(presentation.imageName)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 28)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                        )
                }

                Text(selectedSound.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 4)
                Slider(value: $volume, in: 0...1) {
                    Text("Volume")
                } onEditingChanged: { isEditing in
                    if !isEditing {
                        audition(selectedSound)
                    }
                }
                .frame(maxWidth: 124)

                Image(systemName: "speaker.wave.3.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    audition(selectedSound)
                } label: {
                    Image(systemName: auditioningSound == selectedSound ? "waveform" : "play.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(accent.gradient))
                        .frame(height: 44)
                        .contentShape(Rectangle())
                        .symbolEffect(.variableColor.iterative, isActive: auditioningSound == selectedSound)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play typing demo")
            }

            HStack(spacing: 12) {
                TextField("Type to test", text: $testText)
                    .textFieldStyle(.roundedBorder)
                    .focused($isTesting)
                    .submitLabel(.done)
                    .onSubmit { isTesting = false }
                if isTesting {
                    Button("Done") { isTesting = false }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(minHeight: 44)
                }
            }
            .frame(minHeight: 44)
        }
        .tint(accent)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .background(.regularMaterial)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func select(_ sound: KeySound) {
        auditionTask?.cancel()
        auditioningSound = nil
        selectedSound = sound
        previewPlayer.configure(sound: sound, volume: volume)
        selectionFeedbackCounter += 1
    }

    /// Plays a natural short typing burst for the given switch without needing to leave the gallery.
    private func audition(_ sound: KeySound) {
        auditionTask?.cancel()
        guard sound != .off else {
            auditioningSound = nil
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
    let onSelect: () -> Void
    let onAudition: () -> Void

    private var presentation: KeySoundPresentation? {
        sound.presentation
    }

    private var highlightColor: Color {
        presentation?.accentColor ?? .accentColor
    }

    var body: some View {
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
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(perform: onSelect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .animation(.snappy(duration: 0.22), value: isSelected)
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
                    Text(presentation.switchType)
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
            Text(sound.displayName)
                .font(.headline)
                .foregroundStyle(.primary)

            Spacer(minLength: 4)

            Button(action: onAudition) {
                ZStack {
                    Circle()
                        .fill(
                            isAuditioning
                                ? highlightColor
                                : (isSelected ? highlightColor.opacity(0.18) : Color(uiColor: .tertiarySystemGroupedBackground))
                        )
                        .frame(width: 34, height: 34)

                    Image(systemName: isAuditioning ? "waveform" : "play.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isAuditioning ? .white : (isSelected ? highlightColor : .primary))
                        .offset(x: isAuditioning ? 0 : 1)
                        .symbolEffect(.variableColor.iterative, isActive: isAuditioning)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preview \(sound.displayName)")
        }
        .padding(.leading, 16)
        .padding(.trailing, 9)
        .padding(.vertical, 6)
    }
}
