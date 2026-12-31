# FolikPDF

Folik is a free, open-source, local-first PDF reader and workspace for iPhone and iPad. No ads, accounts, analytics, or document uploads. Optional tips in Settings support development and unlock nothing.

## [Download FolikPDF on the App Store](https://apps.apple.com/app/folikpdf/id6808051666)

**Every PDF tool is free. No paywalls or subscriptions.**

**On the App Store: [FolikPDF 1.1.2](docs/RELEASE_NOTES_1.1.2.md)**. Screenshots below show an earlier version.

[Visit the Folik website](https://x3n.network/opensource/folik/)

---

<p align="center">
  <img src="docs/screenshots/folik-1.0.8-01-library.jpg" width="250" alt="Folik on iPhone showing PDFs in the library’s list view." />
  <img src="docs/screenshots/folik-1.0.8-02-read.jpg" width="250" alt="Folik’s iPhone reader displaying an open PDF in Read mode." />
  <img src="docs/screenshots/folik-1.0.8-03-fill.jpg" width="250" alt="Filling in an editable PDF form in Folik on iPhone." />
</p>
<p align="center">
  <img src="docs/screenshots/folik-1.0.8-04-sign.jpg" width="250" alt="The Folik signing workflow for adding a signature to a PDF on iPhone." />
  <img src="docs/screenshots/folik-1.0.8-05-redact.jpg" width="250" alt="The Folik redaction tool for marking sensitive content in a PDF on iPhone." />
  <img src="docs/screenshots/folik-1.0.8-06-grid.jpg" width="250" alt="PDF cover thumbnails arranged in Folik’s library grid on iPhone." />
</p>

Screenshots show Folik 1.0.8 on iPhone: the library list, reading, form filling, signing, redaction, and the library grid.

## What's new

- [1.1.2](docs/RELEASE_NOTES_1.1.2.md): Share a page or a ZIP, try a custom compression target, and preview page numbers. Review duplicates, rename a batch with Undo, inspect storage and document details, and compare named snapshots.
- **1.1 series:** Review suggested answers from My Information before filling blank fields, check forms before sharing, and return to recent work. Quick Tools put scans and templates within reach. Add stamps and watermarks or recover a previous version.
- [1.0.10](docs/RELEASE_NOTES_1.0.10.md): Adjust Tap to Fill text size, alignment and color, undo changes, and review small text or missed fields.

- [1.0.8](docs/RELEASE_NOTES_1.0.8.md): Full-screen reading (tap the page to hide or show the bars), PNG/JPEG page export, **More from X3N** in Settings, and optional **Support Folik** tips.
- [1.0.7](docs/RELEASE_NOTES_1.0.7.md): Library updates from the Folik folder in Files, **Refresh Library** and **Import PDFs** in Shortcuts, and batch **Organize** with **Undo**.
- [1.0.6](docs/PDF_WORD_EXPORT.md): Offline PDF-to-Word export.
- [1.0.5](docs/DUO_READER.md): Read / Fill / Build workspace and adaptive Duo reader layout.
- [1.0.4](docs/RELEASE_NOTES_1.0.4.md): Clearer sharing and faster library refreshes and reader setup; see the [performance measurements](docs/PERFORMANCE_1.0.4.md).

## Current capabilities

- Try an optional local sample form from the empty library or Add tools to practice filling, signing, and sharing

- Import one or more PDFs from Files
- Keep the library up to date with the local Folik folder in Files, or use **Import PDFs** and **Refresh Library** in Shortcuts
- Use **Add to Folik** from the system share sheet in Files, Mail, Safari, and other apps to privately queue up to 20 PDFs for the local library
- Drag PDFs from Files or another app into the Folik library on iPad, with file-backed transfer and visible drop feedback
- Make existing scanned PDFs searchable with on-device OCR, progress, cancellation, and review before saving a new copy
- Create a separate fillable copy of a scan or PDF, use on-device recognition to suggest likely fields, then place, move, resize, and remove standard text, multiline, checkbox, date, and signature fields
- Find literal text, email addresses, phone numbers, and Social Security numbers on-device, review each match, and add selected matches to a redacted copy
- Inspect PDFs for metadata, filled forms, comments, links, outlines, attachments, scripts/actions, and digital-signature fields, then review and save a sanitized image-only copy
- Create a separately named, password-protected PDF and verify that the new copy stays locked until the chosen password is entered
- Compare selectable text between two PDFs on-device, align unchanged pages across insertions or removals, and review added, removed, or changed pages with excerpts
- Run Sanitize PDF from Shortcuts, Siri, Spotlight, or an automation and receive a new local file without changing the original
- Convert JPEG, PNG, or HEIC images from Photos or Files into a named, ordered, searchable multipage PDF (up to 30 images, 20 MB each and 100 MB total)
- Convert Word DOCX and LibreOffice ODT documents on-device, review the generated PDF and conversion notes, then save the exact preview to the library
- Convert TXT (UTF-8/UTF-16) or basic RTF documents up to 5 MB into searchable PDFs with Letter-size pages; complex layouts and attachments are not supported
- Open PDFs in Folik from Files, Mail, Safari, and other apps using the system share sheet or Open In menu
- Scan multi-page paper documents with automatic edge detection and perspective correction, then add an on-device searchable text layer and save them as local PDFs
- Keep a private on-device document library with virtual folders and tags, plus a remembered list or adaptive grid layout
- Optionally lock the app with Face ID, Touch ID, or the device passcode and hide document previews in the app switcher
- Combine 2–20 selected library PDFs, review the merged result, and save a new copy
- Restore one or several PDFs from Recently Deleted with their folders, tags, favorites, bookmarks, and reading position; bulk permanent deletion requires confirmation
- Rename, duplicate, favorite, and sort documents, or select several to organize, share, favorite, or remove together
- Use batch **Organize** to change folders or add tags, with **Undo** to restore the previous labels
- Search filenames, folders, tags, and selectable PDF text across the library with a private disposable index, matching-page counts, highlighted excerpts, and expandable matching-page results
- Export PDF pages as PNG or JPEG on-device, with a preview before sharing or saving to Files
- Export a PDF to Word (DOCX) on-device
- Switch between **Read**, **Fill**, and **Build** to read a PDF, fill its fields, or build a form
- Read PDFs full-screen with native PDFKit rendering, and tap the page to hide or show the bars in reading mode
- Resume each PDF at its last-viewed page and restore its continuous, single-page, or two-page layout, with a dismissible Continue Reading card
- Browse page thumbnails and switch to Contents within the Pages panel
- Bookmark important pages locally and filter the Pages panel to return to them quickly
- Organize pages in a safe new copy: reorder, rotate, duplicate, delete, extract, insert blanks, or add pages from another PDF—with multi-step undo
- Find text incrementally with result context, progress, and previous/next navigation
- Fill standard AcroForm text, multiline, checkbox, radio, and choice fields, then save values into the local copy
- See required fields, current values, and form progress, then jump directly to the next unfinished field
- Open password-protected PDFs without retaining the password
- Switch between continuous, single-page, and two-page layouts
- Highlight, underline, or strike selected text and save the result
- Draw with a finger or Apple Pencil using selectable colors and widths
- Browse every supported annotation by page, navigate to it, and delete it with undo support
- Place notes, text boxes, rectangles, and circles with multi-step annotation undo and redo
- Add standard Approved, Draft, Confidential, and Final stamps that remain editable in other PDF apps
- Select annotations on the page, drag to move them, resize supported types, or use precise Move and Size controls
- Change annotation colors and adjust drawing or shape line widths with undo and redo
- Create a handwritten or typed signature/initials, keep it locally on-device, and reuse it across PDFs; use Sign directly from Annotations or Forms
- Share a PDF copy with editable annotations and forms, or a flattened copy that makes forms, signatures, and annotations part of the page; sharing waits for your latest changes to save successfully
- Adapt navigation for compact iPhone and regular iPad layouts
- Open different PDFs in dedicated iPad windows for Split View and Stage Manager workflows
- Support Dynamic Type, VoiceOver labels, light mode, and dark mode
- Open Folik settings for the [Folik open-source project website](https://www.x3n.network/opensource/folik/), X3N website, team feedback email, privacy details, version, and Apple Standard EULA
- Leave an optional consumable tip in **Settings → Support Folik**; tips unlock nothing, and every tool stays free
- Find links to other apps in **Settings → More from X3N**

Folik is actively developed. Keep an original copy of important documents while PDF editing compatibility continues to improve.

### Form compatibility

Choose **Add (+) → Make Fillable Copy**, or begin from a document's **… → Tools** menu, to preserve the source and open an autosaved authoring copy directly in Build. Finish offers a final name after editing; interrupted copies remain in the library. In the reader's **Forms → Build** panel, use **Suggest fields** to scan locally for likely labels, blank boxes, and checkboxes, review every proposed field, and add only the selected results. The persistent Build toolbar adds text, multiline, checkbox, date, or signature fields with repeated page taps or Place center. Arrange lets you edit labels and required flags afterward, duplicate independent blank fields, and undo/redo changes. Resized fields set the size for the next field of that type in the same session. Matching edges snap and show guides during dragging. Switch to Fill to try the form; entered values are saved. Added fields have a visible trash button in the Forms list, with confirmation and undo support. Suggestions are a starting point and may miss fields or infer the wrong type; nothing is uploaded. **Edit layout** supports direct dragging plus visible Move, Size, and Delete controls for accessibility, and its selection outline stays attached while the PDF is panned or zoomed. Field labels are limited to 80 characters, repeated labels receive independent internal field names, and required fields participate in completion tracking.

Folik supports the standard AcroForm widgets that PDFKit can edit on iOS. Checkbox and radio state is saved and restored independently from a field's display string, and radio options with the same field name are counted as one logical field. Required fields are identified from standard field flags and prioritized by the next-field navigator. For documents that expose internal field IDs instead of readable labels, Folik derives a concise label from nearby page text. A date field is a labeled standard text widget rather than a PDF JavaScript calendar, keeping the result broadly compatible and free of embedded scripts. A created signature field is intended for compatible signing apps; Folik can place its own visual handwritten or typed signature from **Annotations → Sign** or **Forms → Sign**, but it does not apply certificate-backed cryptographic signatures. Inspect & Sanitize distinguishes unsigned signature fields from fields containing a PDF signature structure, but Folik does not cryptographically verify signer identity, certificate trust, or document integrity. XFA-only forms cannot be filled by iOS; Folik detects them and explains the limitation instead of showing an empty or misleading editor. JavaScript calculations and other vendor-specific form behavior may vary, so keep an original copy of important forms.

### PDF redaction

Choose **Add (+) → Redact PDF**, then mark rectangles manually or search selectable text for a literal phrase, email addresses, phone numbers, and US Social Security numbers. Pattern matches are suggestions, not guarantees: review and deselect false positives before adding the areas. Scanned pages need **Make PDF Searchable** first. All discovery runs on-device, and nothing is uploaded.

Marked regions are painted into rendered pixels before a fresh image-only PDF is created. Source text, metadata, links, outlines, attachments, and editable form/annotation objects are not copied. Visible annotation appearances are flattened where supported. All output pages lose text selection and interactive features; rendering is limited to 200 dpi and 3,500 pixels on the longest side. Review every page before sharing. The original retains its original information. Protected files are rejected; input/output is limited to 100 MB, 500 pages, and 500 marked regions.

### PDF privacy report and sanitizing

Choose **Add (+) → Inspect & Sanitize** to review information and interactive objects a PDF may carry beyond its visible pages. Folik reports common document metadata, pages with selectable text, filled form values, comments and annotations, links, outlines, attachments or embedded files, catalog-level JavaScript or automatic actions, and digital-signature fields. Inspection happens on-device and does not modify the source PDF.

The sanitized copy rebuilds every page as a new image, including visible annotation and form appearances where PDFKit can display them. Source metadata, selectable or hidden text, links, outlines, attachments, scripts/actions, and editable form or annotation objects are not copied. This also removes text selection, search, links, form editing, accessibility text, and the validity of existing digital signatures. Rendering is limited to 200 dpi and 3,500 pixels per side. Review every page before saving or sharing; the original remains unchanged. Protected files are rejected, and input/output is limited to 100 MB and 500 pages.

The same image-only operation is available as **Sanitize PDF** in Apple Shortcuts. It accepts a PDF file and returns a newly named PDF for the next step in a shortcut or automation. Open **Settings → Shortcuts** in Folik to discover the action.

### Password-protected copies

Choose **Add (+) → Protect PDF** to create a new PDF that requires a password to open. Folik requires 6–128 characters, asks for confirmation, verifies that an empty password cannot open the result, and then verifies the chosen password before offering the copy for saving. The password is cleared from the workflow after processing and is never stored for recovery. Existing protected PDFs must first be exported as an unprotected copy before applying a different password. Keep the unchanged original until the protected copy has been reopened and checked.

### Local PDF comparison

Each changed, added, or removed result can open a corresponding original/revised page preview.

Choose **Add (+) → Compare PDFs**, or begin from a document's **… → Tools** menu, to compare selectable text in two PDFs entirely on-device. Folik aligns identical pages using their normalized extracted text so inserted or removed pages do not automatically make every later page look changed. The report counts aligned, added, removed, and changed pages and provides bounded before/after excerpts.

This is a text-and-page-structure comparison, not a visual or cryptographic comparison. It does not detect changes limited to images, positioning, fonts, colors, annotations, or other appearance details. Scanned PDFs need searchable copies from OCR first. Protected PDFs are rejected. Each input is limited to 100 MB, 500 pages, and 16 MB of extracted text; nothing is uploaded or retained as a comparison history.

### Add to Folik share extension

Choose **Add to Folik** in the system share sheet to send PDFs from Files, Mail, Safari, and other apps into Folik without first navigating through an import picker. The extension checks that every item is a readable PDF, then copies up to 20 files and 100 MB total into Folik's private shared container. The source files remain unchanged.

Queued PDFs move into the local Folik library the next time the app is active. Duplicate names receive a numbered suffix. A file that cannot be moved safely remains in the private queue for a later retry, while valid files continue importing. Sharing and import are entirely on-device and require no Folik account or network connection.

### iPad windows and drag and drop

On iPad, choose **Open in New Window** from a document's actions to place that PDF in a dedicated window. Open different documents side by side with Split View or arrange them with Stage Manager. Requesting the same PDF again brings its existing dedicated window forward instead of creating duplicates. Each window keeps its own reader navigation and panels, and remains connected to its PDF if the document is renamed.

Drop one or more PDFs from Files or another app anywhere over the Folik library to import them. Folik shows a full-library drop target, validates up to 20 readable PDFs and 100 MB total, copies them off the main thread, and removes temporary transfer files afterward. A single imported PDF opens immediately, matching the Files picker. The visible **Choose PDFs from Files** action remains available without dragging, and source files stay unchanged.

### Batch conversion

Choose **Add (+) → Batch to PDF** for up to 20 files and 100 MB total. Add PDFs, supported Office documents, TXT/RTF, or images; move items up/down or remove them before preparing separate PDFs or one combined document. Review each prepared result and its conversion notes, then save the batch. Folik asks before discarding a changed batch. Duplicate filenames get unique suffixes. Preparation failures save nothing; library saving stages and validates every PDF first and rolls back newly moved files on a handled failure. Originals remain unchanged. Combined PDFs can change outlines and page destinations, and retain the conversion limits of each source format.

### Manage the Folik folder in Files

On iPhone and iPad, PDFs stored directly in the **Folik** folder in Files (under **On My iPhone** or **On My iPad**) are the same files shown in the Folik library. Add, replace, rename, or remove them there and the library updates while Folik is active or when you return to it. Deletions made in Files are handled by Files, not by Folik’s Recently Deleted.

For an immediate check, choose **Library Actions (•••) → Refresh Library**. If you copy PDFs with Shortcuts, add Folik’s **Refresh Library** after the last file operation. Or pass PDFs directly to **Import PDFs**, which adds copies to the library and returns the number imported. It accepts up to 20 readable PDFs totaling 100 MB per action and leaves originals unchanged. Neither action mirrors a separate source folder or syncs across devices. For examples, open **Settings → Automation → Library Shortcuts**.

### Library organization and search

Tap a matching page excerpt to open that exact page with the query active in Find.

Use a document’s **… → Organize** menu to assign a virtual folder and comma-separated tags. To organize a batch, use **Select → More → Organize**. Change the folder only when you want to move the selection to a different virtual folder, or add tags without replacing existing ones. Tap **Undo** in the confirmation to restore the previous folders and tags. Folder and tag filters narrow the library without moving or renaming files. Organization is stored atomically in an app-local sidecar; unreadable metadata is not silently overwritten. Folder names are limited to 80 characters, with up to 20 tags of 40 characters each.

Library search matches filenames, folder/tag labels, and selectable PDF text, with matching-page counts and highlighted excerpts. A compact first set is shown initially; expand a result to reveal the remaining retained matching pages. Search runs off the main thread, debounces typing, and cancels superseded requests. To make repeat searches fast, extracted text is kept in a bounded, disposable cache protected by iOS file protection; entries are invalidated when a source PDF changes and stale entries are removed. Nothing is uploaded, and the cache is never required to open a document. Locked, unreadable, or oversized documents are skipped with a count. Scanned documents need OCR first.

### PDF compression

Choose **Add (+) → Compress PDF**, then Keep Resolution, Screen Optimized, or Smaller File. Native PDFKit image optimization preserves selectable text and annotations without deliberately flattening them. The preview shows original and result sizes; if optimization would make the file larger, the original bytes are retained and labeled already optimized. Image quality can change, so review before saving a new copy. Protected PDFs are not accepted. Cancellation discards the result after an in-progress native write finishes.

### Existing-PDF OCR

Choose **Add (+) → Make PDF Searchable**. Folik adds an invisible text layer to scanned pages and saves a reviewed new copy. Pages already containing text or annotations are preserved and skipped; the preview reports the counts. OCR can make mistakes, and page destinations/outlines may change. Protected PDFs are not accepted. Input/output limits are 100 MB, 500 pages, and page dimensions up to 40 inches; raster recognition is limited to 3,500 pixels on the longest side. Original page graphics are retained on processed pages.

### Export pages as images

Choose **Export Pages as Images** from the reader’s **Export and share** menu, a library document’s **… → Tools** menu, or **Add & Tools**. Export the current page in the reader, enter a range such as `1-3, 5`, or export all pages. Choose PNG or JPEG and about 150 or 300 dpi. Large pages are scaled down, and you can export up to 200 pages at a time. Preview the first image and check the total size, then share the image files or save them to a folder in Files. For a locked PDF, open and unlock it in the reader first. Everything is rendered on-device; the original PDF is unchanged.

### Export PDF to Word

Choose **Add & Tools → Export to Word**, or a library document’s **… → Tools → Export to Word**. Conversion runs entirely on-device with no account, server, or document upload. Choose **Editable layout** to reconstruct positioned editable text, supported embedded images, fonts, sizes, colors and page dimensions; or **Plain text** for a simple text-only copy. Whole-page screenshots are not offered as Word reconstruction. Editable modes optionally use on-device OCR for pages without selectable text. Review the conversion notes and text excerpt, then choose **Save Word Document…** and a destination in Files. Choosing a cloud-backed destination is your choice, not part of conversion. The source PDF remains unchanged.

Editable layout is an approximation, not a full reverse-layout engine: unavailable fonts may be substituted; unsupported image encodings/transforms, vector graphics, table structure, forms, signatures and annotations may be omitted or simplified, with conversion notes. Text remains editable and supported images remain separate image objects rather than a screenshot of the page. Scans use OCR text recovery; their original full-page scan is not layered over the reconstructed text. Review important exports in Word or Pages, where pagination and appearance may vary. Protected PDFs are rejected. Limits: 100 MB input, 500 pages, standard PDF processing page dimensions, and 2 MB of recovered UTF-8 text. A text excerpt is not a rendered Word preview.

### Office document conversion

Choose **Add (+) → Documents to PDF** for DOCX, ODT, legacy DOC, and Pages files up to 25 MB. The engine supports styled paragraphs, headings, decimal/alphabetic/Roman lists, embedded raster images (including images in table cells), source margins and table column proportions, horizontal table-cell spans, and searchable text. External web/email links remain clickable. Text boxes enter the reading flow, and footnotes/endnotes are collected at the end. Long paragraphs and table cells continue across PDF pages. Conversion happens entirely on-device, and nothing enters the library until you review the PDF and tap **Save Copy**.

This is a limited document renderer, not a full Word/LibreOffice layout implementation. Fonts may be substituted; image placement, complex table sizing, and pagination may change. Nested tables flow in reading order inside their parent cell. Headers, footers, comments, linked images, charts, and some other objects are unsupported; conversion notes identify detected limitations. Review important documents against their originals. Space-aligned text can have a different extraction/selection order in PDF viewers.

Legacy Word 97–2003 `.doc` files have a **text recovery** mode. It preserves the main text, Unicode, basic paragraph/cell boundaries, page breaks and saved field results. Formatting, images, notes, text boxes and other rich content are omitted, and tracked deletions may appear. The preview explicitly labels this mode. Export DOCX or PDF from Word when fidelity matters.

Pages support is limited to extracting `QuickLook/Preview.pdf` from a ZIP or directory package when present. Those PDF bytes are preserved exactly. Saved previews can be outdated or incomplete; modern Pages files without one require **Export → PDF** in Pages. Thumbnail images are never treated as complete documents.

Google Docs can export a DOCX copy for conversion. Direct Google account access, full Pages layout parsing, and full legacy Word formatting are not included.

See [the conversion engine architecture and compatibility notes](CONVERSION_ENGINE.md).

## Requirements

- iOS or iPadOS 18.6 or later
- Xcode 27 or later for development

## Build

Open `Folik.xcodeproj` in Xcode and run the `Folik` scheme, or build an unsigned simulator app:

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild \
  -project Folik.xcodeproj \
  -scheme Folik \
  -configuration Debug \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

## Test

`FolikTests` covers document import, scanned-image PDF generation with extractable OCR text, navigation, per-document bookmark persistence, incremental search, ink annotation persistence, note/text/shape/signature placement, protected reusable-signature storage and migration, annotation movement, resizing, and appearance, multi-step annotation undo and redo, source-preserving page organization, editable and flattened export, authored fillable copies, on-device form-field inference, and a synthetic form corpus containing text, multiline, checkbox, grouped radio, choice, signature, and XFA cases. A checked-in copy of the official [IRS Form W-9 (revision March 2024)](https://www.irs.gov/pub/irs-pdf/fw9.pdf) provides a public real-world regression case for text fields, checkboxes, XFA/AcroForm coexistence, save/reopen, readable field labels, and flattening. Persistence tests reopen written PDFs and verify annotation data, widget values, signature strokes, source preservation, independent field names, and the canonical AcroForm field tree. `FolikUITests` launches with generated document and scanned-page fixtures and exercises the library add menu, reader, page navigation and bookmark filtering, page organizer, annotation workspace, shape and signature placement, accessible annotation and form-field movement and sizing controls, on-device field-suggestion review, form-overlay alignment while zooming, drawing mode, Forms authoring and filling, regular and OCR-backed Find result navigation, About screen, and export choices.

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild test \
  -project Folik.xcodeproj \
  -scheme Folik \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  CODE_SIGNING_ALLOWED=NO
```

## Visual identity

The app icon uses Folik's folded-page **F** in standard, dark, and tinted appearances. Source-ready icon variants live in `Folik/Assets.xcassets/AppIcon.appiconset`; the in-app mark is rendered natively in `FolikTheme.swift` so it stays crisp with Dynamic Type and appearance changes.

## Architecture

```text
DocumentLibrary    Imports and owns local PDF copies
SharedPDFInbox     Validates and atomically transfers share-extension PDFs
PDFTransferItem    File-backed iPad drag-and-drop import staging
LibrarySearchIndex Bounded, disposable on-device cache for cross-library text search
PDFPrivacy         On-device document inspection and image-only sanitizing
PDFProtection      Verified password-protected PDF copy generation
PDFComparison      Bounded local text extraction, page alignment, and change reports
FillablePDFView     Source-preserving fillable-copy preparation and authoring entry point
FolikShortcuts     System Sanitize PDF action for Shortcuts, Siri, and Spotlight
DocumentScanner    Native camera capture and scanned-image PDF generation
PDFConverter       Local image and paginated TXT/RTF conversion
PDFConversionView  Image/text selection, image ordering, and conversion review
OfficeDocumentEngine  DOCX/ODT parsing and conversion orchestration
OfficePackage / OfficeXML  Bounded ZIP/XML readers
DOCXReader / ODTReader  Format-specific content and styles
OfficePDFRenderer  Shared searchable text, image and table pagination
OfficeConversionView  Document selection, compatibility notes, PDF preview and save
DocumentSession    Document state, forms, search, navigation, annotations, and persistence
DocumentExporter   Original, editable-copy, and flattened-copy export
PDFImageExporter   On-device rendering of PDF pages as PNG or JPEG
ImageExportView    Page and format selection, export preview, sharing, and saving to Files
PageOrganizer      Source-preserving page operations, merge/extract, and undo
SignatureStore     Protected local storage and legacy migration for reusable signatures
BookmarkStore      Private app-local page bookmarks, isolated by document
PDFKitView         Native PDFView bridge and live ink gesture capture
LibraryView        Library and import experience
LibraryToolsView   Grouped capture, conversion, improvement, and protection tools
ReaderStateStore   Private per-document reading position and layout persistence
ReaderView         Adaptive iPhone/iPad reader chrome
ReaderInspector    Pages, outline, search, and form tools
SettingsView       About, privacy, support, company, and legal links
TipStore           StoreKit catalog and transactions for optional consumable tips
SupportFolikView   Settings tip offers, purchase feedback, and thank-you screen
```

The project intentionally keeps document operations out of SwiftUI views so that OCR, redaction, page editing, and SPDFV-compatible operations can be tested independently.

## Privacy

Folik processes documents locally. See [PRIVACY.md](PRIVACY.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Small, focused changes with reproducible PDF fixtures are preferred.

## License

Folik is available under the [MIT License](LICENSE).

### Sample form asset

The practice PDF is bundled at `Folik/Resources/SampleForm.pdf` and copied only when requested. Rebuild it with `python3 Tools/create_sample_form.py` in a development environment with ReportLab installed. ReportLab is not an app runtime dependency. Tests verify field independence, saved canonical form values, fresh blank copies, and the sample UI workflow.

### Offline form templates

Template rows include first-page thumbnails. Personal templates can also be renamed from the gallery without changing their PDF contents.

Choose **Add & Tools → Form Templates** (or **Browse Form Templates** in an empty library) to preview a Work Order, Inspection Checklist, Meeting Notes, Expense Report, Weekly Timesheet, Project Brief, or Inventory Count form. **Start Form** saves an independent fillable copy and opens Fill mode. Templates are bundled, require no download, and stay blank for next time. Use Build to customize your copy.

Rebuild the seven PDF masters with `python3 Tools/create_form_templates.py` using ReportLab in the development environment. The app has no additional runtime dependency.

In a document’s **Forms** panel, choose **Save as My Template** to keep a personal master. Clear field answers or keep them as defaults; page content, notes, and drawn signatures remain and should be reviewed. Personal templates support page-by-page previews and create independent copies through **Start Form**. Delete a master from the gallery without removing existing library copies. Digitally signed PDFs require an unsigned original for template creation.

Suggested fields can be reviewed over a zoomable PDF preview before adding them. Tap a proposed box to include or skip it, or use its list toggle; edit labels and field types before applying. Multipage suggestions have page navigation. Review marks exist only in the disposable preview.

Build’s **Layout tools** can select several fields on one page, align edges, match dimensions, or distribute spacing. Each arrangement is one undoable change and stays inside the page. **Fill order** changes Folik’s field list and next-empty-field navigation, persists in the PDF, and supports earlier/later buttons. Unfinished required fields still take priority; other PDF apps may use their own navigation order.

After scanning, a dismissible action strip leads straight to adding form fields or finding recognized text; pages without recognized text offer Make searchable. Finishing a new form opens its Fill panel so you can try it immediately.

Sharing offers **Keep fields editable** and **Make entries part of the page**, with optional previews of the exact exported copy and page navigation. Share directly or share the previewed file. Unanswered required fields have a non-blocking review action; sharing still waits for the latest changes to save. Leaving an unshared preview removes its temporary export.
