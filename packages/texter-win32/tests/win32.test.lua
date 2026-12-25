-- What windows' own Uniscribe and GDI answer with.
--
-- These run on windows and nowhere else: the module loads the platform's own libraries, so a
-- machine without them skips rather than fails.
local test = require("lde-test")
local ffi = require("ffi")

local ok, win32 = pcall(require, "texter-win32")

---@cast win32 texter.win32

local FONTS = {
	"C:/Windows/Fonts/arial.ttf",
	"C:/Windows/Fonts/segoeui.ttf",
	"C:/Windows/Fonts/tahoma.ttf",
	"C:/Windows/Fonts/calibri.ttf",
}

---@return string? path
local function aFont()
	for _, path in ipairs(FONTS) do
		local file = io.open(path, "rb")

		if file then
			file:close()

			return path
		end
	end
end

local fontPath = aFont()

--- A font of this machine that draws Arabic, which not every font of it does.
local function anArabicFace()
	if not ok then
		return nil
	end

	for _, path in ipairs(FONTS) do
		local made, face = pcall(win32.face, path, 0)

		if made and face then
			---@cast face texter.win32.Face

			if face:hasGlyph(0x645) and face:hasGlyph(0x62D) then
				return face
			end
		end
	end
end

local arabicFace = anArabicFace()

test.skipIf(not ok)("loads the platform's own libraries", function()
	test.truthy(win32.available(), "windows has Uniscribe and GDI wherever it has text")
	test.equal(win32.why(), nil)
end)

test.skipIf(not ok)("leaves the COM names to the rest of the process", function()
	-- A name declared twice in a process is the first one's, whoever declares it: what this module
	-- declares for DirectWrite -- a GUID, and the factory that takes one -- is named for itself, so
	-- that an audio library's `IID` and its `CoCreateInstance` are its own. What is declared here is
	-- what that library declares, after this module has been loaded.
	test.equal(pcall(ffi.typeof, "IID"), false, "texter declares no IID of its own")

	pcall(ffi.cdef, [[
		typedef struct { uint32_t Data1; uint16_t Data2; uint16_t Data3; uint8_t Data4[8]; } TEST_GUID;
		typedef TEST_GUID TEST_IID;
		int32_t CoCreateInstance(const TEST_GUID *clsid, void *outer, uint32_t context,
			const TEST_IID *iid, void **out);
	]])

	local ole32 = ffi.load("ole32")
	local guid = ffi.new("TEST_GUID")
	local out = ffi.new("void *[1]")

	-- Called rather than trusted by name: a declaration the process already had refuses the call
	-- before it reaches COM, which is what happened when this module took `IID` for itself.
	local called, err = pcall(function()
		return ole32.CoCreateInstance(guid, nil, 1, guid, out)
	end)

	test.truthy(called, tostring(err))
end)

test.skipIf(not ok or fontPath == nil)("reads a font file, and says what it is called", function()
	local face = assert(win32.face(assert(fontPath), 0))

	test.truthy(face.family ~= nil, "the family is read out of the file: " .. tostring(face.family))
	test.truthy(face:hasGlyph(0x41), "and it draws the letters it draws")

	local ascent, descent = face:metrics(24)

	test.truthy(math.abs(ascent - descent - 24) < 1.5,
		string.format("a line of it is twenty-four pixels, and it says %.2f", ascent - descent))
end)

--- How much ink one row of a glyph has, which is what says which way up it came out.
---@param ink texter.Ink
---@param row number
---@return number
local function rowInk(ink, row)
	local sum = 0

	for column = 0, ink.width - 1 do
		sum += assert(ink.pixels)[row * ink.width + column]
	end

	return sum
end

test.skipIf(not ok or fontPath == nil)("gives the ink of a glyph, and none for a space", function()
	local face = assert(win32.face(assert(fontPath), 0))
	local ink = face:ink(0x41, 24)

	test.greater(ink.width, 0, "a letter has ink")
	test.greater(ink.height, 0)
	test.truthy(ink.top <= 0, "which sits on the baseline")

	local space = face:ink(0x20, 24)

	test.equal(space.width, 0, "and a space has none")
end)

--- The ink of a glyph copied into plain values, because what a caller is handed is the face's own
--- buffer: the next glyph asked of the face is written over it, and a test that compares two inks
--- has to take the first one away before it asks for the second.
---
--- `mass` is where the glyph's coverage balances, as a distance from the pen -- the box's `left`
--- and the middle of each pixel of it -- which is what says whether the pen moved; `isCoarse` is
--- whether every pixel is a multiple of four, which is a ramp of the sixty-four steps GDI's
--- grayscale is spread over.
---@param ink texter.Ink
---@return table
local function snap(ink)
	local count = ink.width * ink.height
	local pixels = assert(ink.pixels)
	local mass, weight = 0.0, 0
	local isCoarse = true

	for row = 0, ink.height - 1 do
		for column = 0, ink.width - 1 do
			local value = pixels[row * ink.width + column]

			mass += (ink.left + column + 0.5) * value
			weight += value

			if value % 4 ~= 0 then
				isCoarse = false
			end
		end
	end

	return {
		width = ink.width,
		height = ink.height,
		left = ink.left,
		top = ink.top,
		isCoarse = isCoarse,
		mass = weight > 0 ? mass / weight : 0.0,
		pixels = count > 0 ? ffi.string(pixels, count) : "",
	}
end

test.skipIf(not ok or fontPath == nil or not win32.subpixel)("draws a glyph through DirectWrite rather than GDI",
	function()
		-- GDI draws a glyph from a bitmap hinted to the pixel grid and answers in sixty-five steps of
		-- coverage, which is the worst text windows makes; DirectWrite draws it from the outline in
		-- eight bits of coverage a pixel, which is what the rest of windows draws its text with. What
		-- says which of the two drew a glyph is its coverage, and that it is not the same picture.
		local face = assert(win32.face(assert(fontPath), 0))
		local glyph = face:glyphFor(0x41)
		local ink = snap(win32.ink(face, glyph, 24, { offset = 0 }))
		local hinted = snap(face:hinted(glyph))

		test.equal(win32.provider.subpixel, true, "the provider says it draws at a fraction of a pixel")
		test.greater(ink.width, 0, "the letter has ink")
		test.falsy(ink.isCoarse, "and its coverage is not a ramp of fours")
		test.truthy(ink.pixels ~= hinted.pixels, "and it is not the picture GDI draws of the same glyph")
	end)

test.skipIf(not ok or fontPath == nil or not win32.subpixel)(
	"draws a glyph half a pixel along when the pen is half a pixel along",
	function()
		-- A line placed with the font's own advances leaves glyphs between pixels, and a glyph drawn
		-- at half a pixel is a different picture of the outline, not the picture of a whole pixel
		-- moved half of one: the stem covers the two pixels it sits between in unequal amounts.
		local face = assert(win32.face(assert(fontPath), 0))
		local glyph = face:glyphFor(0x41)
		local whole = snap(win32.ink(face, glyph, 24, { offset = 0 }))
		local half = snap(win32.ink(face, glyph, 24, { offset = 0.5 }))

		test.greater(half.width, 0, "the glyph at half a pixel has ink")
		test.truthy(half.pixels ~= whole.pixels or half.width ~= whole.width or half.left ~= whole.left,
			"and it is not the coverage of the glyph at a whole pixel")

		local moved = half.mass - whole.mass

		test.truthy(math.abs(moved - 0.5) <= 0.25,
			string.format("its ink weighs %.2f of a pixel further right", moved))
	end)

test.skipIf(not ok or fontPath == nil or not win32.subpixel)("draws a font read from its bytes with DirectWrite too",
	function()
		-- What an app brings with it is bytes and not a file, and DirectWrite is asked for those
		-- through the font windows registered from them: the ink is the same rasteriser's.
		local file = assert(io.open(assert(fontPath), "rb"))
		local content = file:read("*a")

		file:close()

		local face = assert(win32.faceBytes(content, 0))
		local glyph = face:glyphFor(0x41)
		local ink = snap(win32.ink(face, glyph, 24, { offset = 0 }))
		local hinted = snap(face:hinted(glyph))

		test.greater(ink.width, 0, "the embedded font has ink")
		test.falsy(ink.isCoarse, "and its coverage is not a ramp of fours")
		test.truthy(ink.pixels ~= hinted.pixels, "and DirectWrite rather than GDI drew it")
	end)

test.skipIf(not ok or fontPath == nil)("shapes a line into the glyphs it is drawn from", function()
	local face = assert(win32.face(assert(fontPath), 0))
	local line = win32.shape(face, "Hello, world", 24)

	test.equal(#line.glyphs, 12, "one glyph a character, where nothing joined")
	test.falsy(line.rtl, "set left to right")

	local pen = 0.0

	for index, glyph in ipairs(line.glyphs) do
		test.truthy(glyph.cluster >= 0 and glyph.cluster < #line.text,
			string.format("glyph %d came from a byte of the line: %d", index, glyph.cluster))

		pen += glyph.advance

		_ = index
	end

	test.truthy(math.abs(line.width - pen) < 1.5, "and the line is as wide as its glyphs put together")
end)

test.skipIf(not ok)("counts a glyph from its letter, also where a letter is several glyphs or shares one", function()
	-- Arabic and hebrew with marks, a latin letter with one, and a line of both directions.
	local lines = { "\u{645}\u{631}\u{62D}\u{628}\u{627}", "\u{628}\u{64E}\u{62A}\u{64F}\u{644}\u{627}", "\u{5D1}\u{5BC}\u{5D0}", "e\u{301}a", "ab \u{628}\u{62A} cd" }

	for _, path in ipairs(FONTS) do
		local made, face = pcall(win32.face, path, 0)

		for _, text in ipairs(made and face and lines or {}) do
			---@cast face texter.win32.Face
			local line = win32.shape(face, text, 24)
			local isSeen = {}

			for index, glyph in ipairs(line.glyphs) do
				local byte = text:byte(glyph.cluster + 1)
				local where = string.format("%s, glyph %d of %q: %d", path, index, text, glyph.cluster)
				test.truthy(byte ~= nil and (byte < 0x80 or byte >= 0xC0), where .. " is where a character starts")
				isSeen[glyph.cluster] = true
			end
			test.truthy(isSeen[0], "the first letter is drawn")
			if line.rtl then test.equal(line.glyphs[#line.glyphs].cluster, 0, "from the right end of the line: " .. path) end
		end
	end
end)

test.skipIf(not ok or fontPath == nil)("shapes a line at the size it is asked for, after another size", function()
	-- One face is one file at every size it is read at, which is what a screen of a heading and a
	-- paragraph is drawn from: what Uniscribe keeps of a font is kept per font, and a cache kept
	-- across a font change answers the second size with the advances of the first -- which draws
	-- every line after the first at the spacing of the one before it.
	local shared = assert(win32.face(assert(fontPath), 0))
	local alone = assert(win32.face(assert(fontPath), 0))

	win32.shape(shared, "Handgloves", 16)

	local after = win32.shape(shared, "Handgloves", 48)
	local expected = win32.shape(alone, "Handgloves", 48)

	test.equal(#after.glyphs, #expected.glyphs, "a line is the same glyphs whatever was shaped before it")
	test.equal(after.width, expected.width,
		string.format("and is %.0f wide at forty-eight, as it is in a face of its own", expected.width))

	for index, glyph in ipairs(after.glyphs) do
		test.equal(glyph.advance, expected.glyphs[index].advance,
			string.format("glyph %d moves the pen as far as it does in a face of its own", index))
	end

	local small = win32.shape(shared, "Handgloves", 16)

	test.greater(after.width, small.width * 2, "and a size three times another is more than twice as wide")
end)

test.skipIf(not ok or fontPath == nil)("spaces a small line the way the font does, not to whole pixels", function()
	-- GDI hints a font to the pixel grid, and what a line was placed with at a small size was each
	-- advance rounded to whole pixels, nearly always up: Arial's "Minimalissimo" came to 81 pixels at
	-- fifteen where the font says 75, a glyph at a time, which is letters standing apart. The same line
	-- at a size where that rounding is nothing, scaled to the character height the small one was made
	-- at, is how wide the font says it is.
	local small = assert(win32.face(assert(fontPath), 0))
	local large = assert(win32.face(assert(fontPath), 0))

	for _, word in ipairs({ "Fugazi", "songs", "Minimalissimo", "illicit" }) do
		local line = win32.shape(small, word, 15)
		local expected = win32.shape(large, word, 1500).width * small.designScale / large.designScale

		test.truthy(math.abs(line.width - expected) < 0.25,
			string.format("%s is %.2f wide at fifteen pixels, and the font says %.2f", word, line.width, expected))
	end
end)

test.skipIf(not ok or fontPath == nil)("puts a caret where a byte of the line is", function()
	local face = assert(win32.face(assert(fontPath), 0))
	local line = win32.shape(face, "Hello", 24)

	test.equal(win32.penOf(line, 0), 0, "the caret before the first byte is at the start")
	test.equal(win32.penOf(line, #line.text + 1), line.width, "and one past the last is at the end")
	test.equal(win32.byteAt(line, 0), 0, "a point at the start is the first byte")
end)

test.skipIf(not ok or fontPath == nil)("reads the same face from its bytes", function()
	local file = assert(io.open(assert(fontPath), "rb"))
	local content = file:read("*a")

	file:close()

	local face = assert(win32.faceBytes(content, 0))

	test.truthy(face:hasGlyph(0x41), "a face from bytes draws the letters a file does")
	test.greater(face:advance(0x41, 18), 0, "and moves the pen for one")
	test.greater(win32.shape(face, "A", 18).width, 0, "and shapes a line from the same bytes")
	test.greater(assert(win32.provider.openBytes(content, 0)):ink(0x41, 18).width, 0,
		"and the provider wonderland asks is handed them too")
end)

test.skipIf(not ok or fontPath == nil)("answers what wonderland asks a reader of fonts", function()
	local face = assert(win32.provider.open(assert(fontPath), 0))

	test.truthy(face:hasGlyph(0x41), "whether a face draws a character")
	test.truthy(select(1, face:metrics(18)) > 0, "how tall its lines are")
	test.greater(face:advance(0x41, 18), 0, "how far the pen moves")
	test.greater(face:ink(0x41, 18).width, 0, "and what its ink is")
	face:freeInk(face:ink(0x41, 18))
end)

--- The emoji fonts a machine of this platform is likely to have: what the tests of an emoji are
--- about, and nothing this library brings. A machine without one skips rather than fails.
local EMOJI = {
	"C:/Windows/Fonts/seguiemj.ttf",
	"C:/Windows/Fonts/segoeui.ttf",
	"C:/Windows/Fonts/arial.ttf",
}

local function anEmojiFace()
	if not ok then
		return nil
	end

	for _, path in ipairs(EMOJI) do
		local file = io.open(path, "rb")

		if file then
			file:close()

			local made, face = pcall(win32.face, path, 0)

			if made and face then
				---@cast face texter.win32.Face

				if face:hasGlyph(0x1F600) and face:hasGlyph(0x1F680) then
					return face
				end
			end
		end
	end
end

local emojiFace = anEmojiFace()

--- Where each character of a string starts, which is what a cluster of a glyph is checked against.
---@param text string
---@return table<number, boolean>
local function starts(text)
	local characters = require("texter-common").utf8.characters(text)
	local at = {}

	for index = 0, characters.count - 1 do
		at[characters.offsets[index] - 1] = true
	end

	return at
end

test.skipIf(not ok or fontPath == nil)("counts a cluster in bytes of the line, not in characters", function()
	local face = assert(win32.face(assert(fontPath), 0))
	local line = win32.shape(face, "café!", 24)

	test.equal(#line.glyphs, 5, "one glyph a character, where nothing joined")
	test.equal(line.glyphs[5].cluster, 5, "and the last of them came from the sixth byte of the line")

	local money = win32.shape(face, "a€b", 24)

	test.equal(#money.glyphs, 3, "a character of three bytes is still one glyph")
	test.equal(money.glyphs[3].cluster, 4, "and the letter after it came from the fifth byte")
end)

test.skipIf(arabicFace == nil)("shapes Arabic in the order it is drawn in", function()
	local line = win32.shape(assert(arabicFace), "مرحبا", 32)

	test.truthy(line.rtl, "a word of Arabic is set right to left")
	test.equal(#line.runs, 1, "and is one run of one direction")
	test.greater(#line.glyphs, 4, "with a glyph for each of its letters")

	-- What comes out of a shaper is the glyphs in the order a screen draws them, from the left, so
	-- the glyph of the last letter is the first one drawn and the bytes go down the line rather
	-- than up it.
	local previous = math.huge

	for index, glyph in ipairs(line.glyphs) do
		test.truthy(glyph.cluster <= previous,
			string.format("glyph %d came from byte %d, after byte %d", index, glyph.cluster, previous))
		previous = glyph.cluster
	end

	test.equal(line.glyphs[#line.glyphs].cluster, 0, "and the last glyph drawn is the first letter")

	local pen = 0.0

	for _, glyph in ipairs(line.glyphs) do
		pen += glyph.advance
	end

	test.truthy(math.abs(line.width - pen) < 1.5, "and the line is as wide as its glyphs put together")
end)

test.skipIf(arabicFace == nil)("arranges a line of two directions, which is what the bidi algorithm is for",
	function()
		local line = win32.shape(assert(arabicFace), "abc مرحبا def", 32)

		test.greater(#line.runs, 1, "a line of two directions is more than one run")

		local backwards = 0

		for _, run in ipairs(line.runs) do
			test.truthy(run.last >= run.first, "every run is a stretch of the line")

			if run.rtl then
				backwards += 1
			end
		end

		test.greater(backwards, 0, "and one of them is set the other way")
		test.greater(#line.glyphs, 4, "and the line has glyphs to draw")
		test.greater(line.width, 0, "and a width")
	end)

test.skipIf(emojiFace == nil)("draws an emoji, which is a character outside the basic plane", function()
	local face = assert(emojiFace) ---@cast face texter.win32.Face

	test.truthy(face:hasGlyph(0x1F600),
		"it says it draws a grinning face, which is a character of two UTF-16 units")

	local line = win32.shape(face, "😀", 24)

	test.equal(#line.glyphs, 1, "and one of it is one glyph")
	test.greater(line.glyphs[1].glyph, 0, "which is a glyph of the font rather than the one for nothing")
	test.equal(line.glyphs[1].cluster, 0, "and it came from the first byte of the line")
	test.greater(line.width, 0, "and it takes room on it")
end)

test.skipIf(emojiFace == nil)("counts an emoji in bytes of the line, which is four of them", function()
	local face = assert(emojiFace) ---@cast face texter.win32.Face
	local line = win32.shape(face, "😀😀", 24)
	local at = starts("😀😀")

	test.greater(#line.glyphs, 1, "two emoji are more than one glyph")

	for index, glyph in ipairs(line.glyphs) do
		test.truthy(at[glyph.cluster],
			string.format("glyph %d came from a character of the line: byte %d", index, glyph.cluster))
	end

	local pen = 0.0

	for _, glyph in ipairs(line.glyphs) do
		pen += glyph.advance
	end

	test.truthy(math.abs(line.width - pen) < 1.5, "and the line is as wide as its glyphs put together")
end)

test.skipIf(emojiFace == nil)("puts a caret between two emoji rather than inside one", function()
	local face = assert(emojiFace) ---@cast face texter.win32.Face
	local line = win32.shape(face, "😀😀", 24)
	local first = win32.penOf(line, 0)
	local second = win32.penOf(line, 4)
	local last = win32.penOf(line, #line.text + 1)

	-- A caret is placed at a byte, and what a person clicks are characters: a caret inside an emoji
	-- -- which is what counting one in anything but bytes comes to -- is a caret halfway through a
	-- character that has no halfway.
	test.equal(first, 0, "the caret before the first emoji is at the start of the line")
	test.greater(second, first, "and the one after it is where the second emoji starts")
	test.greater(last, second, "and the end of the line is past both")
	test.equal(win32.byteAt(line, second), 4, "and a click there is the byte that emoji starts at")
	test.equal(win32.byteAt(line, first), 0, "and one at the start is the first byte")
end)

test.skipIf(emojiFace == nil)("shapes a sequence of emoji joined by a zero width joiner", function()
	local face = assert(emojiFace) ---@cast face texter.win32.Face
	local text = "👩‍🚀"
	local line = win32.shape(face, text, 24)
	local at = starts(text)

	test.greater(#line.glyphs, 0, "an astronaut is one emoji or the three characters it is written as")
	test.equal(line.glyphs[1].cluster, 0, "and what is drawn first comes from the first character")

	for index, glyph in ipairs(line.glyphs) do
		test.truthy(at[glyph.cluster],
			string.format("glyph %d came from a character of the sequence: byte %d", index, glyph.cluster))
	end

	test.equal(win32.penOf(line, #text + 1), line.width, "and the end of it is the end of the line")
end)

test.skipIf(not win32 or fontPath == nil)("draws a glyph the right way up", function()
	local face = assert(win32.face(assert(fontPath), 0))

	-- An L is a stem with a bar along the bottom: a bitmap that came out upside down has its weight
	-- at the other end of it, which is what this is written against.
	local ink = face:ink(0x4C, 24)

	test.greater(ink.height, 4, "it has rows to look at")
	test.greater(rowInk(ink, ink.height - 1), rowInk(ink, 0),
		"and the bottom of an L has more ink in it than the top")
end)

test.skipIf(not ok or fontPath == nil)("says how large the em of a line is", function()
	local face = assert(win32.face(assert(fontPath), 0))
	local small, large = face:em(20), face:em(40)

	test.greater(small, 0, "an em has a size")
	test.greater(large, small, "and a taller line has a larger one")
end)
