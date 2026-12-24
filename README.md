# texter [![Test](https://github.com/bycruz/texter/actions/workflows/test.yml/badge.svg)](https://github.com/bycruz/texter/actions/workflows/test.yml)

Text shaping and glyphs from what the machine already has.

A bundle of texter is nothing at all. Reading a font file, turning a string into the glyphs it is
drawn from, and drawing one of those glyphs is text, and every desktop already has a library that
does it -- the one it draws its own windows with. What this package is, is one API over whichever
of those the machine turned out to have.

That is worth more than it sounds, because what a desktop's own text library knows is every script
the desktop can display:

- **Arabic, Hebrew, Syriac** are joined and reordered rather than drawn a letter at a time.
- **Devanagari, Thai, Khmer, Myanmar** are reordered and stacked by the script's own rules.
- **Chinese, Japanese, Korean** are read out of fonts whose outlines are CFF, which a reader of
  TrueType outlines alone cannot open.
- **Emoji** come as the font's own picture of them -- the layers of a COLR font, the bitmaps of a
  CBDT or sbix one, and the *paint graph* of a COLR v1 one, which FreeType reads and will not paint
  and `texter-freetype` does -- and not as a shape with nothing in it. What is handed back for one of
  those is four bytes of colour a pixel rather than one of coverage: see `texter.Ink`.
- **A line of two directions** -- a word of Arabic inside a line of English -- is cut into runs and
  put in the order a screen draws them.

None of that is written here, and none of it is a package a caller has to find: it is the platform.

## Backends

| Platform | Package | What it uses |
| -------- | ------- | ------------ |
| linux | `texter-freetype` | FreeType, HarfBuzz, fribidi |
| android | `texter-android` | the app framework's `Font`, `TextRunShaper` and `Canvas.drawGlyphs` through JNI, ICU bidi (API 31+) |
| windows | `texter-win32` | Uniscribe (`usp10`) and GDI (`gdi32`) |
| macOS | `texter-coretext` | CoreText and CoreGraphics |
| web | `texter-freetype` | FreeType, HarfBuzz and FriBidi, which are built and linked into the app |

A page cannot read the fonts of the machine, so an app for the web brings its own: name the file in `web.files` of
`lde.json`, and open it with `texter.face("fonts/Some.ttf")`.

The backend is picked by the platform and pulled in by the feature that platform turns on, which is
what `packages/texter/lde.json` says and what lde does with it:

```json
"features": {
	"linux": ["texter-freetype"],
	"android": ["texter-android"],
	"windows": ["texter-win32"],
	"macos": ["texter-coretext"],
	"web": ["texter-freetype"]
}
```

Android does not let an app load its FreeType or HarfBuzz: they are private to the platform. What
it does let an app use is the framework they sit under, so `texter-android` shapes with Minikin and
HarfBuzz through `TextRunShaper`, draws with Skia through `Canvas.drawGlyphs`, reads which glyph a
character is from the font's own `cmap`, and arranges a line with the ICU an app may link. It needs
Android 12 (API 31), the first release with all of those.

A program on linux installs `texter-freetype` and neither of the other two, and the code that could
not run where it is running is not in the bundle, not in the lockfile and not on disk. What is left
in the bundle is a handful of lua files -- the API, the backend of that platform, and the reading of
strings and names the two of them share -- and not a line of C.

## Installation

```bash
lde add texter
```

```lua
local texter = require("texter")

if not texter.available() then
	print(texter.why())   -- "No FreeType on this machine: it is what reads font files and draws
	                      -- their glyphs", or which of the backend's libraries is not there
end

local face = assert(texter.face("/usr/share/fonts/google-noto/NotoSans-Regular.ttf"))
local line = texter.shape(face, "abc مرحبا abc", 24)

for _, glyph in ipairs(line.glyphs) do
	-- in the order a screen draws them, from the left: where to put it, which glyph of the font
	-- it is, and which byte of the string it came from
	local ink = texter.ink(face, glyph.glyph, 24)
	print(glyph.x, glyph.glyph, glyph.cluster, ink.width, ink.height, ink.left, ink.top)
end
```

`texter.provider` is the same reader in the shape a UI library asks for one: `open(path, index)` or
`openBytes(content, index)`, which answer with a face whose `hasGlyph`, `metrics`, `advance`, `ink`
and `freeInk` are what packs a glyph into an atlas, and `shape` and `ink`, which are what drawing a
line as glyphs rather than characters needs. It is what [wonderland](https://github.com/bycruz/wonderland) draws its text with:
a screen of text is read, shaped and drawn by the machine's own libraries, and wonderland ships no
reader at all.

`examples/shapes` is the same thing as a program that prints what every sample came to, and it is
the thing to run on a machine whose backend has never run there:

```bash
lde run -C examples/shapes
```

## What it answers with

| | |
| - | - |
| `texter.available()` | whether this machine has the libraries text is drawn with |
| `texter.why()` | what is missing, where it is missing |
| `texter.face(path, index?)` | a font file read: a whole file, one font of a collection, at any size afterwards |
| `texter.faceBytes(content, index?)` | the same face read from the font's bytes, with no file to open |
| `texter.shape(face, text, pixelHeight, opts?)` | a line: the glyphs it is drawn from, where each goes, and which byte of the string it came from |
| `texter.ink(face, glyph, pixelHeight)` | one glyph of a font: its size, where it sits, and its pixels -- coverage, or colour for a glyph a font draws as a picture |
| `texter.metrics(face, pixelHeight)` | how tall a line of it is: above the baseline, below it, and the gap between lines |
| `texter.penOf(line, byte)` | where a caret for a byte of the line goes |
| `texter.byteAt(line, x)` | which byte of the line a point is over |
| `texter.install()` | hands all of it to wonderland, if wonderland is there |

What those come back as is described in `packages/texter/src/init.lua` as `texter.Face`,
`texter.Line`, `texter.Glyph`, `texter.Run` and `texter.Ink`. Three things about them are the
contract every backend keeps, and they are what makes this a library rather than three bindings:

**A cluster is a byte of the string.** Not a character, not a UTF-16 unit and not a glyph: the byte
of the Lua string that glyph came from, from nought. That is what a caret, a click and a selection
are about. Windows counts a line in UTF-16 units and macOS the same, HarfBuzz counts characters, and
all three are mapped back to bytes by `texter-common`.

**A line is in the order a screen draws it.** `line.glyphs` goes left to right, whatever direction
the text reads in, so a renderer draws them in the order they came and never has to know about bidi.
`line.runs` are the same for the stretches of the line that are set in one direction, in the order
they are drawn in, each with the bytes it covers and whether it is set right to left.

**A pixel height is a line's height.** How tall a line of a font is at that size is what `metrics`
answers, and what a glyph's ink is measured against: `ink.left` from the pen and `ink.top` from the
baseline, both in whole pixels, `ink.top` nought or less for a glyph that sits above the baseline.
It is not an em size, and it is not the size a font file says.

## It has been run on these

| | linux | windows | macOS | android |
| - | ----- | ------- | ----- | ------- |
| machine | Nobara 44 (KDE), x86_64 | Windows 10.0.26200, x86_64 | macOS 14.8.8, x86_64 | Pixel 7, Android 17, arm64 |
| `texter` | 3 passed | 3 passed | 3 passed | – |
| `texter-common` | 10 passed | 10 passed | 10 passed | – |
| `texter-freetype` | 23 passed | – | – | – |
| `texter-win32` | – | 14 passed | – | – |
| `texter-coretext` | – | – | 14 passed | – |
| `texter-android` | – | – | – | 14 passed |
| `examples/shapes` | run | run | run | – |
| `bench.lua` | run | run | run | – |

A package of another platform's backend skips rather than fails, which is what the skips are.

What each backend was verified to have got right is in its own tests, and what running it on the
machine changed is written at the top of each backend's source: on windows the matrix a glyph
outline is asked for is four sixteen point sixteen longs, and not the shorts the name `MAT2`
suggests, and every glyph of every font comes back as an error until that is right. On macOS a
`CFIndex` is a long, and a range of a line declared as an int is a range CoreText reads out of
nothing: every glyph of a run comes back nought, no index has a byte, and nothing about it is an
error. Both of those were found by running this, which is the reason this section is a table.

Emoji are the other half of that. A character outside the basic plane is two UTF-16 units on windows
and macOS, and the parts of those two that answer a character a glyph -- `GetGlyphIndices`,
`CTFontGetGlyphsForCharacters` with one unit -- answer with nothing at all for one: what knows that
a pair is one character is the shaper, so what an emoji's glyph is asked of is the shaper, and on
windows it is also the only thing there that shapes an emoji sequence into the one glyph it is drawn
as. What Uniscribe then says of a cluster of a surrogate pair is not the unit it came from -- two
emoji come back as two glyphs that both came from the first of them -- so a run that holds one is
shaped a picture at a time and clustered where each was shaped. There are tests for all of it in
each backend's own folder, and a font that draws emoji is one this library brings to none of them:
a machine without one skips those tests rather than failing them.

## What is not in it

| | |
| - | - |
| Shaping *inside* a line of wonderland | texter shapes a line and wonderland's text layout draws a glyph a character, so a run of Arabic is drawn by texter's readers and as its letters apart by wonderland's layout. What is left is putting `texter.shape` between them |
| Laying a paragraph out | wrapping, line breaking, justification, tabs, hanging punctuation: a line is what this shapes, and a paragraph is a thing to be written on top of it |
| A font that is not where a caller looked | a chain of faces to fall back through is what `Line` and `hasGlyph` are for, and one is in wonderland's font manager; there is none in here |
| Colour emoji, per platform | On linux and android a colour glyph comes back with its colours: FreeType composes a COLR v0 font, hands over a CBDT or sbix bitmap, and `texter-freetype.paint` paints a COLR v1 graph. On windows and macOS it comes back as *coverage* -- GDI's outline call has no colour path at all, and what CoreText draws into here is a grey context -- so an emoji is drawn as its shape, in the colour of the text it is in. What would fix each is written down where it belongs: DirectWrite for windows, a colour bitmap context for macOS |
| Colour emoji in a renderer | the colour of a glyph is handed over; what packs it is a caller's, and a renderer whose atlas holds one byte a pixel draws that as nothing until it grows a second kind of page |
| macOS fallback fonts | CoreText puts a font of its own in for a script a face has not got: those glyph ids are not of the face, so their ink is nothing. A caller that draws them opens a face that has them |
| A line height that is exact on windows | GDI's font mapper rasterises in whole pixels and has no cell for every size: twenty-four pixels is twenty-four, twenty is nineteen, and asking again is what settles on the closest of them |
| An installed font, by name | a face is a file: what fonts a machine has, and which one is called `Noto Sans`, is `fontconfig` and a font directory walk, which is wonderland's `wonderland.font.scan` |
| iOS | iOS has no backend, which is what `why()` says there |

## The packages

| | |
| - | - |
| `packages/texter` | the one API over whatever the machine has, and the classes every backend answers with |
| `packages/texter-common` | reading a string as characters and where each of them starts, and reading a font file's own name table. A leaf: no dependencies, and both backends depend on it so that a caret lands in the same place on every platform |
| `packages/texter-freetype` | FreeType, HarfBuzz and fribidi through ffi |
| `packages/texter-android` | Android's text framework through JNI, and ICU's bidi through ffi |
| `packages/texter-win32` | Uniscribe and GDI through ffi |
| `packages/texter-coretext` | CoreText and CoreGraphics through ffi |

## Testing

There is no test runner to install: every package has tests, and `lde test` runs the ones of the
package it is run in.

```bash
lde test -C packages/texter           # the API and the backend its platform picks
lde test -C packages/texter-freetype  # the machine's own text, if this machine is linux
lde test -C packages/texter-win32     # ... if it is windows
lde test -C packages/texter-coretext  # ... if it is macOS
```

`texter-android` runs inside an app, so its tests run on a phone: `examples/android-tests` is an app
that bundles them and writes each result to logcat.

```bash
cd examples/android-tests && lde install && lde compile --target android-aarch64-apk
adb install -r texter-android-tests.apk
adb shell am start -n dev.lde.texter_android_tests/android.app.NativeActivity
adb logcat -s lde   # PASS / FAIL lines, then RESULT
```

A backend's tests run on the platform they are a backend for and nowhere else: they load the
platform's own libraries, so on anything else they skip rather than fail, which is what makes `lde
test -C packages/texter-win32` on a linux machine a green run with the windows tests skipped.

## What it costs

`packages/texter/bench.lua` is what shaping and packing a screen of text comes to, and what to run
after touching anything on the way:

```bash
cd packages/texter && lde run bench.lua
ROUNDS=5000 lde run bench.lua
```

It prints two numbers a call: the milliseconds, which are the fastest of several batches -- a machine
doing other things only ever makes a batch slower -- and the kilobytes it allocated, which is what
the collector then has to pay for. A line of text is shaped once a frame in a screen that rebuilds
its view, and every glyph of it is packed once, so those are the calls worth keeping small.

Three things about it are what the numbers are: reading a string, cutting it into runs and shaping
one of them allocate nothing at all but the glyphs a caller is handed, because what a string is read
into is a buffer this library keeps and grows rather than a table a character. A face is put at a
size once and left there, which is worth three times the cost of loading a glyph: asking FreeType
for a size it is already at throws away everything it has drawn and scaled for that size, so a
screen packing a line a glyph at a time pays for the outlines again every glyph on it. And what a
glyph comes to is written into room the reader keeps, rather than into a buffer made for it.

What that comes to, on the three machines this has been run on, and what the same machine came to
before the pass that found the three:

| | linux | windows | macOS |
| - | ----- | ------- | ----- |
| shape a label, 16px | 0.0026 ms | 0.0110 ms | 0.0179 ms |
| shape a sentence, 16px | 0.0157 ms | 0.0240 ms | 0.0327 ms |
| shape a line of two directions | 0.0038 ms | 0.0130 ms | 0.0339 ms |
| shape an empty line | 0.0002 ms | 0.0000 ms | 0.0057 ms |
| ink one glyph | 0.0126 ms | 0.0840 ms | 0.0046 ms |
| shape and pack forty lines | 28.0 ms | 219 ms | 13.0 ms |
| the same, before | 100.3 ms | – | 44.1 ms |
| what one of those calls allocates | 636 KB | 1636 KB | 1930 KB |
| the same, before | 905 KB | 2028 KB | 2401 KB |

What is left of the allocation is what a caller is handed: a table a glyph of the line. What GDI
costs is GDI's: its outline call is a hundred microseconds a glyph where FreeType's is twelve, and
nothing this library does with it is more than a copy of what comes back. A screen packs a glyph
once -- the ink of a glyph at a size does not change -- so forty lines are two thousand glyphs
packed here and some hundreds in a screen that keeps what it packed.
