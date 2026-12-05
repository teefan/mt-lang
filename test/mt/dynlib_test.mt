import std.dynlib as dynlib
import std.string as string


@[test]
function test_dynamic_library_load_and_symbol() -> void:
    var library = dynlib.Library.open("libc.so.6") else as message:
        var error = message
        error.release()
        expect(false, "load libc.so.6")
        return
    defer: library.release()

    let symbol = library.symbol("getpid") else as message:
        var error = message
        error.release()
        expect(false, "resolve getpid")
        return
    expect(symbol != zero[ptr[void]])

    match library.symbol("__mt_missing_symbol__"):
        Result.failure as payload:
            var error = payload.error
            error.release()
        Result.success:
            expect(false, "missing symbol should fail")
