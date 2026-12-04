# In-language tests for std.cli (migrated from
# test/std/std_cli_test.rb, run by `mtc test`).

import std.cli as cli
import std.str as str
import std.string as string
import std.vec as vec


function expect_value(match_result: ref[cli.Match], name: str, expected: str) -> void:
    match match_result.value(name):
        Option.some as payload:
            expect(payload.value.equal(expected))
        Option.none:
            expect(false, "missing cli value")


@[test]
function test_cli_parsing_and_help() -> void:
    var global_options = array[cli.OptionSpec, 2](
        cli.flag_option("verbose", Option[str].some(value= "v"), "Verbose output"),
        cli.value_option("config", Option[str].some(value= "c"), "FILE", "Config file", false, Option[str].some(value= "mtop.toml")),
    )
    var inspect_options = array[cli.OptionSpec, 1](
        cli.value_option("interval", Option[str].some(value= "i"), "MS", "Refresh interval", false, Option[str].some(value= "500")),
    )
    var commands = array[cli.CommandSpec, 1](
        cli.command_spec("inspect", "Inspect metrics", "Inspect host metrics", inspect_options, Option[str].some(value= "VIEW...")),
    )
    let app = cli.app_spec("mtop", "Monitor system state", global_options, commands, Option[str].none)

    var args = array[str, 7]("inspect", "--verbose", "--config", "custom.toml", "-i", "250", "cpu")
    var parsed_result = cli.parse(app, args)
    if parsed_result.is_failure():
        var error = parsed_result.take_error()
        error.release()
        expect(false, "parse with args failed")
    else:
        var parsed = parsed_result.take_success()
        expect(not parsed.help_requested())
        match parsed.command():
            Option.some as command_payload:
                expect(command_payload.value.equal("inspect"))
            Option.none:
                expect(false, "command missing")
        expect(parsed.flag("verbose"))
        expect_value(ref_of(parsed), "config", "custom.toml")
        expect_value(ref_of(parsed), "interval", "250")
        expect(parsed.positionals_len() == 1z, "one positional")
        match parsed.positional(0):
            Option.some as positional_payload:
                expect(positional_payload.value.equal("cpu"))
            Option.none:
                expect(false, "positional missing")

    var default_args = array[str, 1]("inspect")
    var defaults_result = cli.parse(app, default_args)
    if defaults_result.is_failure():
        var error = defaults_result.take_error()
        error.release()
        expect(false, "parse defaults failed")
    else:
        var parsed = defaults_result.take_success()
        expect(not parsed.flag("verbose"))
        expect_value(ref_of(parsed), "config", "mtop.toml")
        expect_value(ref_of(parsed), "interval", "500")

    var help_args = array[str, 2]("inspect", "--help")
    var help_result = cli.parse(app, help_args)
    if help_result.is_failure():
        var error = help_result.take_error()
        error.release()
        expect(false, "parse help failed")
    else:
        var parsed = help_result.take_success()
        expect(parsed.help_requested())

    var app_help = cli.render_help(app)
    defer: app_help.release()
    expect(app_help.as_str().equal("mtop - Monitor system state\nUsage: mtop [options] <command>\n\nMonitor system state\n\nCommands:\n  inspect - Inspect metrics\n\nOptions:\n  -h, --help - Show this help\n  -v, --verbose - Verbose output\n  -c, --config FILE - Config file (default: mtop.toml)\n"))

    match cli.render_command_help(app, "inspect"):
        Result.failure as payload:
            var error = payload.error
            error.release()
            expect(false, "render_command_help failed")
        Result.success as payload:
            var help_text = payload.value
            defer: help_text.release()
            expect(help_text.as_str().equal("mtop inspect - Inspect host metrics\nUsage: mtop inspect [options] VIEW...\n\nInspect host metrics\n\nOptions:\n  -h, --help - Show this help\n  -v, --verbose - Verbose output\n  -c, --config FILE - Config file (default: mtop.toml)\n  -i, --interval MS - Refresh interval (default: 500)\n"))

    var bad_args = array[str, 1]("--wat")
    var bad_result = cli.parse(app, bad_args)
    if bad_result.is_failure():
        var error = bad_result.take_error()
        defer: error.release()
        expect(error.message.as_str().equal("unknown option --wat"))
    else:
        var _parsed = bad_result.take_success()
        expect(false, "bad args should fail to parse")

@[test]
function test_cli_match_release_owns_elements() -> void:
    var options = vec.Vec[cli.OptionMatch].create()
    options.push(cli.OptionMatch(
        name = string.String.from_str("config"),
        present = true,
        value = string.String.from_str("mtop.toml"),
        has_value = true,
    ))
    var positionals = vec.Vec[string.String].create()
    positionals.push(string.String.from_str("inspect"))
    var matched = cli.Match(
        command_name = string.String.from_str("run"),
        has_command = true,
        options = options,
        positionals = positionals,
        show_help = false,
    )
