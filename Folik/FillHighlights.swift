import PDFKit
import SwiftUI

@MainActor
enum FillHighlight: String, CaseIterable {
    case unanswered, required, filled

    var color: UIColor {
        switch self {
        case .unanswered: FolikTheme.annotationBlue
        case .required: .systemOrange
        case .filled: .systemGreen
        }
    }

    var dash: [CGFloat] {
        switch self {
        case .unanswered: [5, 3]
        case .required: []
        case .filled: [1, 3]
        }
    }

    var title: String {
        switch self {
        case .unanswered: "Unanswered"
        case .required: "Required"
        case .filled: "Filled"
        }
    }

    static func states(for fields: [FormField]) -> [String: Self] {
        var states: [String: Self] = [:]
        for field in fields {
            if field.isFilled { states[field.logicalID] = .filled }
            else if field.isEditable && states[field.logicalID] != .filled {
                if field.isRequired { states[field.logicalID] = .required }
                else if states[field.logicalID] == nil { states[field.logicalID] = .unanswered }
            }
        }
        return states
    }
}

struct FillHighlightControl: View {
    @ObservedObject var session: DocumentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Highlight fields", isOn: $session.showsFillHighlights)
                .tint(FolikTheme.cobalt)
                .frame(minHeight: 44)
                .accessibilityHint("Shows field status on the page without changing the PDF.")
                .accessibilityIdentifier("fill.highlights")
            if session.showsFillHighlights {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { swatches }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 6) { swatches }
                }
                .font(.caption)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Dashed blue: unanswered. Solid orange: required and unanswered. Dotted green: filled.")
            }
        }
    }

    private var swatches: some View {
        ForEach(FillHighlight.allCases, id: \.self) { status in
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color(uiColor: status.color), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: status.dash))
                    .frame(width: 17, height: 12)
                Text(status.title)
            }
        }
    }
}
