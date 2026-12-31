import SwiftUI

struct VersionInspection: View {
    let item: LibraryDocument
    let version: DocumentVersion
    let comparing: Bool
    @State private var earlier: Data?
    @State private var current: Data?
    @State private var report: PDFComparisonReport?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let report {
                PDFComparisonReportView(report: report, originalName: version.name ?? version.date.formatted(),
                    revisedName: "Current saved PDF", originalData: earlier, revisedData: current)
            } else {
                NavigationStack {
                    Group {
                        if let failure { ContentUnavailableView(failure, systemImage: "doc.badge.ellipsis") }
                        else if let earlier, !comparing { OfficePDFPreview(data: earlier) }
                        else { ProgressView() }
                    }
                    .navigationTitle(version.name ?? version.date.formatted()).navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { dismiss() } }
                }
            }
        }.task {
            do {
                let history = VersionHistory(directory: item.url.deletingLastPathComponent())
                let data = try history.data(version.id, from: item)
                earlier = data
                guard comparing else { return }
                let url = item.url
                let result = try await Task.detached {
                    guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                          size <= PDFProcessing.maximumBytes else { throw PDFProcessingError.tooLarge }
                    let saved = try Data(contentsOf: url)
                    return (saved, try PDFComparison.compare(data, saved))
                }.cancellableValue
                current = result.0
                report = result.1
            } catch is CancellationError {} catch { failure = error.localizedDescription }
        }
    }
}
