## Localization: a keyed string table, with the fallback made visible.
##
## A game's text is the one part of it that has to be authored in several languages
## at once, and the failure mode is silent: a key that is missing from one locale
## draws as the *key* (or as nothing) in that language only, and nobody notices
## until a player does.
##
## So a `Catalog` records every lookup that fell back, and `misses()` is the number
## of keys that resolved in no locale at all.  A gate can require zero; a
## development build can draw them in red.  That report is the module's reason to
## exist — a plain map lookup has the same behaviour and no way to notice.
##
## **A catalog is data, not code.**  Each locale is a flat JSON object of
## `"key": "text"`, packed beside the game's other assets, so a translator edits a
## file the build already ships and the game needs no per-locale build.
##
## **Fallback is per key, not per locale.**  A catalogue that is 90% translated
## shows 90% translated text and ten English strings, which is strictly better than
## showing ten placeholder keys.  The base locale is the fallback for everything.
##
##   var catalog = locale.create("en")
##   catalog.add_locale("vi", json_text)
##   catalog.set_locale("vi")
##   let title = catalog.text("menu.title")     # falls back to "en" if untranslated
##   if catalog.misses() > 0: warn(...)
import std.json as json
import std.str
import std.string as string
import std.vec as vec

## One locale: a code (`en`, `vi`) and its keyed strings.
public struct Locale:
    code: string.String
    keys: vec.Vec[string.String]
    values: vec.Vec[string.String]

## The two-letter code this locale answers to.
## Keys, parallel to `values`.
## Translated strings.

extending Locale:
    public editable function release() -> void:
        this.code.release()
        var i: ptr_uint = 0
        while i < this.keys.len():
            let key = this.keys.get(i) else:
                break
            unsafe: read(key).release()
            let value = this.values.get(i) else:
                break
            unsafe: read(value).release()
            i += 1
        this.keys.release()
        this.values.release()

    public function text(key: str) -> Option[str]:
        ## The string for `key`, or none when this locale does not have it.
        var i: ptr_uint = 0
        while i < this.keys.len():
            let key_ptr = this.keys.get(i) else:
                break
            if unsafe: read(key_ptr).as_str().equal(key):
                let value_ptr = this.values.get(i) else:
                    return Option[str].none
                return Option[str].some(value = unsafe: read(value_ptr).as_str())
            i += 1
        return Option[str].none

## Every locale plus the bookkeeping a missing key needs.
public struct Catalog:
    locales: vec.Vec[Locale]
    ## The code every miss falls back to.  Stored by code rather than by index
    ## because `create` runs before any table has been loaded: a catalog does not
    ## pre-create an empty locale, or adding the real base table would add a
    ## *second* locale with the same code and the first would stay active.
    base_code: string.String
    ## The locale lookups start from, or -1 until one is added or selected.
    active: int
    ## The loaded base locale, or -1 until it is added.
    base: int
    ## Lookups that fell back to the base locale since the last reset.
    fallbacks: int
    ## Lookups that resolved in no locale, and returned the key itself.
    misses: int

## All loaded locales, in add order.
## The base locale's code.
## Index into `locales`.
## Index into `locales`.
## Reset by `reset_counts`.
## Reset by `reset_counts`.

## A catalog whose base locale is `base_code`.  Nothing is loaded yet: the base is
## identified by code, and `add_locale` binds it.
public function create(base_code: str) -> Catalog:
    return Catalog(
        locales = vec.Vec[Locale].create(),
        base_code = string.String.from_str(base_code),
        active = -1,
        base = -1,
        fallbacks = 0,
        misses = 0
    )

extending Catalog:
    public editable function add_locale(code: str, table_json: str) -> int:
        ## Add a locale from a flat JSON object of `"key": "text"`.
        ##
        ## An empty `table_json` adds the locale with no strings, which is what
        ## `create` does for the base code before the real table arrives.  Returns
        ## the new locale's index, or -1 when the JSON is not an object.
        var locale_index = int<-this.locales.len()
        var entry = Locale(
            code = string.String.from_str(code),
            keys = vec.Vec[string.String].create(),
            values = vec.Vec[string.String].create()
        )
        if table_json.len > 0:
            var root: json.Value
            match json.parse(table_json):
                Result.failure:
                    entry.release()
                    return -1
                Result.success as ok:
                    root = ok.value
            defer:
                json.release_value(root)
            let obj_ptr = root.as_object() else:
                entry.release()
                return -1
            let obj = obj_ptr
            var i: ptr_uint = 0
            while i < unsafe: read(obj).entries.len():
                let pair = unsafe: read(obj).entries.get(i) else:
                    break
                let key_text = unsafe: read(pair).key.as_str()
                let value = unsafe: read(obj).get(key_text) else:
                    i += 1
                    continue
                match unsafe: read(value).as_string():
                    Option.some as text:
                        entry.keys.push(string.String.from_str(key_text))
                        entry.values.push(string.String.from_str(text.value))
                    Option.none:
                        pass
                i += 1
        this.locales.push(entry)
        # The locale that matches the base code becomes the fallback, and the first
        # one added also becomes active so a single-locale game needs no `set_locale`.
        if this.base < 0 and entry.code.as_str().equal(this.base_code.as_str()):
            this.base = locale_index
        if this.active < 0:
            this.active = locale_index
        return locale_index

    public editable function set_locale(code: str) -> bool:
        ## Switch the active locale.  False when `code` was never added.
        var i: ptr_uint = 0
        while i < this.locales.len():
            let entry = this.locales.get(i) else:
                break
            if unsafe: read(entry).code.as_str().equal(code):
                this.active = int<-i
                return true
            i += 1
        return false

    public function active_code() -> str:
        ## The active locale's code, or "" when the catalog is empty.
        if this.active < 0 or ptr_uint<-this.active >= this.locales.len():
            return ""
        let entry = this.locales.get(ptr_uint<-this.active) else:
            return ""
        return unsafe: read(entry).code.as_str()

    public editable function text(key: str) -> str:
        ## The string for `key` in the active locale, falling back to the base
        ## locale and finally to the key itself.
        ##
        ## Returning `key` when nothing matches is deliberate: a placeholder is
        ## visible on screen, where an empty string looks like a layout bug.  The
        ## price is that the key and a real translation are indistinguishable at the
        ## call site, which is why `misses` is counted here.
        if this.active >= 0 and ptr_uint<-this.active < this.locales.len():
            let entry = this.locales.get(ptr_uint<-this.active) else:
                return key
            match unsafe: read(entry).text(key):
                Option.some as found:
                    return found.value
                Option.none:
                    # Counted only when there is a *different* locale to fall back
                    # to: with a single loaded locale a miss is a miss, not a
                    # fallback, and counting both would double-report it.
                    if this.base >= 0 and this.base != this.active:
                        this.fallbacks += 1
        if this.base >= 0 and ptr_uint<-this.base < this.locales.len() and this.base != this.active:
            let entry = this.locales.get(ptr_uint<-this.base) else:
                return key
            match unsafe: read(entry).text(key):
                Option.some as found:
                    return found.value
                Option.none:
                    pass
        this.misses += 1
        return key

    public function has(key: str) -> bool:
        ## True when the active locale itself translates `key`, with no fallback.
        if this.active < 0 or ptr_uint<-this.active >= this.locales.len():
            return false
        let entry = this.locales.get(ptr_uint<-this.active) else:
            return false
        match unsafe: read(entry).text(key):
            Option.some:
                return true
            Option.none:
                return false

    public editable function reset_counts() -> void:
        ## Zero the fallback and miss counters.  A caller resets per frame or per
        ## screen so the count describes what was drawn, not the whole run.
        this.fallbacks = 0
        this.misses = 0

    public editable function release() -> void:
        this.base_code.release()
        var i: ptr_uint = 0
        while i < this.locales.len():
            let entry = this.locales.get(i) else:
                break
            unsafe: read(entry).release()
            i += 1
        this.locales.release()

## A count with a locale's separator style.
##
## The one piece of localization that is not a string table: `1,234` is English,
## `1.234` is German and `1 234` is French.  A game that formats its score in only
## one style has a number that reads wrong everywhere else, which is the same bug
## as an untranslated string and harder to notice.
##
## Returns an owned `String`; the caller releases it.
public function format_number(value: int, group_separator: ubyte) -> string.String:
    var negative = value < 0
    var magnitude = value
    if negative:
        magnitude = -value
    var digits = string.String.create()
    defer:
        digits.release()
    var remaining = magnitude
    var group = 0
    if remaining == 0:
        digits.push_byte(48ub)
    while remaining > 0:
        if group > 0 and group % 3 == 0:
            digits.push_byte(group_separator)
        digits.push_byte(ubyte<-(48 + remaining % 10))
        remaining = remaining / 10
        group += 1
    var result = string.String.create()
    if negative:
        result.push_byte(45ub)
    let reversed = digits.as_str()
    var i = reversed.len
    while i > 0:
        i -= 1
        result.push_byte(reversed.byte_at(i))
    return result
