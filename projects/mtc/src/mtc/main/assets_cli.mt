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
    stdio.print_err_line(text.as_str())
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
        if fs.is_file("package.toml"):
            operand = "."
        else:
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
                        var message = string.String.create()
                        defer: message.release()
                        message.append("package ")
                        message.append(package.name.as_str())
                        message.append(" declares no build.assets; add a build.assets entry to package.toml")
                        return assets_error(message.as_str())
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
                    let wrote_pack = asset_pack.write(output.as_str(), package.assets.as_span())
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
