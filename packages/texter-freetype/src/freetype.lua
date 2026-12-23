-- FreeType, as much of it as drawing a glyph needs.
--
-- The library is the machine's own and is asked for by name rather than shipped: a linux or
-- android desktop has one -- every browser and toolkit on it draws with it -- and a program that
-- brings its own is a program that pays a megabyte for what it already had. What a machine without
-- one is left with is `why()`, which says so.
--
-- Only a face and its ink are here: what a string *is* -- which glyphs, in which order, how far
-- apart -- is HarfBuzz's, in the module beside this one.
local ffi = require("ffi")

ffi.cdef [[
	typedef struct FT_LibraryRec_* FT_Library;
	typedef struct FT_FaceRec_* FT_Face;
	typedef struct FT_GlyphSlotRec_* FT_GlyphSlot;

	typedef struct { long x, y; } FT_Vector;

	typedef struct {
		long width, height;
		long horiBearingX, horiBearingY, horiAdvance;
		long vertBearingX, vertBearingY, vertAdvance;
	} FT_Glyph_Metrics;

	typedef struct {
		void *data;
		void (*finalizer)(void *data);
	} FT_Generic;

	// An outline, which is what a glyph is before it is drawn: its points in 26.6, the tags that say
	// what each of them is, and where each contour ends. What the layers of a colour font are filled
	// from, and what a transform is applied to before they are drawn.
	typedef struct {
		unsigned short n_contours, n_points;
		FT_Vector *points;
		unsigned char *tags;
		unsigned short *contours;
		int flags;
	} FT_Outline;

	// The size a face is at: how one unit of the font comes to pixels, in 16.16. A colour font states
	// its gradients in font units, so this is what they are read in.
	typedef struct {
		unsigned short x_ppem, y_ppem;
		long x_scale, y_scale;
		long ascender, descender, height, max_advance;
	} FT_Size_Metrics;

	typedef struct FT_SizeRec_ {
		FT_Face face;
		FT_Generic generic;
		FT_Size_Metrics metrics;
	} FT_SizeRec;

	typedef struct { long xMin, yMin, xMax, yMax; } FT_BBox;

	typedef struct {
		unsigned int rows;
		unsigned int width;
		int pitch;
		unsigned char *buffer;
		short num_grays;
		unsigned char pixel_mode;
		unsigned char palette_mode;
		void *palette;
	} FT_Bitmap;

	typedef struct {
		short height, width;
		long size;
		long x_ppem, y_ppem;
	} FT_Bitmap_Size;

	typedef struct FT_FaceRec_ {
		long num_faces;
		long face_index;
		long face_flags;
		long style_flags;
		long num_glyphs;
		char *family_name;
		char *style_name;
		int num_fixed_sizes;
		void *available_sizes;
		int num_charmaps;
		void *charmaps;
		FT_Generic generic;
		FT_BBox bbox;
		unsigned short units_per_EM;
		short ascender;
		short descender;
		short height;
		short max_advance_width;
		short max_advance_height;
		short underline_position;
		short underline_thickness;
		FT_GlyphSlot glyph;
		FT_SizeRec *size;
	} FT_FaceRec;

	typedef struct FT_GlyphSlotRec_ {
		void *library;
		void *face;
		FT_GlyphSlot next;
		unsigned int glyph_index;
		FT_Generic generic;
		FT_Glyph_Metrics metrics;
		long linearHoriAdvance;
		long linearVertAdvance;
		FT_Vector advance;
		unsigned int format;
		FT_Bitmap bitmap;
		int bitmap_left;
		int bitmap_top;
		FT_Outline outline;
	} FT_GlyphSlotRec;

	int FT_Init_FreeType(FT_Library *library);
	int FT_Done_FreeType(FT_Library library);
	int FT_New_Face(FT_Library library, const char *path, long index, FT_Face *face);
	int FT_Select_Size(FT_Face face, int index);
	int FT_New_Memory_Face(FT_Library library, const unsigned char *file_base, long file_size, long index,
		FT_Face *face);
	int FT_Done_Face(FT_Face face);
	int FT_Select_Charmap(FT_Face face, unsigned int encoding);
	unsigned int FT_Get_Char_Index(FT_Face face, unsigned long codepoint);
	int FT_Set_Char_Size(FT_Face face, long width, long height, unsigned int hres, unsigned int vres);
	int FT_Load_Glyph(FT_Face face, unsigned int index, int32_t flags);
	int FT_Load_Sfnt_Table(FT_Face face, unsigned long tag, long offset, unsigned char *buffer, unsigned long *length);
	int FT_Render_Glyph(FT_GlyphSlot slot, unsigned int mode);
	void FT_Outline_Transform(const FT_Outline *outline, const void *matrix);
	void FT_Outline_Translate(const FT_Outline *outline, long x, long y);
]]

-- What the libraries are called, in the order they are tried: a machine with the development
-- package has the first name, and one with only the runtime -- which is what a desktop installs --
-- has the versioned one.
local NAMES = { "freetype", "libfreetype.so.6", "libft2.so", "libfreetype.6.dylib", "freetype.dll", "freetype-6.dll", "libfreetype-6.dll" }

-- FT_ENC_TAG('u','n','i','c'): the character map a codepoint is looked up in.
local UNICODE = 0x756E6963

-- What paints a glyph a font draws as a graph of its own, which is what a colour font of the
-- newest kind is: required here rather than above, because what it paints into is a face and an
-- outline, and those are declared in this module.
local paint = require("texter-freetype.paint")

-- FT_LOAD_DEFAULT and FT_LOAD_RENDER: hinted, and drawn, in the one call that asks for a glyph.
local LOAD_DEFAULT = 0
local LOAD_RENDER = 4
-- Light hinting keeps vertical stems on the grid without squeezing horizontal bearings. At small
-- sizes full hinting changes widths and side bearings that HarfBuzz did not use, which is what
-- makes letters inside a short word look unevenly spaced.
local LOAD_TARGET_LIGHT = 1 << 16

-- FT_LOAD_COLOR: a glyph whose picture is a table of its own rather than an outline -- which is what
-- every emoji is: COLR, CBDT, sbix -- is asked for the colours it has, and what a font of those
-- says is four bytes of them a pixel. A font without any is unaffected by this.
local LOAD_COLOR = 0x100000

-- FT_PIXEL_MODE_*: what a glyph comes back as. One bit a pixel is a bitmap font's own strike,
-- coverage is what a drawn outline is, and four bytes of colour are an emoji.
local PIXEL_MODE_MONO = 1
local PIXEL_MODE_GRAY = 2
local PIXEL_MODE_BGRA = 7

-- How many bytes a pixel of each of those is, which is what a row of a bitmap holds.
local PIXEL_BYTES = {
	[PIXEL_MODE_MONO] = 1,
	[PIXEL_MODE_GRAY] = 1,
	[PIXEL_MODE_BGRA] = 4,
}

--- Memory one glyph's ink is copied into, kept rather than made again: a glyph is a few hundred bytes
--- and the caller copies what it is handed before asking for the next. It grows to hold a bigger glyph
--- rather than refusing it: an emoji of a colour font is four bytes a pixel of one.
---@class texter.freetype.Room
---@field bytes number
---@field pixels ffi.array<ffi.uint8_t>

--- One for every face, since a screen opens a dozen of them and draws a glyph at a time: what a glyph
--- is drawn into, and what a strike of another size is scaled into.
local drawn = { bytes = 0 } --[[@as texter.freetype.Room]]
local scaled = { bytes = 0 } --[[@as texter.freetype.Room]]

---@param room texter.freetype.Room
---@param bytes number
---@return ffi.array<ffi.uint8_t>
local function pixelsFor(room, bytes)
	if bytes > room.bytes then
		room.bytes = math.max(bytes, room.bytes * 2, 4096)
		room.pixels = ffi.new("unsigned char[?]", room.bytes)
	end

	return room.pixels
end

local freetype = {}

--- A bitmap a fixed-size strike drew, shrunk or grown to the pixels the caller asked for: one byte
--- per sample, or four for a colour glyph. Bilinear, because an emoji strike is a picture and a
--- nearest copy of one at a fifth of its size is a field of blocks.
---@param bytes number
---@param source ffi.array<ffi.uint8_t>
---@param sourceWidth number
---@param sourceHeight number
---@param width number
---@param height number
---@param into ffi.array<ffi.uint8_t>
local function scalePixels(bytes, source, sourceWidth, sourceHeight, width, height, into)
	for y = 0, height - 1 do
		local sy = (y + 0.5) * sourceHeight / height - 0.5
		local y0 = math.max(0, math.min(sourceHeight - 1, math.floor(sy)))
		local y1 = math.min(sourceHeight - 1, y0 + 1)
		local fy = math.max(0, math.min(1, sy - y0))

		for x = 0, width - 1 do
			local sx = (x + 0.5) * sourceWidth / width - 0.5
			local x0 = math.max(0, math.min(sourceWidth - 1, math.floor(sx)))
			local x1 = math.min(sourceWidth - 1, x0 + 1)
			local fx = math.max(0, math.min(1, sx - x0))
			local at = (y * width + x) * bytes

			for channel = 0, bytes - 1 do
				local top = source[(y0 * sourceWidth + x0) * bytes + channel] * (1 - fx)
					+ source[(y0 * sourceWidth + x1) * bytes + channel] * fx
				local bottom = source[(y1 * sourceWidth + x0) * bytes + channel] * (1 - fx)
					+ source[(y1 * sourceWidth + x1) * bytes + channel] * fx

				into[at + channel] = math.floor(top * (1 - fy) + bottom * fy + 0.5)
			end
		end
	end
end

---@class texter.freetype.Face: texter.Face
---@field path string
---@field index number
---@field handle FT_Face
---@field mapping texter.harfbuzz.Mapping? # The file as it is mapped, where that is what FreeType reads: it has to outlive the face too
---@field data string? # The font's bytes, where it was read from memory rather than from `path`: FreeType reads them where they are, so they have to outlive the face
---@field strikeScale number? # What a fixed-size strike is scaled by to reach the asked pixel height
---@field family string? # What the font calls itself, where it says
---@field style string?
---@field private height number # The pixel height the face is at, which is what it is not asked twice
local Face = {}
Face.__index = Face

---@type ffi.namespace*?
local library = nil
local reason = nil

for _, name in ipairs(NAMES) do
	local ok, loaded = pcall(ffi.load, name)

	if ok then
		---@cast loaded ffi.namespace*
		library, freetype.library = loaded, name
		break
	end
end

--- Whether this machine has the FreeType a face is opened with.
---@return boolean
function freetype.available()
	return library ~= nil
end

--- What is missing, where nothing is.
---@return string?
function freetype.why()
	if library ~= nil then
		return nil
	end

	return reason or "No FreeType on this machine: it is what reads font files and draws their glyphs"
end

--- FreeType itself, made when the first face is opened and kept: it is the machine's own state, and
--- a program that draws text draws it until it ends.
local function instance()
	if freetype.handle == nil then
		local api = assert(library, freetype.why())
		local made = ffi.new("FT_Library[1]")
		local failure = api.FT_Init_FreeType(made)

		if failure ~= 0 then
			reason = "FreeType could not be started (error " .. failure .. ")"
			error(reason)
		end

		freetype.handle = made[0]
	end

	return freetype.handle
end

--- How much of a pixel height is one unit of the font.
---
--- A pixel height in a screen is how many pixels a *line* of text takes, and what FreeType is given
--- is the size of the em: they are two numbers the font itself relates, and a reader that took one
--- for the other would draw a screen of text a third larger than it was asked for.
---@param handle FT_Face
---@param pixelHeight number
local function scaleFor(handle, pixelHeight)
	local line = handle.ascender - handle.descender

	return line > 0 ? pixelHeight / line : pixelHeight / (handle.units_per_EM ~= 0 ? handle.units_per_EM : 1000)
end

--- The em a pixel height comes to, in sixty-fourths of a pixel.
---@param handle FT_Face
---@param pixelHeight number
function freetype.em(handle, pixelHeight)
	return scaleFor(handle, pixelHeight) * handle.units_per_EM
end

--- A face from a handle FreeType has already made: the names it calls itself, the character map a
--- codepoint is looked up in.
---@param handle FT_Face
---@param path string
---@param index number?
---@param data string?
local function fromHandle(handle, path, index, data)
	local face = setmetatable({
		path = path,
		index = index or 0,
		handle = handle,
		data = data,
		height = 0,
	}, Face)

	local names = handle

	if names.family_name ~= nil then
		face.family = ffi.string(names.family_name)
	end

	if names.style_name ~= nil then
		face.style = ffi.string(names.style_name)
	end

	-- A font states its glyphs in more than one character map, and which of them is asked for
	-- decides whether a codepoint is the glyph it looks like: the Unicode one is what it means.
	local api = assert(library, freetype.why())

	api.FT_Select_Charmap(handle, UNICODE)

	return face
end

---@param path string
---@param index number?
---@return texter.freetype.Face? face
---@return string? err
function freetype.open(path, index)
	if library == nil then
		return nil, freetype.why()
	end

	local api = assert(library, freetype.why())
	local handle = ffi.new("FT_Face[1]")
	local failure = api.FT_New_Face(instance(), path, index or 0, handle)

	if failure ~= 0 or handle[0] == nil then
		return nil, string.format("%s is not a font FreeType can read (error %d)", path, failure)
	end

	return fromHandle(handle[0], path, index)
end

--- A face from a font file that is mapped already, which FreeType reads where it is rather than mapping
--- the file once more for each weight a screen draws in.
---@param mapping texter.harfbuzz.Mapping
---@param path string
---@param index number?
---@return texter.freetype.Face? face # Nothing where FreeType wants to open the file itself
function freetype.openMapping(mapping, path, index)
	local api = library
	if api == nil then return nil end

	local handle = ffi.new("FT_Face[1]")
	local failure = api.FT_New_Memory_Face(instance(), mapping.data, mapping.length, index or 0, handle)

	if failure ~= 0 or handle[0] == nil then return nil end

	local face = fromHandle(handle[0], path, index)
	face.mapping = mapping

	return face
end

--- A face from the bytes of a font rather than from a file: FreeType reads them for as long as
--- the face lives, so the string is kept on the face. A Lua string is never moved.
---@param content string
---@param index number?
---@return texter.freetype.Face? face
---@return string? err
function freetype.openBytes(content, index)
	if library == nil then
		return nil, freetype.why()
	end

	local api = assert(library, freetype.why())
	local handle = ffi.new("FT_Face[1]")
	local failure = api.FT_New_Memory_Face(instance(), ffi.cast("const unsigned char *", content), #content, index or 0, handle)

	if failure ~= 0 or handle[0] == nil then
		return nil, string.format("the embedded font is not a font FreeType can read (error %d)", failure)
	end

	return fromHandle(handle[0], "<memory>", index, content)
end

--- Puts the face at the em a pixel height comes to, in sixty-fourths of a pixel: a size rounded to
--- whole pixels is a line of text a pixel shorter than the one that was asked for.
---
--- A size the face is already at is not set again, and that is not a micro-optimisation: setting a
--- size is what throws away everything FreeType has drawn and scaled for the last one, so a glyph
--- loaded after a size that did not change is a glyph drawn from its outlines again -- about three
--- times the work of loading one at a size that stayed put, which is what a screen packing a line
--- of text a glyph at a time pays for every glyph on it.
---@param self texter.freetype.Face
---@param pixelHeight number
function Face:size(pixelHeight)
	local handle = self.handle
	local api = assert(library, freetype.why())
	local fixed = tonumber(handle.num_fixed_sizes) > 0
		and (tonumber(handle.face_flags) & 1) == 0

	if fixed then
		if self.height ~= pixelHeight then
			local sizes = ffi.cast("FT_Bitmap_Size *", handle.available_sizes)
			local best, bestDistance = 0, nil

			for index = 0, tonumber(handle.num_fixed_sizes) - 1 do
				local ppem = tonumber(sizes[index].y_ppem) / 64
				local distance = math.abs(ppem - pixelHeight)

				if bestDistance == nil or distance < bestDistance then
					best, bestDistance = index, distance
				end
			end

			api.FT_Select_Size(handle, best)

			local ppem = tonumber(sizes[best].y_ppem) / 64
			self.strikeScale = ppem > 0 ? pixelHeight / ppem : 1
			self.height = pixelHeight
		end

		return self.strikeScale
	end

	self.strikeScale = nil
	local em = freetype.em(handle, pixelHeight)

	if self.height ~= pixelHeight then
		api.FT_Set_Char_Size(handle, 0, math.floor(em * 64 + 0.5), 72, 72)

		self.height = pixelHeight
	end

	return em
end

--- The glyph a codepoint is in this font, or nought where it is not one of its own.
---@param codepoint number
---@param pixelHeight number?
---@return number
function Face:glyphFor(codepoint, pixelHeight)
	if pixelHeight ~= nil then
		self:size(pixelHeight)
	end

	return library.FT_Get_Char_Index(self.handle, codepoint)
end

--- Whether the font draws this character at all.
---@param codepoint number
---@return boolean
function Face:hasGlyph(codepoint)
	return library.FT_Get_Char_Index(self.handle, codepoint) ~= 0
end

--- How large the em is for a line this tall, in pixels: what says how large the letters are, which
--- is what a caller matches two fonts by.
---@param pixelHeight number
---@return number
function Face:em(pixelHeight)
	return freetype.em(self.handle, pixelHeight)
end

--- How tall a line of this font is at a size, in pixels: what it reaches above the baseline, what
--- it goes below it, and the gap it asks for between two lines of itself.
---@param pixelHeight number
---@return number ascent
---@return number descent
---@return number lineGap
function Face:metrics(pixelHeight)
	local handle = self.handle
	local scale = scaleFor(handle, pixelHeight)
	local ascent = handle.ascender * scale
	local descent = handle.descender * scale
	local gap = handle.height * scale - (ascent - descent)

	return ascent, descent, gap > 0 ? gap : 0
end

--- How far the pen moves for a character, in pixels at this size.
---@param codepoint number
---@param pixelHeight number
---@return number
function Face:advance(codepoint, pixelHeight)
	local glyph = self:glyphFor(codepoint, pixelHeight)

	assert(library, freetype.why()).FT_Load_Glyph(self.handle, glyph, LOAD_DEFAULT + LOAD_TARGET_LIGHT)

	local advance = tonumber(self.handle.glyph.advance.x) / 64

	if self.strikeScale ~= nil and self.strikeScale ~= 1 then
		advance = advance * self.strikeScale
	end

	return advance
end

--- A glyph with nothing to draw: what a space, a mark a shaper places by an offset, and a glyph a
--- font has no picture of all answer with. It is one value rather than one a call, because what it
--- says is the same every time and a line of text is mostly spaces.
local NOTHING = { width = 0, height = 0, left = 0, top = 0 }

--- What a glyph's own bitmap is worth, written into a buffer of the caller's: one kind of pixel
--- after another, with no padding between the rows, which is what an atlas packs.
---
--- One byte of coverage a pixel is what a drawn glyph is and is copied as it is. One bit a pixel --
--- which is what a bitmap font's strike is, and what a reader scales rather than draws -- is read
--- out as nought or two hundred and fifty-five. Four bytes a pixel are a colour glyph: an emoji, as
--- the colours it is made of rather than as a shape, in the order FreeType hands them over -- blue,
--- green, red and alpha, each of them multiplied by the alpha, so that what is drawn over what is
--- under it needs no dividing.
---@param mode number
---@param buffer ffi.ptr<ffi.uint8_t> # The bitmap's bytes, as the platform handed them over
---@param pitch number # How far one row of them is, which is not the width for anything padded
---@param width number
---@param height number
---@param into ffi.array<ffi.uint8_t> # Where it is written
---@return boolean colour # Whether four bytes a pixel were written rather than one
function freetype.pixels(mode, buffer, pitch, width, height, into)
	if mode == PIXEL_MODE_BGRA then
		if pitch == width * 4 then
			ffi.copy(into, buffer, width * height * 4)
		else
			for row = 0, height - 1 do
				ffi.copy(into + row * width * 4, buffer + row * pitch, width * 4)
			end
		end

		return true
	end

	if mode == PIXEL_MODE_MONO then
		for row = 0, height - 1 do
			local bits = ffi.cast("unsigned char *", buffer) + row * pitch
			local out = row * width

			for column = 0, width - 1 do
				-- A bit a pixel, most significant first, which is how a monochrome bitmap is read.
				local byte = bits[math.floor(column / 8)]
				local set = math.floor(byte / 2 ^ (7 - column % 8)) % 2

				into[out + column] = set == 1 ? 255 : 0
			end
		end

		return false
	end

	if pitch == width then
		ffi.copy(into, buffer, width * height)
	else
		for row = 0, height - 1 do
			ffi.copy(into + row * width, buffer + row * pitch, width)
		end
	end

	return false
end

--- The ink of a glyph, copied into the buffer this face keeps: what a caller draws or packs.
---
--- What comes back is the shape of it -- `width`, `height`, and where it sits against the pen and
--- the baseline -- and a glyph with no ink, which is a space or a mark a shaper places with an
--- offset, answers with nothing rather than with an error. What a colour glyph answers with is
--- `colour`: four bytes a pixel rather than one, which is what an emoji is.
---@param glyph number
---@param pixelHeight number
---@return texter.Ink
function Face:inkOf(glyph, pixelHeight)
	self:size(pixelHeight)

	-- A glyph a font draws as a *graph* of its own -- the layers, gradients, shapes and composites
	-- of a COLR version 1 table, which is what a desktop's emoji font is -- is the graph: what its
	-- outline is is a shape the font keeps for a reader that cannot paint, and what a reader that
	-- can hands back is the picture. Nothing FreeType draws by itself is the picture, so what paints
	-- one is `texter-freetype.paint`.
	local api = assert(library, freetype.why())

	if paint.has(api, self.handle, glyph) then
		local painted = self:paintOf(glyph, pixelHeight)

		if painted.width > 0 then
			return painted
		end
	end

	-- One call for the whole of the rest: the glyph is asked for the colours it has, which a font
	-- that has none ignores, and drawn, which a glyph with a picture of its own does not need.
	if api.FT_Load_Glyph(self.handle, glyph,
		LOAD_DEFAULT + LOAD_RENDER + LOAD_COLOR + LOAD_TARGET_LIGHT) ~= 0 then
		return NOTHING
	end

	local slot = self.handle.glyph
	local bitmap = slot.bitmap
	local mode = bitmap.pixel_mode
	local width, height = tonumber(bitmap.width), tonumber(bitmap.rows)
	local bytes = PIXEL_BYTES[mode]

	if bytes == nil or width == 0 or height == 0 then
		return NOTHING
	end

	local pixels = pixelsFor(drawn, width * height * bytes)
	local colour = freetype.pixels(mode, bitmap.buffer, tonumber(bitmap.pitch), width, height, pixels)
	local left = tonumber(slot.bitmap_left)
	local top = -tonumber(slot.bitmap_top)

	-- A bitmap-only face has no size of its own to set: the closest strike was selected, and what
	-- it drew is scaled to the size the screen asked for. The offsets move with the picture.
	if self.strikeScale ~= nil and self.strikeScale ~= 1 then
		local scaledWidth = math.max(1, math.floor(width * self.strikeScale + 0.5))
		local scaledHeight = math.max(1, math.floor(height * self.strikeScale + 0.5))
		local into = pixelsFor(scaled, scaledWidth * scaledHeight * bytes)

		scalePixels(bytes, pixels, width, height, scaledWidth, scaledHeight, into)

		width, height = scaledWidth, scaledHeight
		left = math.floor(left * self.strikeScale + 0.5)
		top = math.floor(top * self.strikeScale + 0.5)
		pixels = into
	end

	-- Where the ink sits: FreeType says how far the top of the bitmap is above the baseline, and
	-- what a caller wants is how far down the screen it is.
	return {
		width = width,
		height = height,
		left = left,
		top = top,
		pixels = pixels,
		colour = colour or nil,
	}
end

--- The picture of a glyph a font draws as a graph of its own, painted into the memory every
--- glyph is: what a colour glyph of the newest kind is, and what FreeType hands over unpainted.
---@param glyph number
---@param pixelHeight number
---@return texter.Ink
function Face:paintOf(glyph, pixelHeight)
	local api = assert(library, freetype.why())
	local left, top, width, height = paint.boxOf(api, self.handle, glyph, pixelHeight)

	if width <= 0 or height <= 0 then
		return NOTHING
	end

	local pixels = pixelsFor(drawn, width * height * 4)

	if not paint.into(api, self.handle, glyph, pixels, left, top, width, height) then
		return NOTHING
	end

	-- Where the ink sits is where the graph was painted from rather than where the empty outline of
	-- the glyph is: what a caller is handed is the picture, and the picture knows its own corner.
	return {
		width = width,
		height = height,
		left = left,
		top = -top,
		pixels = pixels,
		colour = true,
	}
end

--- The ink of a character, which is the glyph it comes to.
---@param codepoint number
---@param pixelHeight number
---@return texter.Ink
function Face:ink(codepoint, pixelHeight)
	return self:inkOf(self:glyphFor(codepoint, pixelHeight), pixelHeight)
end

--- What was handed out is memory the next glyph of any face is written into: a caller
--- that keeps ink keeps it by copying it, and one that draws it does so before asking for more.
---@param _ink texter.Ink
function Face:freeInk(_ink)
end

--- What a table of bytes is worth, read out of the font itself: a kern table, a name record,
--- whatever a caller knows the tag of. FreeType answers with the bytes and how many of them there
--- are, which is `FT_Load_Sfnt_Table`.
---@param tag string
---@return string? content
function Face:table(tag)
	assert(#tag == 4, "A sfnt tag is four bytes")

	local length = ffi.new("unsigned long[1]")
	local api = assert(library, freetype.why())

	if api.FT_Load_Sfnt_Table(self.handle, tonumber(ffi.cast("uint32_t", ffi.new("char[4]", tag:reverse()))), 0, nil, length) ~= 0 then
		return nil
	end

	local buffer = ffi.new("unsigned char[?]", tonumber(length[0]))

	if api.FT_Load_Sfnt_Table(self.handle, tonumber(ffi.cast("uint32_t", ffi.new("char[4]", tag:reverse()))), 0, buffer,
			length) ~= 0 then
		return nil
	end

	return ffi.string(buffer, tonumber(length[0]))
end

return freetype
