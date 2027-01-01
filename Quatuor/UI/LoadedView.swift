import SwiftUI

struct LoadedView: View {
    @Environment(AppState.self) private var state
    private let manager = ModelManager.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    let source: LoadedSource

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 8) {
                Text(source.displayName)
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(metadataLabel)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            WaveformView(peaks: source.waveformPeaks, tint: .accentColor)
                .frame(height: 120)
                .padding(.horizontal, 40)

            modelPicker

            HStack(spacing: 12) {
                Button(role: .cancel) {
                    state.reset()
                } label: {
                    Label("Annuler", systemImage: "xmark.circle")
                }
                .keyboardShortcut(.escape, modifiers: [])

                Button {
                    Task { await state.separate(source) }
                } label: {
                    Label("Séparer les stems", systemImage: "waveform.path.badge.plus")
                        .padding(.horizontal, 8)
                }
                .keyboardShortcut(.return, modifiers: [])
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!manager.selected.supported())
            }
        }
        .padding(.horizontal, 48)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { manager.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { manager.refresh() }
        }
    }

    private var modelPicker: some View {
        @Bindable var manager = manager
        let model = manager.selected
        return VStack(spacing: 12) {
            HStack {
                Picker("Modèle", selection: $manager.selected) {
                    ForEach(SeparationModel.allCases, id: \.self) { choice in
                        Text(verbatim: manager.title(for: choice)).tag(choice)
                    }
                }
                .fixedSize()
                Button("Gérer les modèles…") { openWindow(id: "models") }
            }
            VStack(spacing: 5) {
                if model == .small {
                    Text("Séparation rapide et d’excellente qualité.")
                } else {
                    Text("Qualité supérieure avec un traitement nettement plus long.")
                }
                if !model.supported() {
                    Label(model.requirement, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(colorScheme.modelWarning)
                } else if let progress = manager.progress[model] {
                    ModelProgress(model: model, progress: progress)
                } else if manager.installed[model] == nil {
                    let size = model.size.formatted(.byteCount(style: .file))
                    Label("Téléchargement automatique à la première utilisation (\(size)).", systemImage: "info.circle")
                        .foregroundStyle(colorScheme == .dark ? Color.green : Color.green.mix(with: .black, by: 0.1))
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(minHeight: 42, alignment: .top)
        }
    }

    /// "3:42 · 44.1 kHz · 2 channels" — or "3:42 · 44,1 kHz · 2 canaux": every
    /// part follows the app's language, including the decimal separator.
    private var metadataLabel: String {
        let duration = Duration.seconds(source.durationSeconds)
            .formatted(.time(pattern: .minuteSecond(padMinuteToLength: 1, roundFractionalSeconds: .towardZero)))
        let rate = Measurement(value: source.sampleRate / 1000, unit: UnitFrequency.kilohertz)
            .formatted(.measurement(width: .abbreviated,
                                    numberFormatStyle: .number.precision(.fractionLength(1))))
        let channels = String(localized: "\(source.channelCount) canaux")
        return "\(duration) · \(rate) · \(channels)"
    }
}
