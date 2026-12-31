import SwiftUI
import PDFKit

struct ShareFieldChecks: View {
    @ObservedObject var session: DocumentSession
    @Binding var editing: FormField?
    let open: (FormField) -> Void

    var body: some View {
        let issues = session.formFields.filter { field in
            if field.kind == .signature { return field.annotation.value(forAnnotationKey: .widgetValue) == nil }
            guard field.isFilled, field.kind == .text || field.kind == .multilineText,
                  let size = field.annotation.font?.pointSize else { return false }
            return (size > 0 && size < 8) || TextBoxLayout.fixedOverflow(field)
        }
        if !issues.isEmpty {
            Section {
                ForEach(issues) { field in
                    let signature = field.kind == .signature
                    let issue = signature ? "Check signature" : (TextBoxLayout.fixedOverflow(field) ? "May be clipped" : "Small text")
                    Button {
                        if session.canFormatFillField(field) { editing = field } else { open(field) }
                    } label: {
                        Label("\(issue) · \(field.title) · Page \(field.pageIndex + 1)",
                              systemImage: signature ? "signature" : "textformat.size")
                    }.accessibilityIdentifier(signature ? "share.signature" : "share.smallText")
                    if !signature && TextBoxLayout.fixedOverflow(field) && session.canFormatFillField(field) {
                        Button("Auto-fit \(field.title)", systemImage: "textformat.size.smaller") {
                            if !session.formatFillField(field.id, fixed: false) { editing = field }
                        }.accessibilityIdentifier("share.autoFit")
                    }
                }
            } header: { Text("Review before sharing") } footer: {
                Text("Check clipped answers, text below 8 pt and signature fields without a value. A handwritten mark may already be on the page. You can still share.")
            }
        }
    }
}
