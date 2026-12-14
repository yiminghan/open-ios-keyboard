import KeyboardCore
import SwiftUI

/// Dedicated visual studio for browsing, auditioning, and selecting mechanical switch sounds.
struct KeySoundPickerView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @Binding var selectedSound: KeySound
    @Binding var volume: Double
    @State private var previewPlayer = KeySoundPlayer()

    @State private var lastActiveSound: KeySound = KeyboardSettings.defaultKeySound
    @State private var auditioningSound: KeySound?
    @State private var auditionTask: Task<Void, Never>?
    @State private var selectionFeedbackCounter = 0
    @State private var testText = ""
    @FocusState private var isTesting: Bool

    private var isSoundEnabled: Bool {
        selectedSound != .off
    }

    private var soundEnabledBinding: Binding<Bool> {
        Binding(
            get: { isSoundEnabled },
            set: { enabled in
                if enabled {
                    let target = lastActiveSound == .off ? KeyboardSettings.defaultKeySound : lastActiveSound
                    select(target)
                } else {
                    select(.off)
                }
            }
        )
    }

    private var cardColumns: [GridItem] {
        let count = horizontalSizeClass == .regular ? 2 : 1
        return Array(repeating: GridItem(.flexible(), spacing: 16), count: count)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(KeySound.Category.ordered, id: \.self) { category in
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

                Text("Key sounds require Full Access and respect Silent Mode.")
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
            acousticControlDock
        }
        .sensoryFeedback(.selection, trigger: selectionFeedbackCounter)
        .onAppear {
            if selectedSound != .off {
                lastActiveSound = selectedSound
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

    private var acousticControlDock: some View {
        let accent = selectedSound.presentation?.accentColor ?? .accentColor
        return VStack(spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: isSoundEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(width: 22)

                Slider(value: $volume, in: 0...1) {
                    Text("Volume")
                } onEditingChanged: { isEditing in
                    if !isEditing, isSoundEnabled {
                        audition(selectedSound)
                    }
                }
                .disabled(!isSoundEnabled)
                .opacity(isSoundEnabled ? 1 : 0.4)

                Toggle("Key Sounds", isOn: soundEnabledBinding)
                    .labelsHidden()
                    .fixedSize()
            }

            HStack(spacing: 12) {
                TextField("test", text: $testText)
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
            .frame(minHeight: 40)
        }
        .tint(accent)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.regularMaterial)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private func select(_ sound: KeySound) {
        auditionTask?.cancel()
        auditioningSound = nil
        if sound != .off {
            lastActiveSound = sound
        }
        selectedSound = sound
        audition(sound)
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

            if isSelected {
                HStack {
                    Spacer()

                    Label("Selected", systemImage: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(highlightColor, in: Capsule(style: .continuous))
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                        .transition(.scale.combined(with: .opacity))
                }
                .padding(12)
            }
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
