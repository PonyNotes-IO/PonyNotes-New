# Offline Office rendering

This directory is bundled as Flutter assets. `viewer.html` is the local,
read-only shell. It receives file bytes from Flutter after the ZIP limits in
`agent_artifact_preview.dart` have been checked. Its content security policy
blocks network access and only the bundled scripts can run.

| Asset | Source | License |
| --- | --- | --- |
| `docx-preview.min.js` | [docxjs](https://github.com/VolodymyrBaydalka/docxjs), npm `docx-preview@0.4.1` | Apache-2.0 |
| `jszip.min.js` | [JSZip](https://github.com/Stuk/jszip), npm `jszip@3.10.2` | MIT |
| `pptx-to-html.js` | [pptx-to-html](https://github.com/javier-mora/pptx-to-html), npm `@jvmr/pptx-to-html@1.1.2` | MIT |
| `xlsx.mini.min.js` | [SheetJS CE 0.20.3](https://cdn.sheetjs.com/xlsx-0.20.3/package/dist/xlsx.mini.min.js) | Apache-2.0 |
| `xlsx-render.js` | [offline_document_viewer](https://github.com/huseyiniriss/offline_document_viewer), pub.dev `0.1.0` | MIT |

The PowerPoint bundle uses the shared JSZip browser global instead of the npm
module import. The viewer requests individual slides in presentation order,
reusing image blob URLs within the document. The spreadsheet renderer limits
worksheets and merged ranges to the visible preview, skips hidden worksheets,
builds tables on demand, and preserves literal values when reading CSV/TSV.
CSV and TSV use a separate 1 MiB text limit and do not load JSZip.
Corresponding license texts are shipped alongside the engines.

SheetJS Community Edition -- https://sheetjs.com/  
Copyright (C) 2012-present SheetJS LLC  
Licensed under the Apache License, Version 2.0.
