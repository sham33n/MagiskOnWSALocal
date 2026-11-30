# PDF Studio for iPad

A native SwiftUI + PDFKit PDF editor for iPad (iOS/iPadOS 16+).

## Features

**Library**
- Import PDFs from Files, or use "Open in PDF Studio" from other apps.
- Scan paper documents with the camera, with optional OCR so scans are searchable and selectable.
- Turn photos into a PDF (also with OCR).
- Create blank PDFs (A4 or Letter, portrait or landscape).
- Merge several PDFs in the order you pick.
- Rename, duplicate, share, delete, search and sort.
- Files are also visible in the Files app under *On My iPad › PDF Studio*.

**Annotating**
- Pen and highlighter with smoothed strokes and adjustable colour, width and opacity.
- Apple Pencil-only mode (pencil draws, fingers scroll), and double-tap on the Pencil toggles the eraser.
- Highlight, underline or strike through selected text, and copy text.
- Text boxes with a font size picker, and sticky notes.
- Rectangles, ellipses (outlined or filled), lines and arrows.
- Signatures: draw them once, save several, and place them anywhere.
- Insert images from Photos.
- True redaction: on save, the page is rasterized so the hidden text is removed.
- Eraser, plus a Move tool to select, drag, resize, recolour, edit or delete annotations.
- Undo and redo for annotations and page operations (⌘Z / ⇧⌘Z).
- Fill in interactive PDF forms with the Select tool.

**Pages**
- Page manager: multi-select, drag to reorder, rotate, duplicate, delete.
- Insert blank pages or pages from another PDF.
- Extract selected pages to a new PDF.
- Thumbnail sidebar with a context menu, table of contents and bookmarks.

**Document tools**
- Full-text search with match case, highlighted results and context snippets.
- Watermark and page number stamping.
- Edit document properties (title, author, subject, keywords).
- Export with a password, export flattened, export pages as PNG, print, or share.
- Layouts: single page, continuous, two-up, horizontal scrolling, book mode.
- Autosaves when you leave a document or the app goes to the background (⌘S also saves).

## Building

GitHub Actions (`.github/workflows/pdfstudio-ipa.yml`) builds an **unsigned** IPA on every push that touches `PDFStudio/`. The IPA is attached to a `pdfstudio-build-N` pre-release and also uploaded as a workflow artifact.

To build locally on a Mac:

```sh
brew install xcodegen
cd PDFStudio
xcodegen generate
open PDFStudio.xcodeproj   # set your Team under Signing & Capabilities, then Run
```

## Signing the IPA

The IPA is built with `CODE_SIGNING_ALLOWED=NO`. Re-sign it with your certificate and a provisioning profile that includes your iPad's UDID, for example with:

- **Sideloadly** or **AltStore**, using your Apple ID, or
- **fastlane `resign`** / **iOS App Signer**, using a development or ad-hoc profile:
  ```sh
  fastlane run resign ipa:PDFStudio-unsigned.ipa \
    signing_identity:"Apple Development: Your Name (TEAMID)" \
    provisioning_profile:path/to/profile.mobileprovision \
    bundle_id:com.yourteam.pdfstudio
  ```

The default bundle identifier is `com.pdfstudio.app`. Change it to one that belongs to your team.
