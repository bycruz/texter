-- A desktop or a phone has FreeType, HarfBuzz and FriBidi already, so nothing is built for one. A
-- browser has none of the three, and a web app carries them.
local build = require("lde-build")

if not build.target:find("^wasm32") then
	return
end

-- Part of the names of the cached objects: bump it when the flags below change.
local RECIPE = 1

local FREETYPE = "526ec5c47b9ebccc4754c85ac0c0cdf7c85a5e9b" -- 2.14.1
local HARFBUZZ = "a790c38b782f9d8e6f0299d2837229e5726fc669" -- 12.1.0
local FRIBIDI = "1.0.16"

local cache = build.cacheDir

---@param url string
---@param directory string # What the archive unpacks to, which says that it is there already
---@param command string? # Unpacks what lde cannot
local function fetch(url, directory, command)
	if build:exists(cache .. "/" .. directory) then
		return
	end

	local archive = cache .. "/" .. directory .. (command and ".tar.xz" or ".tar.gz")
	build:write(archive, build:fetch(url))

	if command then
		build:sh(string.format(command, archive, cache))
	else
		build:extract(archive, cache)
	end

	build:delete(archive)
end

--- Compiles the sources and leaves a library named after them beside the Lua modules.
---@param name string
---@param directory string
---@param sources string[]
---@param flags string[]
local function compile(name, directory, sources, flags)
	local link = { "-shared", "-o", name .. ".so" }

	for _, source in ipairs(sources) do
		local object = string.format("%s/%s-%d-%s.o", cache, directory, RECIPE, source:match("([^/]+)%.%w+$"))

		if not build:exists(object) then
			local args = { "-Os", "-w", "-c", cache .. "/" .. directory .. "/" .. source, "-o", object }
			for _, flag in ipairs(flags) do
				args[#args + 1] = flag
			end

			build:cc(args)
		end

		link[#link + 1] = object
	end

	build:cc(link)
end

-- FreeType: outline fonts of both kinds, and the web's compressed ones. The formats of the
-- nineties are left out.
local freetype = "freetype-" .. FREETYPE
fetch("https://github.com/freetype/freetype/archive/" .. FREETYPE .. ".tar.gz", freetype)

build:write(cache .. "/texter_modules.h", [[
FT_USE_MODULE( FT_Module_Class, autofit_module_class )
FT_USE_MODULE( FT_Driver_ClassRec, tt_driver_class )
FT_USE_MODULE( FT_Driver_ClassRec, cff_driver_class )
FT_USE_MODULE( FT_Module_Class, psaux_module_class )
FT_USE_MODULE( FT_Module_Class, psnames_module_class )
FT_USE_MODULE( FT_Module_Class, pshinter_module_class )
FT_USE_MODULE( FT_Module_Class, sfnt_module_class )
FT_USE_MODULE( FT_Renderer_Class, ft_smooth_renderer_class )
]])

compile("freetype", freetype, {
	"builds/unix/ftsystem.c",
	"src/base/ftbase.c",
	"src/base/ftbbox.c",
	"src/base/ftbitmap.c",
	"src/base/ftdebug.c",
	"src/base/ftglyph.c",
	"src/base/ftinit.c",
	"src/base/ftmm.c",
	"src/autofit/autofit.c",
	"src/cff/cff.c",
	"src/gzip/ftgzip.c",
	"src/psaux/psaux.c",
	"src/pshinter/pshinter.c",
	"src/psnames/psnames.c",
	"src/sfnt/sfnt.c",
	"src/smooth/smooth.c",
	"src/truetype/truetype.c",
}, {
	"-DFT2_BUILD_LIBRARY",
	"-DFT_CONFIG_MODULES_H=<texter_modules.h>",
	"-DHAVE_FCNTL_H",
	"-DHAVE_UNISTD_H",
	"-I" .. cache,
	"-I" .. cache .. "/" .. freetype .. "/include",
})

-- HarfBuzz, all of it in one source file.
local harfbuzz = "harfbuzz-" .. HARFBUZZ
fetch("https://github.com/harfbuzz/harfbuzz/archive/" .. HARFBUZZ .. ".tar.gz", harfbuzz)

compile("harfbuzz", harfbuzz, { "src/harfbuzz.cc" }, {
	"-std=c++17",
	"-fno-exceptions",
	"-fno-rtti",
	"-fno-threadsafe-statics",
	"-DHB_NO_MT",
})

-- FriBidi, whose release has the tables which its repository only has the generators of.
local fribidi = "fribidi-" .. FRIBIDI
fetch("https://github.com/fribidi/fribidi/releases/download/v" .. FRIBIDI .. "/" .. fribidi .. ".tar.xz",
	fribidi, 'tar -xJf "%s" -C "%s"')

build:write(cache .. "/" .. fribidi .. "/lib/fribidi-config.h", string.format([[
#define FRIBIDI "fribidi"
#define FRIBIDI_NAME "fribidi"
#define FRIBIDI_BUGREPORT ""
#define FRIBIDI_VERSION "%s"
#define FRIBIDI_MAJOR_VERSION 1
#define FRIBIDI_MINOR_VERSION 0
#define FRIBIDI_MICRO_VERSION 16
#define FRIBIDI_INTERFACE_VERSION 4
#define FRIBIDI_INTERFACE_VERSION_STRING "4"
#define FRIBIDI_SIZEOF_INT 4
]], FRIBIDI))

compile("fribidi", fribidi, {
	"lib/fribidi.c",
	"lib/fribidi-arabic.c",
	"lib/fribidi-bidi.c",
	"lib/fribidi-bidi-types.c",
	"lib/fribidi-brackets.c",
	"lib/fribidi-char-sets.c",
	"lib/fribidi-deprecated.c",
	"lib/fribidi-joining.c",
	"lib/fribidi-joining-types.c",
	"lib/fribidi-mirroring.c",
	"lib/fribidi-run.c",
	"lib/fribidi-shape.c",
}, {
	"-DHAVE_STDLIB_H",
	"-DHAVE_STRING_H",
	"-DHAVE_STRINGIZE",
	"-DSTDC_HEADERS",
	"-I" .. cache .. "/" .. fribidi .. "/lib",
})
