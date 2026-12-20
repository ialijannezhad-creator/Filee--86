# Windows x86 port: feature and UI parity audit

This document tracks the 32-bit Windows port against the upstream Filee source on `main`.
A successful x86 compile is not treated as proof that a feature works: each external engine must be a real x86
binary, and conversion routes need integration tests on a Windows x86 process.

## User interface and application shell

| Area | Current status | Evidence / next check |
|---|---|---|
| Avalonia pages, windows, view models, styles, controls and assets | Source parity with upstream verified; CI gate passed | CI compares the UI source directories with `main`; a full GUI launch still needs a real Windows x86 device |
| App startup and native UI libraries | x86 publish and PE architecture check passed | Still needs a real launch on 32-bit Windows 10 |
| Installer / uninstaller OS gate | Fixed to accept Windows x86, x64 and ARM64 from the minimum supported Windows build | Unit tests cover x86, x64, ARM64 and unsupported ARM; CI also runs isolated install/update/uninstall checks |
| Classic Explorer context-menu integration | Existing registry-based integration remains in the shared Windows platform code | Needs a manual test on Windows 10 x86 |
| Windows 11 top-level Explorer menu | Not applicable to the target Windows 10 x86 system; the modern menu starts with Windows 11 | The x86 build omits the native shell extension |
| Updater | x86 runtime naming and release asset handling were adapted | Needs an end-to-end update test from an installed x86 build |

The upstream UI inventory currently contains **58 Avalonia view files** and **59 view-model source files**.
The settings/navigation pages are Home, Engines, Presets, General, Theme, Toolbar, Triggers, Watch Folders,
Fields, About and Error. Additional windows cover image editing, PDF editing/signing, metadata, RAW development,
archive passwords, engine setup, AI server/model management, presets/gallery, file groups, clipping, rename,
spreadsheet print studio, and update/feedback flows. CI enforces that these UI source directories remain identical
to upstream `main`.

## Optional external engines

| Engine | x86 status | Current evidence / limitation |
|---|---|---|
| 7-Zip | Verified x86; app integration pending | Pinned 26.06 MSI; the x86 Filee engine installer uses it to unpack Ghostscript and Tesseract packages |
| LibreOffice | Pinned x86 package; CI verification pending | Pinned 26.2.7 x86 MSI; HWP extension and Java are not bundled in the x86 package; CI checks PE32 and startup |
| ExifTool | Pinned x86 package; app integration pending | Pinned 13.68 32-bit archive; CI installs it through Filee and tests a JPEG metadata round-trip |
| FFmpeg / ffprobe | Pinned x86 package; app integration pending | Pinned Win32 build; CI installs it through Filee and uses it for audio generation and Whisper preprocessing |
| Tesseract OCR | Pinned x86 package; app integration pending | Pinned 5.3.0 Win32 installer; existing real OCR tests use the x86 engine, and CI adds an x86 Filee OCR round-trip |
| calibre | Verified x86 | Pinned 5.44.0; TXT-to-EPUB smoke conversion passed with the 32-bit engine; Filee installer integration remains to be tested |
| Whisper | Pinned x86 package; app integration pending | Pinned Win32 build b4938 and base model; CI installs it with FFmpeg through Filee and attempts a real audio-to-text conversion |
| Ghostscript | Native x86 binary verified; app integration pending | Pinned official 10.08.1 Win32 installer; CI verified PE32 and a real PostScript-to-PDF conversion. A further CI test exercises Filee's own engine installer and converter path |
| Pandoc | Not yet Filee-managed on x86 | The official i386 build is old; it must not be presented as equivalent to the current Pandoc route without compatibility testing |
| WeasyPrint | Not yet Filee-managed on x86 | Current self-contained Windows package is not verified for x86 |
| Upscayl image upscaler | Not yet supported by a verified x86 package | Current pinned Windows binary is not an x86 build; do not expose it as available without a compatible binary |
| rhwp HWP engine | x86 cross-build added; CI verification pending | Pinned Rust source is cross-compiled for i686; the x86 app will test HWPX-to-PDF through rhwp |
| Unhwp native library | x86 cross-build added; CI verification pending | Pinned Rust source is cross-compiled for i686; the x86 app will test HWPX-to-TXT and DLL loading |

## Built-in conversion families

The x86 target uses the same managed Filee.Core and Filee.Engines source as upstream. The app's advertised format
catalog therefore remains present; this does **not** mean every route is already verified on x86. Native dependencies,
Windows-only codecs, optional engines and format-specific edge cases can still affect individual routes.

The audit must cover at least these families from the upstream format catalog:

- Images, camera RAW, layered images, vector graphics and PDF.
- Documents, spreadsheets, presentations and HWP/HWPX.
- Text, markup, e-books and comics.
- Video, audio, subtitles and OCR.
- Archives, CAD, fonts, structured data and 3D models.
- Geospatial data, G-code, palettes, MIDI and specialist formats.

For every advertised route, record whether it is built-in, requires a verified x86 engine, requires a user's own compatible
engine, or is unavailable on x86. Do not count a visible menu item as a working conversion.

## Validation gates

1. Restore and build the `win-x86` RID.
2. Run the managed test suite.
3. Verify each bundled/downloaded native executable has PE machine `0x014C` and starts.
4. Run real conversion tests for each external engine, not just `--version`.
5. Launch the x86 app and installer on an actual Windows 10 32-bit environment.
6. Exercise classic Explorer integration, settings, presets, watch folders, update flow and CLI.
7. Compare the full set of advertised format routes against actual successful conversions.

**Port status: in progress.** The current installer/portable artifact is a verified x86 build, not a feature-complete parity release.
