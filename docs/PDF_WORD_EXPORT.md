# Offline PDF → Word reconstruction

## Product behavior

**Add & Tools → Export to Word** or document **… → Tools → Export to Word** defaults to **Editable layout**. **Plain text** remains available as a simpler fallback.

Editable layout creates positioned editable Word text boxes and separate supported PNG image objects. It recovers source page sizes, supported font family/size/bold/italic/color, word positions, and quarter-turn text orientation. Same-row columns use global PDF text ranges so repeated words and separated columns do not collapse into the first occurrence. OCR produces positioned text, not a full-page screenshot laid over it.

No page-screenshot conversion option is offered. Conversion has no network calls, account, external service or runtime conversion dependency. Source PDFs remain unchanged. Saving a DOCX to a cloud Files provider is a separate user-selected action.

## Compatibility limits

This is best-effort reconstruction, not a full PDF/Word layout engine. Text boxes preserve appearance better than a flowing document but are less convenient for substantial paragraph edits. Tables remain positioned text, not semantic Word tables. Vectors, annotations, forms and signatures are not reconstructed. Image masks, unsupported clips/transparency/color spaces, arbitrary image rotations and some image formats are explicitly omitted with notes. Raster scans cannot reliably separate their text and pictures.

PDFKit may substitute fonts before conversion: embedded variable/private system fonts can lose their original family and traits. The destination word processor can substitute again. Quarter-turns use vertical textbox flow for compatibility; other rotated typography remains best-effort. Document page dimensions may be rounded by destination applications.

The exporter bounds source dimensions, extracted text, XML, image counts/pixels and output bytes, and checks cancellation. CoreGraphics' internal stream decoding has no strictly bounded-decompression API, so transient native allocations cannot be guaranteed by final output-size limits alone.

## Verification

The accepted simulator run is retained in `~/.hermes/cache/scratch/folik-word-reconstruction-accepted.xcresult` with its sibling `.log`:

- 23 Swift Testing cases passed across PDFWordExportTests and PDFWordImageTests.
- Existing XCTest unit suite: 181 discovered, one optional private-corpus test skipped, zero failures.
- Three Word-export UI tests passed: menu entry, conversion and Files save, no page-image option, and stale output invalidation on style change.
- Generic iOS Release build passed (`folik-word-layout-release.log`).

Synthetic acceptance artifacts and side-by-side images are in `~/.hermes/cache/scratch/folik-word-acceptance/`. The generated DOCX was independently checked for ZIP CRC/XML validity and separately embedded image content, then opened by LibreOffice Writer and rendered to a three-page PDF. Source and rendered pages were visually compared: supported heading style/color, separate columns and image placement closely match; quarter-turn text remains readable and positioned. The fixture's green square annotation is intentionally absent, and private-font text can differ.

Quick Look is useful for single-page inspection but may ignore Word section boundaries. Writer was run as portable QA tooling from a read-only disk image, not installed in the application or used as a runtime dependency. Its scratch font configuration maps absent Helvetica to Arial for representative sans-serif substitution. The accepted app source was not modified for that rendering.

Physical-device use, Microsoft Word/Pages compatibility, full UI regression and a broad real-world document corpus remain unverified. No App Store release was performed.
