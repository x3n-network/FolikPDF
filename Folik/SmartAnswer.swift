import PDFKit

struct SmartAnswer: Identifiable {
    let id: String
    let members: [String]
    let key: String
    let title: String
    let page: Int
    let kind: FormFieldKind
    let limit: Int?
    var answer: String
    var included = true

    var valid: Bool {
        !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (kind == .multilineText || answer.rangeOfCharacter(from: .newlines) == nil) &&
        answer.utf16.count <= (limit ?? Int.max)
    }

    private static func key(_ label: String) -> String? {
        let normalized = label.lowercased().filter { !" -_:".contains($0) }
        switch normalized {
        case "name", "fullname", "yourname": return "Name"
        case "email", "emailaddress": return "Email"
        case "phone", "phonenumber", "telephone", "mobile", "mobilenumber": return "Phone"
        case "address", "mailingaddress", "streetaddress": return "Address"
        case "company", "companyname", "organization": return "Company"
        default: return nil
        }
    }

    static func match(_ group: [FormField], answers: [String: String]) -> Self? {
        guard let first = group.first, [.text, .multilineText].contains(first.kind),
              let key = Self.key(first.title), let value = answers[key],
              group.allSatisfy({ field in
                  let box = field.annotation
                  return field.kind == first.kind && field.isEditable && box.widgetFieldType == .text &&
                      !box.isReadOnly && !box.isPasswordField && box.shouldDisplay &&
                      (box.widgetStringValue ?? "").isEmpty && Self.key(field.title) == key &&
                      Self.key(box.fieldName ?? "") == key
              }) else { return nil }
        let limit = group.map { $0.annotation.maximumLength }.filter { $0 > 0 }.min()
        let row = Self(id: first.logicalID, members: group.map(\.id), key: key, title: first.title,
                       page: first.pageIndex + 1, kind: first.kind, limit: limit, answer: value)
        return row.valid ? row : nil
    }
}

extension DocumentSession {
    private func smartGroups() -> [[FormField]] {
        guard let document, !isLocked, canFillForms, document.allowsFormFieldEntry else { return [] }
        refreshFormState(markModified: false)
        let groups = Dictionary(grouping: formFields, by: \.logicalID)
        return formFields.compactMap { field in
            let group = groups[field.logicalID]
            return group?.first?.id == field.id ? group : nil
        }
    }

    func smartSuggestions(_ answers: [String: String]) -> [SmartAnswer] {
        smartGroups().compactMap { SmartAnswer.match($0, answers: answers) }
    }

    func applySmartAnswers(_ rows: [SmartAnswer]) -> Int {
        var count = 0
        for row in rows where row.included && row.valid {
            guard let group = smartGroups().first(where: { $0.first?.logicalID == row.id }),
                  let first = group.first, first.kind == row.kind, first.title == row.title,
                  group.map(\.id) == row.members,
                  SmartAnswer.match(group, answers: [row.key: row.answer]) != nil,
                  setFillFieldValue(fieldID: first.id, value: row.answer) else { continue }
            count += 1
        }
        return count
    }
}
