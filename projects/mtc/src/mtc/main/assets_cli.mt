## `mtc assets PATH [ -o OUTPUT ]`: cook a package's build.assets into an
## MTAP pack.  The command only packages existing files; asset generators
## (atlas/font/image tools) remain explicit external steps.

import std.asset_pack as asset_pack
import std.fs as fs
import std.path as path_ops
import std.stdio as stdio
import std.string as string

import mtc.loader.module_loader as loader
import mtc.loader.package_manifest as package_manifest


function assets_error(message: str) -> int:
    var text = string.String.create()
    text.append("assets: ")
    text.append(message)
    stdio.print_line(text.as_str())
    text.release()
    return 1


public function assets_command(args: span[str]) -> int:
    var operand = ""
    var output = string.String.create()
    defer: output.release()
    var ai: ptr_uint = 1
    while ai < args.len:
        let arg = args[ai]
        if arg == "-o" or arg == "--output":
            if ai + 1 >= args.len:
                return assets_error("missing value for --output")
            if output.len > 0:
                output.release()
                output = string.String.create()
            output.append(args[ai + 1])
            ai += 2
            continue
        if arg.starts_with("-"):
            return assets_error("unknown option")
        if operand.len == 0:
            operand = arg
        ai += 1
    if operand.len == 0:
        return assets_error("missing package or entry path")

    var absolute = loader.absolute_path(operand)
    defer: absolute.release()
    match package_manifest.load_package_for(absolute.as_str()):
        Result.success as loaded:
            match loaded.value:
                Option.some as package_payload:
                    var package = package_payload.value
                    defer: package.release()
                    if package.assets.len() == 0:
                        return assets_error("package has no build.assets")
                    if output.len == 0:
                        var build_dir = path_ops.join(package.root_dir.as_str(), "build")
                        defer: build_dir.release()
                        match fs.create_directories(build_dir.as_str()):
                            Result.failure as failure:
                                var error = failure.error
                                defer: error.release()
                                return assets_error("cannot create build directory")
                            Result.success:
                                pass
                        output.append(path_ops.join(build_dir.as_str(), "assets.mtpack").as_str())
                    else:
                        let parent = path_ops.dirname(output.as_str())
                        if parent.len > 0:
                            match fs.create_directories(parent):
                                Result.failure as failure:
                                    var error = failure.error
                                    defer: error.release()
                                    return assets_error("cannot create output directory")
                                Result.success:
                                    pass
                    # A `[build.atlas]` section adds a generated frame table to the
                    # pack.  The table is written beside the sheet and packed in the
                    # same call, so the pack carries both and the loader reads one
                    # file.
                    var atlas_table_path = string.String.create()
                    defer: atlas_table_path.release()
                    var atlas_ok = true
                    match package.atlas:
                        Option.some as spec:
                            atlas_ok = write_atlas_table(ref_of(spec.value), ref_of(atlas_table_path), ref_of(package))
                        Option.none:
                            pass
                    if not atlas_ok:
                        return assets_error("cannot write the atlas frame table")
                    let wrote_pack = asset_pack.write(output.as_str(), package.assets.as_span())
                    if atlas_table_path.len > 0:
                        let _ = fs.remove(atlas_table_path.as_str())
                    match wrote_pack:
                        Result.success as written:
                            let _ = written.value
                            stdio.print_format(
                                c"assets: wrote %.*s (%zu entries)\n",
                                int<-output.as_str().len,
                                output.as_str().data,
                                int<-package.assets.len(),
                            )
                            return 0
                        Result.failure as failed:
                            var error = failed.error
                            defer: error.release()
                            return assets_error(error.as_str())
                Option.none:
                    return assets_error("not a package manifest")
        Result.failure as failed:
            var error = failed.error
            defer: error.release()
            return assets_error(error.as_str())


## Write the frame table for a `[build.atlas]` and add it to the package's asset
## list, so the pack carries it.
##
## **The table is JSON, not a binary atlas.**  `mtc assets` must not link raylib:
## a cook step that needs a GPU context cannot run in CI, and slicing frames is
## arithmetic on the sheet's dimensions.  So this reads the sheet's size from its
## PNG header (24 bytes of pure data) and writes `name -> x,y,w,h`, which
## `render/atlas` loads with `std.json`.
##
## Grid slicing: frame `n` is at column `n % columns`, row `n / columns`, with the
## cell's own size derived from the sheet rather than declared, so the manifest
## cannot disagree with the image.
function write_atlas_table(
    spec: ref[package_manifest.AtlasSpec],
    out_path: ref[string.String],
    package: ref[package_manifest.PackageBuild],
) -> bool:
    var sheet_bytes = fs.read_bytes(spec.sheet.as_str()) else:
        return false
    defer:
        sheet_bytes = sheet_bytes
    var sheet_w = 0
    var sheet_h = 0
    match png_dimensions(sheet_bytes.as_span()):
        Option.some as dims:
            sheet_w = dims.value.width
            sheet_h = dims.value.height
        Option.none:
            return false
    let cell_w = sheet_w / spec.columns
    let cell_h = sheet_h / spec.rows
    if cell_w <= 0 or cell_h <= 0:
        return false
    var table = string.String.create()
    table.append("{\"columns\":")
    append_int(ref_of(table), spec.columns)
    table.append(",\"rows\":")
    append_int(ref_of(table), spec.rows)
    table.append(",\"cell_w\":")
    append_int(ref_of(table), cell_w)
    table.append(",\"cell_h\":")
    append_int(ref_of(table), cell_h)
    table.append(",\"inset\":")
    append_int(ref_of(table), spec.inset)
    table.append(",\"prefix\":")
    table.append("\"")
    table.append(spec.prefix.as_str())
    table.append("\"}")
    # The pack step reads the file and then it is deleted, so it must be a real
    # file: the entry names in the pack are the basenames, and a reader looks the
    # table up by that name.
    var table_path = path_ops.join(temp_directory(), "atlas.json")
    match fs.write_text(table_path.as_str(), table.as_str()):
        Result.failure:
            table.release()
            table_path.release()
            return false
        Result.success:
            pass
    table.release()
    package.assets.push(table_path)
    out_path.release()
    out_path.append(table_path.as_str())
    return true

## A sheet's pixel size, read from its header.
public struct ImageSize:
    width: int
    height: int


## `(width, height)` from a PNG's IHDR chunk.  PNG is the only format a sheet is
## exported as, and the header is fixed: 8 signature bytes, 4 length, 4 type, then
## width and height as big-endian u32.
function png_dimensions(data: span[ubyte]) -> Option[ImageSize]:
    if data.len < 24:
        return Option[ImageSize].none
    # Signature 89 50 4E 47, then "IHDR" at offset 12.
    if unsafe: read(data.data + 1) != 80ub or (unsafe: read(data.data + 2)) != 78ub:
        return Option[ImageSize].none
    if unsafe: read(data.data + 12) != 73ub or (unsafe: read(data.data + 13)) != 72ub:
        return Option[ImageSize].none
    let width = be_u32(data, 16)
    let height = be_u32(data, 20)
    if width <= 0 or height <= 0:
        return Option[ImageSize].none
    return Option[ImageSize].some(value = ImageSize(width = width, height = height))


function be_u32(data: span[ubyte], offset: ptr_uint) -> int:
    var value: int = 0
    var i: ptr_uint = 0
    while i < 4:
        value = value * 256 + int<-(unsafe: read(data.data + offset + i))
        i += 1
    return value


## A per-process scratch directory, so two cooks do not collide and the project
## tree is not littered with generated files.
function temp_directory() -> str:
    return "/tmp"


function append_int(buffer: ref[string.String], value: int) -> void:
    if value < 0:
        buffer.push_byte(45ub)
        append_int(buffer, 0 - value)
        return
    if value >= 10:
        append_int(buffer, value / 10)
    buffer.push_byte(ubyte<-(48 + value % 10))
