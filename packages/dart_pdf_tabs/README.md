# dart_pdf_tabs

Reusable Flutter primitives for browser-style document tabs: tab-set state,
tab titles, a reorderable strip, a searchable overview, and a selectable tile.
Hosts provide their own document type, localized labels, previews, and
app-specific actions through builders and callbacks.

The package intentionally does not depend on a PDF engine or native window
APIs. A host that supports cross-window dragging can keep that behavior in its
tab builder and use the package's strip insertion slot.
