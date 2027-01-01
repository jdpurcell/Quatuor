import SwiftUI

struct DownloadingView: View {
    let model: SeparationModel
    private var progress: ModelDownloadProgress {
        ModelManager.shared.progress[model] ?? ModelDownloadProgress(fileIndex: 1, fileCount: model.files.count)
    }

    var body: some View {
        VStack(spacing: 28) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 56, weight: .ultraLight))
                .foregroundStyle(.tint)
                .symbolEffect(.pulse, options: .repeat(.continuous))

            Text("Téléchargement du modèle…")
                .font(.title3.weight(.medium))

            Text(verbatim: "\(model.name) · \(model.size.formatted(.byteCount(style: .file)))")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("Fichier \(progress.fileIndex) sur \(progress.fileCount)")
                .font(.caption)
                .foregroundStyle(.secondary)

            ProgressView(value: progress.fraction)
                .progressViewStyle(.linear)
                .frame(maxWidth: 360)

            if let fraction = progress.fraction {
                Text("\(Int(fraction * 100)) %")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(progress.bytesReceived.formatted(.byteCount(style: .file)))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Button("Annuler") { ModelManager.shared.cancel(model) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(48)
    }
}
