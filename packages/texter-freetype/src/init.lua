-- texter-freetype: the text a linux or android machine already has.
--
--   local texter = require("texter-freetype")
--   local face = assert(texter.face("/usr/share/fonts/.../NotoSans-Regular.ttf"))
--   local line = texter.shape(face, "مرحبا بالعالم", 24)
--
-- Three libraries, all of them the machine's own: FreeType reads a font file and draws a glyph,
-- HarfBuzz turns a string into the glyphs it is drawn from, and fribidi arranges a line that is set
-- in more than one direction.
--
-- What FreeType reads and will not draw is a glyph a font states as a *graph* -- a COLR version 1
-- table, which is what a desktop's emoji font is now -- and what paints one is `paint.lua` beside
-- this: the layers, gradients, shapes, transforms and composites of the graph, into the same four
-- bytes a pixel that a COLR version 0 or a CBDT font comes back as. Nothing here is built or shipped -- what a desktop has is what this
-- uses, and what a machine without them has is `why()`.
--
-- What comes out of `shape` is what a renderer draws: the glyphs of a line, in the order they are
-- drawn in, where each of them is, and which byte of the string it came from -- which is what a
-- caret is placed from and what a click is answered with.
local bidi = require("texter-freetype.bidi")
local freetype = require("texter-freetype.freetype")
local harfbuzz = require("texter-freetype.harfbuzz")
local utf8 = require("texter-common").utf8

-- An array of a known size, made in one go rather than grown a rehash at a time: what a line is is
-- a table of a glyph each, which is the one table a caller is handed and the one worth sizing.
local table_new = require("table.new")

-- What one run is shaped by, written again for each run of each line rather than made for it: a
-- line of a screen is a table a run, and what HarfBuzz reads here is not kept past the call.
local runOpts = { direction = nil, language = nil, from = nil, to = nil, x = nil }

local texter = {}

-- What HarfBuzz reads each face out of, and the fonts shaped from it at each size: a face is the
-- font file and a font is a size of it, so the file is mapped once however many sizes draw text from
-- it, and a size costs a font rather than a copy of the whole file. What is kept is beside the
-- reader's face rather than on it, because a face is the reader's and this is the shaper's. The keys
-- are weak, so what is kept of a face goes when the face does.
---@class texter.freetype.Shaper
---@field face ffi.ptr<hb_face_t> # The font file, as HarfBuzz reads it
---@field fonts table<number, ffi.ptr<hb_font_t>> # The fonts of it, by the pixel height they are at

---@type table<texter.freetype.Face, texter.freetype.Shaper>
local shapers = {}

setmetatable(shapers, { __mode = "k" })

-- The bytes a face read from memory keeps, held by the fonts shaped from it: a face may be given
-- back while a caller still holds a font of it, and HarfBuzz reads the bytes where they lie.
---@type table<ffi.ptr<hb_font_t>, string>
local keptBytes = setmetatable({}, { __mode = "k" })

--- One line, shaped and placed: what a renderer draws.
---@class texter.Line
---@field glyphs texter.Glyph[] # In the order they are drawn in, from the left
---@field width number
---@field rtl boolean # Whether the line as a whole reads right to left
---@field runs texter.Run[]
---@field text string

--- Whether this machine has what a line is drawn with: a reader of fonts and a shaper of strings.
---@return boolean
function texter.available()
	return freetype.available() and harfbuzz.available()
end

--- What is missing, where something is.
---@return string?
function texter.why()
	return freetype.why() or harfbuzz.why()
end

--- Whether a line of mixed directions can be arranged, which is what fribidi is for. Without it a
--- line is set in one direction: see `bidi.paragraph`.
---@return boolean
function texter.arranges()
	return bidi.available()
end

--- What reads a face's tables for HarfBuzz: the mapping of the file it was opened from, or the
--- bytes it was opened from where it came from memory. Made once for a face and kept beside it, so
--- that every size shaped in it, and every line of every frame after that, reads the one face.
---@param face texter.freetype.Face
---@return texter.freetype.Shaper? shaper
---@return string? err
local function shaperOf(face)
	local known = shapers[face]

	if known ~= nil then
		return known
	end

	local handle, err

	if face.data ~= nil then
		-- The bytes FreeType reads a memory face from are the face's own and stay with it, so
		-- HarfBuzz reads those rather than a second copy of them.
		handle, err = harfbuzz.faceBytes(face.data, face.index)
	else
		handle, err = harfbuzz.face(face.path, face.index)
	end

	if handle == nil then
		return nil, err
	end

	local shaper = { face = handle, fonts = {} }

	shapers[face] = shaper

	return shaper
end

--- One font file, read: what the reader and the shaper both need of it. Nothing of the file is
--- read here: the reader maps it for the glyphs it draws and the shaper maps it again for the tables
--- it reads, both of them as the file is used.
---@param path string
---@param index number?
---@return texter.freetype.Face? face
---@return string? err
function texter.face(path, index)
	local mapping = harfbuzz.mapping(path)
	local face = mapping ~= nil and freetype.openMapping(mapping, path, index) or nil

	if face ~= nil then
		return face
	end

	return freetype.open(path, index)
end

--- A face from the bytes of a font rather than from a file: the reader and the shaper are handed
--- the same bytes, and neither reads a path.
---@param content string
---@param index number?
---@return texter.freetype.Face? face
---@return string? err
function texter.faceBytes(content, index)
	return freetype.openBytes(content, index)
end

--- Shapes a line: the glyphs it is drawn from, where each of them goes, and which byte of the line
--- each came from.
---
--- The line is cut into runs first -- one direction each, by the bidi algorithm -- and each run is
--- shaped in its own direction and script by HarfBuzz. What comes back is the runs in the order a
--- screen draws them, with the glyphs of each placed one after another.
---@param face texter.freetype.Face
---@param text string
---@param pixelHeight number
---@param opts { direction: "ltr" | "rtl" | "auto"?, language: string? }?
---@return texter.Line
function texter.shape(face, text, pixelHeight, opts)
	assert(face.handle ~= nil, "This face has no font file to shape from: it was not opened here")

	local characters = utf8.characters(text)
	local runs, rtl = bidi.paragraph(text, characters, opts)
	local font = texter.fontOf(face, pixelHeight)

	-- What a line is is its glyphs one after another, so they are written where the line keeps them
	-- rather than a run at a time and gathered afterwards: a run is shaped from the bytes of the
	-- line it is, and what it comes to is placed where the runs before it got to.
	local glyphs, count, x = table_new(string.len(text), 0), 0, 0.0

	for _, run in ipairs(runs) do
		runOpts.direction = run.rtl and "rtl" or "ltr"
		runOpts.language = opts and opts.language or nil
		runOpts.from = run.first
		runOpts.to = run.last
		runOpts.x = x

		local shaped, width = harfbuzz.shape(font, text, runOpts, glyphs, count)

		count += shaped
		x += width
	end

	return {
		glyphs = glyphs,
		width = x,
		rtl = rtl,
		runs = runs,
		text = text,
	}
end

--- The font a line is shaped with at a size, made once and kept: a font is a size of the face the
--- file was mapped into, and making one for every line of every frame is the machine reading the
--- same thousand tables again. A size costs a font, which is a few kilobytes, and never another
--- copy of the file: what holds the file's tables is the face every size of it shares.
---@param face texter.freetype.Face
---@param pixelHeight number
---@return ffi.ptr<hb_font_t>
function texter.fontOf(face, pixelHeight)
	local shaper, err = shaperOf(face)

	assert(shaper ~= nil, err or "This face has no font file to shape from: it was not opened here")
	---@cast shaper texter.freetype.Shaper

	local known = shaper.fonts[pixelHeight]

	if known ~= nil then
		return known
	end

	-- The em the reader draws at, in sixty-fourths of a pixel, which is what the shaper is given so
	-- that the two of them are measuring the same font at the same size.
	local em = freetype.em(face.handle, pixelHeight)
	local font = harfbuzz.font(shaper.face, em)

	if face.data ~= nil then
		keptBytes[font] = face.data
	end

	shaper.fonts[pixelHeight] = font

	return font
end

--- The ink of one glyph of a font, at a size: what is packed into an atlas.
---@param face texter.freetype.Face
---@param glyph number
---@param pixelHeight number
---@return texter.Ink
function texter.ink(face, glyph, pixelHeight)
	return face:inkOf(glyph, pixelHeight)
end

--- How tall a line of a font is at a size, which is what a caller places lines by.
---@param face texter.freetype.Face
---@param pixelHeight number
---@return number ascent
---@return number descent
---@return number lineGap
function texter.metrics(face, pixelHeight)
	return face:metrics(pixelHeight)
end

--- Where in a line a byte is, as the place a caret goes: the pen position of the glyph that byte
--- came from, or the end of the line where it came from nothing.
---@param line texter.Line
---@param byte number # From one
---@return number
function texter.penOf(line, byte)
	local pen = 0.0

	for _, glyph in ipairs(line.glyphs) do
		if glyph.cluster >= byte then
			return pen
		end

		pen += glyph.advance
	end

	return line.width
end

--- The bytes of a line a point is over, which is what a click on it comes to: the byte of the glyph
--- the point fell in, which is the one a caret before the next glyph sits at.
---@param line texter.Line
---@param x number
---@return number
function texter.byteAt(line, x)
	local pen = 0.0

	for _, glyph in ipairs(line.glyphs) do
		local middle = pen + glyph.advance / 2

		if x < middle then
			return glyph.cluster
		end

		pen += glyph.advance
	end

	return #line.text + 1
end

-- What a UI library asks a reader of fonts for -- see `wonderland.font.Provider`: the faces, and the
-- shaping a screen that draws its lines as glyphs rather than characters needs.
---@param path string
---@param index number?
---@return texter.freetype.Face? face
---@return string? err
local function providerOpen(path, index)
	return texter.face(path, index)
end

---@param content string
---@param index number?
---@return texter.freetype.Face? face
---@return string? err
local function providerOpenBytes(content, index)
	return texter.faceBytes(content, index)
end

---@param face texter.freetype.Face
---@param text string
---@param pixelHeight number
---@param opts texter.ShapeOpts?
local function providerShape(face, text, pixelHeight, opts)
	return texter.shape(face, text, pixelHeight, opts)
end

---@param face texter.freetype.Face
---@param glyph number
---@param pixelHeight number
---@param _opts texter.InkOpts?
local function providerInk(face, glyph, pixelHeight, _opts)
	return texter.ink(face, glyph, pixelHeight)
end

---@type texter.Provider
texter.provider = {
	open = providerOpen,
	openBytes = providerOpenBytes,
	shape = providerShape,
	ink = providerInk,
}

--- Where wonderland is there, makes these the fonts it draws with: what it reads and what it
--- shapes with, which is this machine's own libraries rather than anything shipped.
---@return boolean installed
function texter.install()
	local ok, fontManager = pcall(require, "wonderland.util.font_manager")

	if not ok then
		return false
	end

	---@cast fontManager texter.FontManager
	fontManager.setProvider(texter.provider)

	return true
end

return texter
