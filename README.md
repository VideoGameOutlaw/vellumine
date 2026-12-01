# Vellumine

Vellumine is an HTML and CSS rendering engine in Swift 6 that turns documents into pixels, SVG and paged PDF, with no dependencies.

![A magazine spread rendered by Vellumine](docs/hero.png)

> Built by Claude Opus 5.5, published as an experiment.

Everything in the picture is one HTML file, `demos/magazine.html`. The parser, the cascade, the layout, the rasteriser, the font reader and the PNG encoder are all in this repository. The letters are the Inkwright fonts, which another MIT project draws by code (see `fonts/README.md`).

## Features

- **HTML.** Tokenizer and tree construction after the WHATWG standard: adoption agency, foster parenting, templates, foreign content, all 2231 named character references.
- **CSS.** Syntax Level 3, Selectors Level 4 with `:is`, `:where`, `:not`, `:has` and `:nth-child(… of …)`, nesting, layers, custom properties, `calc`, `min`, `max`, `clamp`, media, supports and container queries, `revert` and `revert-layer`, counters and generated content.
- **Layout.** Block and inline formatting with margin collapsing, floats and clearance, positioned and sticky boxes, flexbox, grid, fixed and automatic tables with collapsed borders, multiple columns, aspect ratios, vertical writing. Line breaking follows UAX 14 and bidirectional text UAX 9.
- **Pages.** `@page` with sizes and margin boxes, running headers through `string-set`, footnotes, forced and avoided breaks, orphans and widows.
- **Painting.** Stacking contexts in CSS order, backgrounds, linear, radial and conic gradients, border styles and radii, shadows, transforms, opacity groups, clip paths, blend modes, filters.
- **Output.** PNG through a rasteriser with exact coverage and an own DEFLATE, SVG with text as outlines, PDF with embedded fonts, native gradients and selectable text.
- **Incremental layout.** After an edit, `update()` restyles and lays out what changed and keeps the rest.

The library does not import Foundation. Only the command line program does, for files.

## Gallery

| | |
| --- | --- |
| ![Newspaper](docs/newspaper.png) | ![Dashboard](docs/dashboard.png) |
| ![Poster](docs/poster.png) | ![Invoice](docs/invoice.png) |
| ![Page of a book](docs/book-page2.png) | ![Box model overlay](docs/inspect.svg) |

The book chapter is paged: [docs/book.pdf](docs/book.pdf). The last picture is the output of `inspect`.

## Agreement with Chromium

![Agreement per feature](docs/conformance.svg)

`tools/diff` generates random documents for each feature, lays them out in headless Chromium and in Vellumine with the same square test font, and compares every `getBoundingClientRect`. A box agrees when all four numbers are within 0.15 px. A document agrees when all of its boxes do. The last run used 1000 documents per feature with seeds that had not been looked at before:

| Feature | Boxes that agree | Documents that agree |
| --- | --- | --- |
| Block | 100.00% of 12745 | 100.0% |
| Vertical writing | 100.00% of 6874 | 100.0% |
| HTML parsing (DOM of random tag soup) | | 100.0% |
| Positioned | 99.96% of 11268 | 99.7% |
| Bidirectional text | 99.01% of 3126 | 98.5% |
| Floats | 98.41% of 12513 | 96.6% |
| Grid | 98.09% of 8784 | 96.4% |
| Inline | 98.01% of 3773 | 97.2% |
| Tables | 96.90% of 15840 | 96.4% |
| Flexbox | 95.16% of 10941 | 93.6% |
| Multi-column | 84.93% of 4047 | 68.5% |

The goal was above 99% everywhere. Block, positioned, vertical writing and bidirectional text reach it. The random documents are hostile on purpose: they combine negative margins, percentages of unknown sizes, aspect ratios and nested containers much more often than real pages do. One wrong size usually moves every box after it, so the document rate is the stricter reading. Where the standards leave a choice, or Chromium departs from them, the code mostly follows Chromium, and comments say so. Parsing follows the standard where the two differ; the one known case is `form` in a table row inside a template.

## Use

```
swift build -c release
BIN=$(swift build -c release --show-bin-path)/vellumine

$BIN render demos/magazine.html -o magazine.png --width 1640 --height 1132
$BIN render demos/poster.html -o poster.svg --width 1000
$BIN pdf demos/book.html -o book.pdf
$BIN pdf demos/poster.html -o poster.pdf --screen --width 1000
$BIN boxes demos/invoice.html --select "td" --width 900
$BIN dom demos/invoice.html
$BIN inspect demos/invoice.html -o boxes.svg --width 900
```

```swift
import Vellumine

let page = Document(html: "<p style='color: teal'>Hello</p>", viewport: Viewport(width: 400, height: 200))
page.layout()
let png = PNG.encode(page.png(scale: 2))
```

## How it works

**Margins and floats in one pass.** A block formatting context keeps the last fixed position and the margins waiting below it. A box whose top edge depends on later margins joins a list. The first line, border, padding or clearance fixes the position of the whole list at once. Floats met in the meantime wait in a second list. No block is laid out twice to find its margins.

**Lines** are broken from a flat list of characters, box edges, atomic boxes and floats. The scan remembers the last break opportunity and the floats placed before it, so it can go back. Only content is reordered for bidirectional text; the edges of inline boxes are then put around the visual extent of their contents, and isolates keep a place of their own so that neighbouring runs do not merge. Vertical alignment is resolved on a tree of inline boxes, inner boxes first, because middle and text alignment depend on what a box holds.

**Flexbox and grid** follow the numbered steps of their specifications: hypothetical sizes, the loop that freezes violating items, content-based minimums, stretch and baselines; and for tracks the initial, intrinsic, maximised, flexible and stretched sizes with spanning items in order of span.

**Tables** distribute widths between four guesses: minimums, percentages, fixed and maximum widths.

**Columns and pages** are laid out in one tall strip. A line or block that would cross a break moves to the next one, with orphans and widows checked afterwards. Painting and box queries cut the strip into slices. Column balancing raises the height by the smallest amount by which something did not fit. Footnotes reserve space at the foot of their page and the document is laid out again until the reservations are stable.

**Vertical writing** swaps the axes of the computed style, lays the contents out as if they were horizontal, and maps rectangles and paint through one matrix.

**Coverage** is exact. Each edge adds its signed area to a buffer that holds, per pixel, the change of coverage along the row, and a running sum gives the coverage. Holes run the other way round, so edges that coincide cancel.

**Incremental layout.** Each independent formatting context remembers the constraints of its last layout. An edit marks its node and the path to the root. Restyling starts at the parent of the change. Elements outside keep their boxes and, when the constraints are the same, their geometry. Style sheets with `:has`, `:empty` or container queries fall back to a full layout.

## Tests

```
swift test
```

With only the Command Line Tools on macOS, point the build at the bundled Testing framework:

```
F=$(xcode-select -p)/Library/Developer/Frameworks
L=$(xcode-select -p)/Library/Developer/usr/lib
swift test -Xswiftc -F$F -Xlinker -F$F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L
```

The tests hold layouts worked by hand from the specifications, 504 reference pairs that must give identical pixels (42 templates with 12 random values each), coverage against known areas, blend and filter results, round trips of PNG and DEFLATE, line breaking and bidirectional levels worked by hand, and 600 fuzzed documents. The incremental test makes 360 random edits to 60 documents and requires the boxes of an update to equal those of a fresh layout; it skips about 80% of the formatting contexts.

To repeat the comparison with Chromium, install `playwright-core` in `tools/diff` and run:

```
node tools/diff/run.mjs $BIN fonts/VellumineSquare.ttf 1000
SHOW=5 ALL=1 node tools/diff/run.mjs $BIN fonts/VellumineSquare.ttf 300 flex
```

## Limitations

- `@font-face` is not read: fonts are found by their family name in the fonts directory.
- Multi-column layout is the weakest part: break choices differ from Chromium in about a third of the random documents.
- Flexbox differs mostly with aspect ratios, wrapping columns and intrinsic sizes of nested containers. Automatic tables differ with percentages and collapsed borders. Grid has no subgrid: the keyword is read as an empty track list.
- `break-after: avoid` and `break-before: avoid` are not honoured.
- A table, flex container or grid moves to the next page whole when it fits there. A taller one is cut without regard to its rows.
- Text has kerning but no ligatures, no complex shaping, no hyphenation dictionary and no fallback between fonts. The Inkwright fonts cover ASCII, Western European letters and some Greek. `::first-line` and `::first-letter` are parsed and ignored.
- Vertical text is set sideways; there are no upright glyphs. Gradients and shadows inside vertical boxes turn with the text.
- No scripting, scrolling, animation, forms, SVG content or 3D transforms. Images are PNG only, 8 bits per channel, not interlaced.
- Borders of inline boxes cut around a block lose their sides at the cut. `::marker` content is text only.
- PDF output applies no filters except opacity, rasterises shadows, conic, repeating and translucent gradients, and embeds whole fonts.
- Blur uses the true Gaussian and is slow for large radii. The magazine takes about 3.5 seconds on the development machine.
- Elements deeper than 220 boxes are not laid out, and the parser stops nesting at 512 elements.
- The Linux build is set up in CI but was not run during development.

## License

MIT. The fonts in `fonts/` are MIT as well.
