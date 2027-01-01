import SwiftUI

extension ColorScheme {
    var modelWarning: Color {
        self == .dark ? .orange : .orange.mix(with: .black, by: 0.1)
    }
}

extension ModelManager {
    func title(for model: SeparationModel) -> String {
        if !model.supported() { return String(localized: "\(model.name) (indisponible)") }
        if installed[model] == nil { return String(localized: "\(model.name) (non installé)") }
        return model.name
    }
}

struct ModelProgress: View {
    let model: SeparationModel
    let progress: ModelDownloadProgress

    var body: some View {
        HStack {
            Text("Fichier \(progress.fileIndex) sur \(progress.fileCount)")
                .font(.caption.monospacedDigit())
            ProgressView(value: progress.fraction)
                .progressViewStyle(.linear)
                .frame(width: 100)
            Button("Annuler", systemImage: "xmark.circle.fill") { ModelManager.shared.cancel(model) }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
        }
    }
}

struct ModelsView: View {
    private let manager = ModelManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var removing: SeparationModel?
    @State private var failure: String?

    private var displayPath: String {
        // Foundation abbreviates the sandbox container as ~. Finder uses the account home.
        let path = manager.root.path
        guard let directory = getpwuid(getuid())?.pointee.pw_dir else { return path }
        let home = String(cString: directory)
        guard path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: displayPath)
                    .foregroundStyle(.secondary)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(manager.root.path)
                Spacer()
                Button("Afficher dans le Finder") {
                    do {
                        try FileManager.default.createDirectory(at: manager.root, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(manager.root)
                    } catch { failure = error.localizedDescription }
                }
            }
            .padding(20)
            ForEach(SeparationModel.allCases, id: \.self) { model in
                Divider()
                row(model).padding(20)
            }
        }
        .frame(width: 590)
        .onAppear { manager.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { manager.refresh() }
        }
        .alert("Désinstaller \(removing?.name ?? "") ?", isPresented: .init(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { model in
            Button("Désinstaller", role: .destructive) {
                do { try manager.uninstall(model) } catch { failure = error.localizedDescription }
            }
            Button("Annuler", role: .cancel) {}
        } message: { _ in
            Text("Le modèle devra être téléchargé à nouveau pour être utilisé.")
        }
        .alert("Erreur", isPresented: .init(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: { Text(verbatim: failure ?? "") }
    }

    private func row(_ model: SeparationModel) -> some View {
        let size = manager.installed[model]
        return HStack(spacing: 14) {
            Group {
                if !model.supported() {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(colorScheme.modelWarning)
                } else if size != nil {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        .accessibilityLabel("Installé")
                } else {
                    Image(systemName: "arrow.down.circle").foregroundStyle(.secondary)
                }
            }
            .font(.title2)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: model.name).font(.headline)
                HStack(spacing: 5) {
                    if size == nil {
                        Text("≈ \(model.size.formatted(.byteCount(style: .file))) après installation ·")
                    }
                    Button("Licence MIT") {
                        if let url = Bundle.main.url(forResource: "StemFission-Licenses", withExtension: "txt") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if !model.supported() {
                Text("16 Go de mémoire requis").foregroundStyle(colorScheme.modelWarning).help(model.requirement)
            }
            if let size {
                Text(size.formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                Menu {
                    Button("Désinstaller…", role: .destructive) { removing = model }
                } label: {
                    Label("Options", systemImage: "ellipsis")
                }
                .labelStyle(.iconOnly)
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(manager.inUse == model)
            } else if let progress = manager.progress[model] {
                ModelProgress(model: model, progress: progress)
            } else if model.supported() {
                Button("Installer") {
                    Task {
                        do { try await manager.install(model) }
                        catch is CancellationError { }
                        catch { failure = error.localizedDescription }
                    }
                }
            }
        }
    }
}
