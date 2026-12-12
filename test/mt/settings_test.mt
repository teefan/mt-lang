## Settings persistence through `world/level`: defaults, clamping, and a round
## trip.  Run via `mtc test test/mt/`.
import std.fs as fs
import std.world.level as level
import std.world.settings as settings

const ROUNDTRIP_PATH: str = "tmp/settings_roundtrip.save"
const CLAMP_PATH: str = "tmp/settings_clamp.save"
const MISSING_PATH: str = "tmp/settings_missing.save"


function ensure_tmp() -> void:
    if fs.is_directory("tmp"):
        return
    match fs.create_directories("tmp"):
        Result.failure as failure_payload:
            var error = failure_payload.error
            error.release()
            expect(false, "could not create tmp/")
        Result.success:
            pass


@[test]
function test_defaults_are_neutral() -> void:
    let value = settings.defaults()
    expect(value.music, "music on by default")
    expect(value.shake, "shake on by default")
    expect(not value.fullscreen, "windowed by default")
    expect_eq(value.volume, 70)
    expect_eq(value.name_len, 0)
    expect_eq(value.locale_len, 0)
    expect_eq(int<-value.name_view().len, 0)
    expect_eq(int<-value.locale_view().len, 0)


@[test]
function test_settings_round_trip() -> void:
    ensure_tmp()
    let _ = fs.remove(ROUNDTRIP_PATH)
    var value = settings.defaults()
    value.music = false
    value.shake = false
    value.fullscreen = true
    value.volume = 35
    value.set_name("Milk Tea")
    value.set_locale("vi")
    match settings.save(ROUNDTRIP_PATH, value):
        Result.failure:
            expect(false, "save failed")
        Result.success:
            pass
    match settings.load(ROUNDTRIP_PATH):
        Result.failure:
            expect(false, "load failed")
        Result.success as ok:
            let loaded = ok.value
            expect(not loaded.music, "music restored")
            expect(not loaded.shake, "shake restored")
            expect(loaded.fullscreen, "fullscreen restored")
            expect_eq(loaded.volume, 35)
            # The strings are byte arrays in the record; compare them through the
            # same borrowed views a caller uses.
            expect(loaded.name_view().equal("Milk Tea"), "name restored")
            expect(loaded.locale_view().equal("vi"), "locale restored")
    let _ = fs.remove(ROUNDTRIP_PATH)


@[test]
function test_clamp_bounds_every_field() -> void:
    var value = settings.defaults()
    value.volume = -20
    value.clamp()
    expect_eq(value.volume, 0)
    value.volume = 250
    value.clamp()
    expect_eq(value.volume, 100)
    # A length read from a file is not trusted just because the checksum passed:
    # both directions are clamped, and the borrowed view stays inside the array.
    value.name_len = settings.NAME_CAPACITY + 7
    value.locale_len = settings.LOCALE_CAPACITY + 3
    value.clamp()
    expect_eq(value.name_len, settings.NAME_CAPACITY)
    expect_eq(value.locale_len, settings.LOCALE_CAPACITY)
    expect_eq(int<-value.name_view().len, settings.NAME_CAPACITY)
    value.name_len = -4
    value.locale_len = -2
    value.clamp()
    expect_eq(value.name_len, 0)
    expect_eq(value.locale_len, 0)


@[test]
function test_save_clamps_without_mutating_the_caller() -> void:
    ensure_tmp()
    let _ = fs.remove(CLAMP_PATH)
    var value = settings.defaults()
    value.volume = 200
    value.set_name("Milk")
    # A length past the array is the case `clamp` exists for; `set_name` itself
    # already truncates, so set the field directly here.
    value.name_len = settings.NAME_CAPACITY + 8
    match settings.save(CLAMP_PATH, value):
        Result.failure:
            expect(false, "save failed")
        Result.success:
            pass
    # The page may keep showing the value it had; only the file is clamped.
    expect_eq(value.volume, 200)
    expect_eq(value.name_len, settings.NAME_CAPACITY + 8)
    match settings.load(CLAMP_PATH):
        Result.failure:
            expect(false, "load failed")
        Result.success as ok:
            expect_eq(ok.value.volume, 100)
            expect_eq(ok.value.name_len, settings.NAME_CAPACITY)
    let _ = fs.remove(CLAMP_PATH)


@[test]
function test_missing_file_is_io() -> void:
    ensure_tmp()
    let _ = fs.remove(MISSING_PATH)
    match settings.load(MISSING_PATH):
        Result.failure as failure_payload:
            expect(failure_payload.error == level.LoadError.io, "a missing settings file is io")
        Result.success:
            expect(false, "a missing settings file cannot load")
