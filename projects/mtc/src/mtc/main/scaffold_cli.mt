## `mtc new` / `mtc init` — deterministic, offline starter package generation.
##
## Templates: app (default), empty, lib, cli, and game2d.  Generation validates
## the project name and template before touching disk, creates files with
## exclusive creation, and rolls back only files/directories created by this
## invocation on failure.

import std.env as env
import std.fs as fs
import std.parse as parse_mod
import std.path as path_ops
import std.stdio as stdio
import std.string as string
import std.vec as vec

import mtc.cli_help as cli_help
import mtc.lexer.keywords as keywords
import mtc.lexer.token_kinds as tk
import mtc.main as main
import mtc.packages.paths as paths

const GITIGNORE_TEXT: str = <<-GITIGNORE
/build/
/.cache/
*.mtdbg.json
*.watch
GITIGNORE

const APP_MAIN_TEXT: str = <<-MT
import std.stdio as stdio


function main() -> int:
    stdio.print_line("Hello, Milk Tea!")
    return 0
MT

const EMPTY_MAIN_TEXT: str = <<-MT
function main() -> int:
    return 0
MT

const LIB_SOURCE_TEXT: str = <<-MT
public function points(coins: int) -> int:
    return coins * 10
MT

const CLI_MAIN_TEMPLATE: str = <<-MT
import std.stdio as stdio


function print_usage() -> void:
    stdio.print_line("Usage: @PROJECT@ [--name NAME] [--fail] [--help]")
    stdio.print_line("")
    stdio.print_line("  A small starter command with deterministic success and error paths.")
    stdio.print_line("  Options:")
    stdio.print_line("    --name NAME   Name to greet (default: world).")
    stdio.print_line("    --fail        Report an error and exit with status 1.")
    stdio.print_line("    -h, --help    Show this help.")


function main(args: span[str]) -> int:
    var who: str = "world"
    var fail_mode = false
    var index: ptr_uint = 1
    while index < args.len:
        let arg = args[index]
        if arg == "-h" or arg == "--help":
            print_usage()
            return 0
        if arg == "--fail":
            fail_mode = true
            index += 1
            continue
        if arg == "--name":
            if index + 1 >= args.len:
                stdio.print_err_line("error: --name requires a value")
                return 2
            who = args[index + 1]
            index += 2
            continue
        stdio.print_err("error: unknown option ")
        stdio.print_err_line(arg)
        return 2
    if fail_mode:
        stdio.print_err_line("error: requested failure")
        return 1
    stdio.print("Hello, ")
    stdio.print(who)
    stdio.print_line("!")
    return 0
MT

const GAME_LOGIC_TEXT: str = <<-MT
public const COLUMNS: int = 12
public const ROWS: int = 8
public const GOAL_X: int = COLUMNS - 2
public const GOAL_Y: int = 1

public struct Player:
    x: int
    y: int


public function start_position() -> Player:
    return Player(x = 1, y = ROWS - 2)


public function step(player: Player, dx: int, dy: int) -> Player:
    let x = player.x + dx
    let y = player.y + dy
    if x < 0 or x >= COLUMNS or y < 0 or y >= ROWS:
        return player
    return Player(x = x, y = y)


public function at_lantern(player: Player) -> bool:
    return player.x == GOAL_X and player.y == GOAL_Y
MT

const GAME_MAIN_TEXT: str = <<-MT
import game
import std.env as env
import std.parse as parse
import std.raylib as rl

const TILE: int = 48


function smoke_frame_limit() -> int:
    match env.get("MT_GAME2D_SMOKE_FRAMES"):
        Option.some as value:
            let parsed = parse.parse_int(value.value, 10)
            if parsed > 0:
                return parsed
        Option.none:
            pass
    return -1


function main() -> int:
    rl.init_window(game.COLUMNS * TILE, game.ROWS * TILE + 64, "Lantern Walk")
    defer: rl.close_window()
    rl.set_target_fps(60)

    let frame_limit = smoke_frame_limit()
    let start = game.start_position()
    var player = start
    var frames: int = 0
    while not rl.window_should_close():
        if rl.is_key_pressed(rl.KeyboardKey.KEY_ESCAPE):
            break
        if rl.is_key_pressed(rl.KeyboardKey.KEY_R):
            player = start
        else if not game.at_lantern(player):
            if rl.is_key_pressed(rl.KeyboardKey.KEY_RIGHT):
                player = game.step(player, 1, 0)
            else if rl.is_key_pressed(rl.KeyboardKey.KEY_LEFT):
                player = game.step(player, -1, 0)
            else if rl.is_key_pressed(rl.KeyboardKey.KEY_UP):
                player = game.step(player, 0, -1)
            else if rl.is_key_pressed(rl.KeyboardKey.KEY_DOWN):
                player = game.step(player, 0, 1)

        rl.begin_drawing()
        rl.clear_background(rl.BLACK)
        var y = 0
        while y < game.ROWS:
            var x = 0
            while x < game.COLUMNS:
                rl.draw_rectangle(x * TILE + 2, y * TILE + 2, TILE - 4, TILE - 4, rl.DARKBLUE)
                x += 1
            y += 1
        rl.draw_circle(game.GOAL_X * TILE + TILE / 2, game.GOAL_Y * TILE + TILE / 2, 15.0, rl.GOLD)
        rl.draw_circle(player.x * TILE + TILE / 2, player.y * TILE + TILE / 2, 10.0, rl.SKYBLUE)
        if game.at_lantern(player):
            rl.draw_text("Lantern found! Press R to play again.", 18, game.ROWS * TILE + 20, 20, rl.GOLD)
        else:
            rl.draw_text("Use the arrows to reach the lantern.", 18, game.ROWS * TILE + 20, 20, rl.RAYWHITE)
        rl.end_drawing()
        frames += 1
        if frame_limit > 0 and frames >= frame_limit:
            break
    return 0
MT

const GAME_TEST_TEXT: str = <<-MT
import game


@[test]
function test_board_edge() -> void:
    let player = game.Player(x = 0, y = 2)
    let next = game.step(player, -1, 0)
    expect_eq(next.x, 0)
    expect_eq(next.y, 2)


@[test]
function test_reach_lantern() -> void:
    let player = game.Player(x = game.COLUMNS - 3, y = 1)
    expect(not game.at_lantern(player))
    expect(game.at_lantern(game.step(player, 1, 0)))


@[test]
function test_restart_returns_to_start() -> void:
    let start = game.start_position()
    let moved = game.step(start, 1, 0)
    expect(moved.x != start.x)
    let restarted = game.start_position()
    expect_eq(restarted.x, start.x)
    expect_eq(restarted.y, start.y)
    expect(not game.at_lantern(restarted))
MT


struct TemplateDescriptor:
    name: str
    summary: str
    default_template: bool


struct ScaffoldFile:
    path: string.String
    content: string.String


public function template_count() -> ptr_uint:
    return 5


public function template_at(index: ptr_uint) -> TemplateDescriptor:
    if index == 0:
        return TemplateDescriptor(
            name = "app",
            summary = "Application with a greeting entry point and build manifest",
            default_template = true,
        )
    if index == 1:
        return TemplateDescriptor(
            name = "empty",
            summary = "Minimal package with a return-0 entry point",
            default_template = false,
        )
    if index == 2:
        return TemplateDescriptor(
            name = "lib",
            summary = "Reusable library package with a passing test",
            default_template = false,
        )
    if index == 3:
        return TemplateDescriptor(
            name = "cli",
            summary = "Command-line starter with argument parsing and help",
            default_template = false,
        )
    return TemplateDescriptor(
        name = "game2d",
        summary = "Interactive Raylib game with testable logic",
        default_template = false,
    )


function find_template(name: str) -> Option[TemplateDescriptor]:
    var index: ptr_uint = 0
    while index < template_count():
        let descriptor = template_at(index)
        if descriptor.name.equal(name):
            return Option[TemplateDescriptor].some(value = descriptor)
        index += 1
    return Option[TemplateDescriptor].none


function eprint_line(text: str) -> void:
    main.eprint_line(text)


function print_template_list(as_json: bool) -> void:
    if as_json:
        var output = string.String.create()
        defer: output.release()
        output.append("{\"schema\":\"mtc.templates.v1\",\"templates\":[")
        var index: ptr_uint = 0
        while index < template_count():
            if index > 0:
                output.push_byte(',')
            let descriptor = template_at(index)
            output.append("{\"name\":\"")
            append_json_text(ref_of(output), descriptor.name)
            output.append("\",\"summary\":\"")
            append_json_text(ref_of(output), descriptor.summary)
            output.append("\",\"default\":")
            output.append(if descriptor.default_template: "true" else: "false")
            output.push_byte('}')
            index += 1
        output.append("]}")
        stdio.print_line(output.as_str())
        return
    stdio.print_line("Templates:")
    var index: ptr_uint = 0
    while index < template_count():
        let descriptor = template_at(index)
        var line = string.String.create()
        defer: line.release()
        line.append("  ")
        line.append(descriptor.name)
        var pad: ptr_uint = 0
        if descriptor.name.len < 7:
            pad = 7 - descriptor.name.len
        while pad > 0:
            line.push_byte(' ')
            pad -= 1
        line.append(descriptor.summary)
        if descriptor.default_template:
            line.append(" (default)")
        stdio.print_line(line.as_str())
        index += 1


function append_json_text(buffer: ref[string.String], value: str) -> void:
    var index: ptr_uint = 0
    while index < value.len:
        let byte_value = value.byte_at(index)
        if byte_value == 34:
            buffer.append("\\\"")
        else if byte_value == 92:
            buffer.append("\\\\")
        else if byte_value == 10:
            buffer.append("\\n")
        else if byte_value == 13:
            buffer.append("\\r")
        else if byte_value == 9:
            buffer.append("\\t")
        else:
            buffer.push_byte(byte_value)
        index += 1


function hex_digit(value: ubyte) -> ubyte:
    if value < 10:
        return ubyte<-48 + value
    return ubyte<-87 + value


public function normalize_project_identifier(raw_name: str) -> Result[string.String, string.String]:
    var mapped = string.String.create()
    defer: mapped.release()
    var index: ptr_uint = 0
    while index < raw_name.len:
        let current = raw_name.byte_at(index)
        if current >= 65 and current <= 90:
            var boundary = false
            if index > 0:
                let previous = raw_name.byte_at(index - 1)
                let previous_lower_or_digit = (previous >= 97 and previous <= 122) or (previous >= 48 and previous <= 57)
                let previous_upper_or_digit = (previous >= 65 and previous <= 90) or (previous >= 48 and previous <= 57)
                var next_is_lower = false
                if index + 1 < raw_name.len:
                    let next_byte = raw_name.byte_at(index + 1)
                    next_is_lower = next_byte >= 97 and next_byte <= 122
                if previous_lower_or_digit:
                    boundary = true
                else if previous_upper_or_digit and next_is_lower:
                    boundary = true
            if boundary:
                mapped.push_byte('_')
            mapped.push_byte(current + 32)
        else if (
            (current >= 97 and current <= 122)
            or (current >= 48 and current <= 57)
            or current == 95
        ):
            mapped.push_byte(current)
        else if current >= 128:
            mapped.append("_x")
            mapped.push_byte(hex_digit(current >> 4))
            mapped.push_byte(hex_digit(current & 15))
        else:
            mapped.push_byte('_')
        index += 1

    var collapsed = string.String.create()
    defer: collapsed.release()
    var last_underscore = false
    index = 0
    while index < mapped.len():
        let byte_value = mapped.as_str().byte_at(index)
        if byte_value == 95:
            if not last_underscore:
                collapsed.push_byte(byte_value)
            last_underscore = true
        else:
            collapsed.push_byte(byte_value)
            last_underscore = false
        index += 1

    let candidate = collapsed.as_str()
    var has_alnum = false
    index = 0
    while index < candidate.len:
        let byte_value = candidate.byte_at(index)
        if (byte_value >= 97 and byte_value <= 122) or (byte_value >= 48 and byte_value <= 57):
            has_alnum = true
        index += 1
    if candidate.len == 0 or not has_alnum:
        var message = string.String.from_str("project name \"")
        message.append(raw_name)
        message.append("\" does not normalize to a valid identifier")
        return Result[string.String, string.String].failure(error = message)
    let first = candidate.byte_at(0)
    if first >= 48 and first <= 57:
        var message = string.String.from_str("project name \"")
        message.append(raw_name)
        message.append("\" normalizes to \"")
        message.append(candidate)
        message.append("\", which starts with a digit")
        return Result[string.String, string.String].failure(error = message)
    if keywords.keyword_kind(candidate) != tk.TokenKind.identifier:
        var message = string.String.from_str("project name \"")
        message.append(raw_name)
        message.append("\" normalizes to reserved keyword \"")
        message.append(candidate)
        message.append("\"")
        return Result[string.String, string.String].failure(error = message)
    return Result[string.String, string.String].success(value = string.String.from_str(candidate))


function add_file(files: ref[vec.Vec[ScaffoldFile]], relative_path: str, content: string.String) -> void:
    read(files).push(ScaffoldFile(path = string.String.from_str(relative_path), content = content))


function add_literal_file(files: ref[vec.Vec[ScaffoldFile]], relative_path: str, content: str) -> void:
    add_file(files, relative_path, string.String.from_str(content))


function release_template_files(files: ref[vec.Vec[ScaffoldFile]]) -> void:
    var index: ptr_uint = 0
    while index < files.len():
        let entry = files.get(index) else:
            break
        unsafe:
            read(entry).path.release()
            read(entry).content.release()
        index += 1
    files.release()


function application_manifest(package_name: str, kind_library: bool) -> string.String:
    var content = string.String.create()
    content.append("[package]\nname = \"")
    content.append(package_name)
    content.append("\"\nversion = \"0.1.0\"\n")
    if kind_library:
        content.append("kind = \"library\"\n")
    content.append("source_root = \"src\"\n")
    if not kind_library:
        content.append("\n[build]\nentry = \"src/main.mt\"\n")
    return content


function build_template_files(
    template_name: str,
    package_name: str,
    files: ref[vec.Vec[ScaffoldFile]],
) -> void:
    if template_name == "app":
        add_file(files, "package.toml", application_manifest(package_name, false))
        add_literal_file(files, "src/main.mt", APP_MAIN_TEXT)
        add_literal_file(files, ".gitignore", GITIGNORE_TEXT)
        return
    if template_name == "empty":
        add_file(files, "package.toml", application_manifest(package_name, false))
        add_literal_file(files, "src/main.mt", EMPTY_MAIN_TEXT)
        add_literal_file(files, ".gitignore", GITIGNORE_TEXT)
        return
    if template_name == "lib":
        add_file(files, "package.toml", application_manifest(package_name, true))
        var source_path = string.String.from_str("src/")
        defer: source_path.release()
        source_path.append(package_name)
        source_path.append(".mt")
        add_literal_file(files, source_path.as_str(), LIB_SOURCE_TEXT)
        var test_path = string.String.from_str("tests/")
        defer: test_path.release()
        test_path.append(package_name)
        test_path.append("_test.mt")
        var test_content = string.String.create()
        test_content.append("import ")
        test_content.append(package_name)
        test_content.append("\n\n\n@[test]\nfunction test_points() -> void:\n    expect_eq(")
        test_content.append(package_name)
        test_content.append(".points(3), 30)\n")
        add_file(files, test_path.as_str(), test_content)
        add_literal_file(files, ".gitignore", GITIGNORE_TEXT)
        return
    if template_name == "cli":
        add_file(files, "package.toml", application_manifest(package_name, false))
        var cli_source = string.String.from_str(CLI_MAIN_TEMPLATE)
        var cli_rendered = cli_source.replace("@PROJECT@", package_name)
        cli_source.release()
        add_file(files, "src/main.mt", cli_rendered)
        add_literal_file(files, ".gitignore", GITIGNORE_TEXT)
        return
    add_file(files, "package.toml", application_manifest(package_name, false))
    add_literal_file(files, "src/main.mt", GAME_MAIN_TEXT)
    add_literal_file(files, "src/game.mt", GAME_LOGIC_TEXT)
    add_literal_file(files, "tests/game_test.mt", GAME_TEST_TEXT)
    add_literal_file(files, ".gitignore", GITIGNORE_TEXT)


function release_string_list(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let entry = values.get(index) else:
            break
        unsafe: read(entry).release()
        index += 1
    values.release()


function ensure_directory_tracked(
    directory: str,
    created_dirs: ref[vec.Vec[string.String]],
    error_message: ref[string.String],
) -> bool:
    if fs.is_directory(directory):
        return true
    var missing = vec.Vec[string.String].create()
    var current = string.String.from_str(directory)
    while true:
        if fs.is_directory(current.as_str()):
            break
        missing.push(string.String.from_str(current.as_str()))
        let parent = path_ops.dirname(current.as_str())
        if parent.equal(current.as_str()):
            break
        let next = string.String.from_str(parent)
        current.release()
        current = next
    match fs.create_directories(directory):
        Result.failure as failure:
            var error = failure.error
            error_message.assign("cannot create directory ")
            error_message.append(directory)
            error_message.append(": ")
            error_message.append(error.message.as_str())
            error.release()
            release_string_list(ref_of(missing))
            current.release()
            return false
        Result.success:
            pass
    var index: ptr_uint = missing.len()
    while index > 0:
        index -= 1
        let entry = missing.get(index) else:
            break
        read(created_dirs).push(string.String.from_str(unsafe: read(entry).as_str()))
    release_string_list(ref_of(missing))
    current.release()
    return true


function rollback_scaffold(
    created_files: ref[vec.Vec[string.String]],
    created_dirs: ref[vec.Vec[string.String]],
) -> void:
    var index: ptr_uint = created_files.len()
    while index > 0:
        index -= 1
        let entry = created_files.get(index) else:
            break
        match fs.remove(unsafe: read(entry).as_str()):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()
    index = created_dirs.len()
    while index > 0:
        index -= 1
        let entry = created_dirs.get(index) else:
            break
        match fs.remove(unsafe: read(entry).as_str()):
            Result.success:
                pass
            Result.failure as failure:
                var error = failure.error
                error.release()


function injected_failure_after() -> int:
    match env.get("MTC_SCAFFOLD_FAIL_AFTER"):
        Option.some as value:
            let trimmed = value.value.trim_ascii_whitespace()
            if trimmed.len > 0:
                let parsed = parse_mod.parse_int(trimmed, 10)
                if parsed >= 0:
                    return parsed
        Option.none:
            pass
    return -1


struct ParsedScaffoldArgs:
    template_name: str
    operand: Option[str]
    list_templates: bool
    json_output: bool


## Parse `new`/`init` arguments.  Returns none after printing a diagnostic.
function parse_scaffold_args(
    command: str,
    args: span[str],
) -> Option[ParsedScaffoldArgs]:
    var template_name = "app"
    var operand: Option[str] = Option[str].none
    var list_templates = false
    var json_output = false
    var after_separator = false
    var index: ptr_uint = 1
    while index < args.len:
        let arg = args[index]
        if not after_separator and arg == "--":
            after_separator = true
            index += 1
            continue
        if not after_separator and arg == "--list":
            list_templates = true
            index += 1
            continue
        if not after_separator and arg == "--json":
            json_output = true
            index += 1
            continue
        if not after_separator and (arg == "--template" or arg.starts_with("--template=")):
            var value = ""
            if arg == "--template":
                if index + 1 >= args.len:
                    eprint_line("scaffold: --template requires a name")
                    return Option[ParsedScaffoldArgs].none
                value = args[index + 1]
                index += 2
            else:
                value = arg.slice(11, arg.len - 11)
                index += 1
            match find_template(value):
                Option.none:
                    var message = string.String.create()
                    defer: message.release()
                    message.append("unknown template \"")
                    message.append(value)
                    message.append("\"; available: app, empty, lib, cli, game2d")
                    eprint_line(message.as_str())
                    return Option[ParsedScaffoldArgs].none
                Option.some:
                    template_name = value
            continue
        if not after_separator and (arg == "-h" or arg == "--help"):
            let _ = cli_help.print_command_help(command, false)
            return Option[ParsedScaffoldArgs].none
        if not after_separator and arg.starts_with("-"):
            var message = string.String.create()
            defer: message.release()
            message.append(command)
            message.append(": unknown option ")
            message.append(arg)
            eprint_line(message.as_str())
            var hint = string.String.create()
            defer: hint.release()
            hint.append("Run `mtc ")
            hint.append(command)
            hint.append(" --help` for usage.")
            eprint_line(hint.as_str())
            return Option[ParsedScaffoldArgs].none
        match operand:
            Option.none:
                operand = Option[str].some(value = arg)
            Option.some:
                var message = string.String.create()
                defer: message.release()
                message.append(command)
                message.append(": unexpected argument ")
                message.append(arg)
                eprint_line(message.as_str())
                return Option[ParsedScaffoldArgs].none
        index += 1
    if json_output and not list_templates:
        eprint_line("scaffold: --json requires --list")
        return Option[ParsedScaffoldArgs].none
    return Option[ParsedScaffoldArgs].some(value = ParsedScaffoldArgs(
        template_name = template_name,
        operand = operand,
        list_templates = list_templates,
        json_output = json_output,
    ))


function print_next_steps(template_name: str, target_abs: str, initialize_current: bool) -> void:
    if main.cli_is_quiet():
        return
    stdio.print_line("")
    stdio.print_line("Next steps:")
    if not initialize_current:
        var cd_line = string.String.create()
        defer: cd_line.release()
        cd_line.append("  cd ")
        cd_line.append(target_abs)
        stdio.print_line(cd_line.as_str())
    if template_name == "lib":
        stdio.print_line("  mtc test")
    else if template_name == "cli":
        stdio.print_line("  mtc run")
        stdio.print_line("  mtc run -- --help")
    else if template_name == "game2d":
        stdio.print_line("  mtc test")
        stdio.print_line("  mtc run")
    else if template_name == "empty":
        stdio.print_line("  mtc build")
    else:
        stdio.print_line("  mtc run")


function scaffold_run(
    command: str,
    initialize_current: bool,
    parsed: ParsedScaffoldArgs,
) -> int:
    var target_abs: string.String
    if initialize_current:
        target_abs = paths.absolute_path(".")
    else:
        match parsed.operand:
            Option.some as requested:
                target_abs = paths.absolute_path(requested.value)
            Option.none:
                eprint_line("missing project name")
                eprint_line("Run `mtc new --help` for usage.")
                return 1

    let basename = path_ops.basename(target_abs.as_str())
    var package_name: string.String
    match normalize_project_identifier(basename):
        Result.failure as name_failure:
            var message = name_failure.error
            defer: message.release()
            eprint_line(message.as_str())
            target_abs.release()
            return 1
        Result.success as name_payload:
            package_name = name_payload.value
    defer: package_name.release()

    var template_files = vec.Vec[ScaffoldFile].create()
    defer: release_template_files(ref_of(template_files))
    build_template_files(parsed.template_name, package_name.as_str(), ref_of(template_files))

    # Inspect the target before any writes; fail closed when listing fails.
    var target_existed = false
    if initialize_current:
        if not fs.is_directory(target_abs.as_str()):
            eprint_line("init requires an existing directory")
            target_abs.release()
            return 1
        match fs.list_entries(target_abs.as_str()):
            Result.failure as list_failure:
                var error = list_failure.error
                defer: error.release()
                var message = string.String.create()
                defer: message.release()
                message.append("cannot inspect project directory ")
                message.append(target_abs.as_str())
                message.append(": ")
                message.append(error.message.as_str())
                eprint_line(message.as_str())
                target_abs.release()
                return 1
            Result.success as entries_payload:
                var entries = entries_payload.value
                entries.release()
        target_existed = true
        # Refuse collisions with existing files before writing anything.
        var collision_index: ptr_uint = 0
        while collision_index < template_files.len():
            let entry = template_files.get(collision_index) else:
                break
            var destination = path_ops.join(target_abs.as_str(), unsafe: read(entry).path.as_str())
            if fs.exists(destination.as_str()):
                var message = string.String.create()
                defer: message.release()
                message.append("refusing to overwrite existing file: ")
                message.append(destination.as_str())
                destination.release()
                eprint_line(message.as_str())
                target_abs.release()
                return 1
            destination.release()
            collision_index += 1
    else:
        match fs.metadata(target_abs.as_str()):
            Result.success as metadata_payload:
                let metadata = metadata_payload.value
                if metadata.kind != fs.MetadataKind.directory:
                    var message = string.String.create()
                    defer: message.release()
                    message.append("project path is not a directory: ")
                    message.append(target_abs.as_str())
                    eprint_line(message.as_str())
                    target_abs.release()
                    return 1
                target_existed = true
                match fs.list_entries(target_abs.as_str()):
                    Result.failure as list_failure:
                        var error = list_failure.error
                        defer: error.release()
                        var message = string.String.create()
                        defer: message.release()
                        message.append("cannot inspect project directory ")
                        message.append(target_abs.as_str())
                        message.append(": ")
                        message.append(error.message.as_str())
                        eprint_line(message.as_str())
                        target_abs.release()
                        return 1
                    Result.success as entries_payload:
                        var entries = entries_payload.value
                        let entry_count = entries.len()
                        entries.release()
                        if entry_count > 0:
                            var message = string.String.create()
                            defer: message.release()
                            message.append("project directory already exists and is not empty: ")
                            message.append(target_abs.as_str())
                            eprint_line(message.as_str())
                            target_abs.release()
                            return 1
            Result.failure as metadata_failure:
                var metadata_error = metadata_failure.error
                metadata_error.release()
                if fs.exists(target_abs.as_str()):
                    var message = string.String.create()
                    defer: message.release()
                    message.append("cannot inspect project path: ")
                    message.append(target_abs.as_str())
                    eprint_line(message.as_str())
                    target_abs.release()
                    return 1
                target_existed = false

    var created_files = vec.Vec[string.String].create()
    defer: release_string_list(ref_of(created_files))
    var created_dirs = vec.Vec[string.String].create()
    defer: release_string_list(ref_of(created_dirs))
    let fail_after = injected_failure_after()
    var error_message = string.String.create()
    defer: error_message.release()
    var error_text: str = ""
    var write_failed = false

    var file_index: ptr_uint = 0
    while file_index < template_files.len():
        let entry = template_files.get(file_index) else:
            break
        let relative_path = unsafe: read(entry).path.as_str()
        var destination = path_ops.join(target_abs.as_str(), relative_path)
        defer: destination.release()
        if fail_after >= 0 and int<-created_files.len() >= fail_after:
            error_text = "injected scaffold failure"
            write_failed = true
            break
        let parent_dir = path_ops.dirname(destination.as_str())
        if not ensure_directory_tracked(parent_dir, ref_of(created_dirs), ref_of(error_message)):
            error_text = error_message.as_str()
            write_failed = true
            break
        match fs.create_text_exclusive(destination.as_str(), unsafe: read(entry).content.as_str()):
            Result.failure as create_failure:
                var create_error = create_failure.error
                error_message.assign("cannot write ")
                error_message.append(destination.as_str())
                error_message.append(": ")
                error_message.append(create_error.message.as_str())
                create_error.release()
                error_text = error_message.as_str()
                write_failed = true
                break
            Result.success:
                created_files.push(string.String.from_str(destination.as_str()))
        file_index += 1

    if fail_after >= 0 and not write_failed:
        if int<-created_files.len() >= fail_after:
            error_text = "injected scaffold failure"
            write_failed = true

    if write_failed:
        eprint_line(error_text)
        rollback_scaffold(ref_of(created_files), ref_of(created_dirs))
        if not target_existed:
            match fs.remove(target_abs.as_str()):
                Result.success:
                    pass
                Result.failure as remove_failure:
                    var remove_error = remove_failure.error
                    remove_error.release()
        target_abs.release()
        return 1

    if not main.cli_is_quiet():
        var created_line = string.String.create()
        defer: created_line.release()
        if initialize_current:
            created_line.append("initialized ")
        else:
            created_line.append("created ")
        created_line.append(target_abs.as_str())
        stdio.print_line(created_line.as_str())
        print_next_steps(parsed.template_name, target_abs.as_str(), initialize_current)
    target_abs.release()
    return 0


function scaffold_args_request_help(args: span[str]) -> bool:
    var index: ptr_uint = 1
    while index < args.len:
        let arg = args[index]
        if arg.equal("--"):
            return false
        if arg.equal("-h") or arg.equal("--help"):
            return true
        index += 1
    return false


public function scaffold_command(args: span[str]) -> int:
    if scaffold_args_request_help(args):
        let _ = cli_help.print_command_help("new", false)
        return 0
    match parse_scaffold_args("new", args):
        Option.none:
            return 1
        Option.some as parsed_payload:
            let parsed = parsed_payload.value
            if parsed.list_templates:
                if parsed.operand.is_some():
                    eprint_line("new: --list does not take a project name")
                    return 1
                print_template_list(parsed.json_output)
                return 0
            return scaffold_run("new", false, parsed)
    return 1


public function init_command(args: span[str]) -> int:
    if scaffold_args_request_help(args):
        let _ = cli_help.print_command_help("init", false)
        return 0
    match parse_scaffold_args("init", args):
        Option.none:
            return 1
        Option.some as parsed_payload:
            let parsed = parsed_payload.value
            if parsed.list_templates:
                if parsed.operand.is_some():
                    eprint_line("init: --list does not take a project name")
                    return 1
                print_template_list(parsed.json_output)
                return 0
            match parsed.operand:
                Option.some as operand:
                    if not operand.value.equal("."):
                        var message = string.String.create()
                        defer: message.release()
                        message.append("init: unexpected argument ")
                        message.append(operand.value)
                        eprint_line(message.as_str())
                        return 1
                Option.none:
                    pass
            return scaffold_run("init", true, parsed)
    return 1
