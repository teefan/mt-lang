## Player settings: a small POD record persisted through `world/level`.
##
## Settings are separate from a save slot on purpose: resetting a save must not
## reset the volume, and a game may ship several saves under one set of
## preferences.  `world/level` supplies the versioned, checksummed, atomic write;
## this module defines the record and the boundary rules.
##
## **Fixed byte arrays, not `str`.**  `std.serialize` packs POD only, which is the
## deliberate rule that keeps behaviour out of a save file.  A `str` is a
## pointer and cannot be written; a length plus `array[ubyte, N]` can, and it
## round-trips byte-for-byte.
##
## **`clamp` is the boundary.**  A checksum proves the bytes were not corrupted
## in transit, not that they describe a valid value.  A length field can still be
## out of range, so every load and every save passes through the clamp rather
## than trusting the record.
import std.world.level as level

## Byte budget for the player name and the locale code.  A name longer than this
## is truncated on save, and a field that stores it should use the same budget.
public const NAME_CAPACITY: int = 32
public const LOCALE_CAPACITY: int = 8

## The persisted settings.
##
## The volume is 0..100 rather than a float: a settings file should not depend on
## a float's exact representation for "the same" volume, and the mixer takes the
## normalized value at the call site.
@[packed]
@[serializable]
public struct Settings:
    music: bool
    shake: bool
    fullscreen: bool
    volume: int
    name: array[ubyte, NAME_CAPACITY]
    name_len: int
    locale: array[ubyte, LOCALE_CAPACITY]
    locale_len: int


## The first-run values.  Empty strings mean "no preference": the game keeps its
## own default locale and empty name rather than being forced into one here.
public function defaults() -> Settings:
    return Settings(
        music = true,
        shake = true,
        fullscreen = false,
        volume = 70,
        name = zero[array[ubyte, NAME_CAPACITY]],
        name_len = 0,
        locale = zero[array[ubyte, LOCALE_CAPACITY]],
        locale_len = 0,
    )


extending Settings:
    ## Replace the name, truncating to `NAME_CAPACITY` bytes.
    public editable function set_name(value: str) -> void:
        this.name_len = 0
        var i: ptr_uint = 0
        while i < value.len and this.name_len < NAME_CAPACITY:
            this.name[i] = value.byte_at(i)
            this.name_len += 1
            i += 1

    ## The name as a borrowed view into this record.
    public function name_view() -> str:
        return unsafe: str(data = ptr[char]<-ptr_of(this.name[0]), len = ptr_uint<-this.name_len)

    ## Replace the locale code, truncating to `LOCALE_CAPACITY` bytes.
    public editable function set_locale(value: str) -> void:
        this.locale_len = 0
        var i: ptr_uint = 0
        while i < value.len and this.locale_len < LOCALE_CAPACITY:
            this.locale[i] = value.byte_at(i)
            this.locale_len += 1
            i += 1

    ## The locale code as a borrowed view into this record.
    public function locale_view() -> str:
        return unsafe: str(data = ptr[char]<-ptr_of(this.locale[0]), len = ptr_uint<-this.locale_len)

    ## Bring every field into range.  Called after every load and before every
    ## save so an out-of-range value cannot survive a round trip.
    public editable function clamp() -> void:
        if this.volume < 0:
            this.volume = 0
        if this.volume > 100:
            this.volume = 100
        if this.name_len < 0:
            this.name_len = 0
        if this.name_len > NAME_CAPACITY:
            this.name_len = NAME_CAPACITY
        if this.locale_len < 0:
            this.locale_len = 0
        if this.locale_len > LOCALE_CAPACITY:
            this.locale_len = LOCALE_CAPACITY


## Write `value` to `path`, clamped first.
##
## The record is copied so the caller's live values are not mutated by a save;
## a page that shows "volume 200" keeps showing it, while the file stores 100.
public function save(path: str, value: Settings) -> Result[bool, level.LoadError]:
    var copy = value
    copy.clamp()
    return level.save(path, ref_of(copy))


## Read `path` and clamp the result.  A missing or incompatible file is the
## caller's decision: use `defaults` when it wants first-run behaviour.
public function load(path: str) -> Result[Settings, level.LoadError]:
    match level.load[Settings](path):
        Result.failure as failure_payload:
            return Result[Settings, level.LoadError].failure(error = failure_payload.error)
        Result.success as ok:
            var value = ok.value
            value.clamp()
            return Result[Settings, level.LoadError].success(value = value)
