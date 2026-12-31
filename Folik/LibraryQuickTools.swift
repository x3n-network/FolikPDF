import SwiftUI

struct LibraryQuickTools: View {
    let canScan: Bool
    let documents: [LibraryDocument]
    let openImporter: () -> Void
    let openScanner: () -> Void
    let openSample: () -> Void
    let openTemplates: () -> Void
    let openDocumentTool: (LibraryPDFTool, LibraryDocument) -> Void
    @AppStorage("folik.library.quickTools") private var names = "importPDF,compress"
    @State private var editing = false
    @State private var picking: LibraryPDFTool?
    @State private var pending: (LibraryPDFTool, LibraryDocument)?

    private var options: [LibraryTool] { LibraryTool.quickOptions(canScan: canScan) }
    private var pins: [LibraryTool] { LibraryTool.pins(from: names).filter { options.contains($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { editing = true } label: {
                HStack {
                    Text("Quick Tools").font(.subheadline.weight(.semibold)).foregroundStyle(FolikTheme.ink)
                    Spacer()
                    Image(systemName: "slider.horizontal.3").foregroundStyle(FolikTheme.cobalt)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Customize Quick Tools")
            .accessibilityIdentifier("library.quick.edit")
            if !pins.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(pins) { tool in
                            Button { launch(tool) } label: {
                                Label(tool.title, systemImage: tool.icon)
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 12).frame(minHeight: 44)
                                    .background(FolikTheme.cobalt.opacity(0.09), in: Capsule())
                            }
                            .foregroundStyle(FolikTheme.cobalt)
                            .accessibilityLabel("Quick tool: \(tool.title)")
                            .accessibilityIdentifier("library.quick.\(tool.rawValue)")
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $editing) { editor }
        .sheet(item: $picking, onDismiss: {
            if let (tool, document) = pending {
                pending = nil
                openDocumentTool(tool, document)
            }
        }) { tool in
            NavigationStack {
                List(documents) { document in
                    Button {
                        pending = (tool, document)
                        picking = nil
                    } label: {
                        Label(document.displayName, systemImage: "doc").frame(minHeight: 44)
                    }
                }
                .navigationTitle(tool.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { picking = nil } } }
            }
        }
    }

    private var editor: some View {
        NavigationStack {
            List(options) { tool in
                let pinned = pins.contains(tool)
                Button {
                    let updated = pinned ? pins.filter { $0 != tool } : pins + [tool]
                    names = updated.map(\.rawValue).joined(separator: ",")
                } label: {
                    HStack {
                        Label(tool.title, systemImage: tool.icon)
                        Spacer()
                        Image(systemName: pinned ? "pin.fill" : "pin")
                            .foregroundStyle(pinned ? FolikTheme.cobalt : FolikTheme.mutedInk)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tool.title)
                .accessibilityAddTraits(pinned ? .isSelected : [])
                .accessibilityIdentifier("library.pin.\(tool.rawValue)")
            }
            .navigationTitle("Pin Quick Tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { editing = false }.accessibilityIdentifier("library.quick.done")
                }
            }
        }
    }

    private func launch(_ tool: LibraryTool) {
        switch tool {
        case .importPDF: openImporter()
        case .scan: openScanner()
        case .sample: openSample()
        case .templates: openTemplates()
        default: picking = LibraryPDFTool(rawValue: tool.rawValue)
        }
    }
}
