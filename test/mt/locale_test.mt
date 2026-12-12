## `std/text/locale`: keyed strings, fallback, and the counts that make it visible.
## Run via `mtc test test/mt/`.
##
## The behaviour worth pinning is the *fallback chain*: active locale, then base,
## then the key itself — and that each step is counted.  A lookup that silently
## returns the key is indistinguishable from a translation at the call site, which
## is why the counts exist and why a missing key is not an error.
import std.text.locale as locale

const BASE_TABLE: str = "{\"menu.title\":\"Showcase\",\"hud.score\":\"Score\",\"hud.gems\":\"Gems\"}"
const VI_TABLE: str = "{\"menu.title\":\"Trung bay\",\"hud.score\":\"Diem\"}"


# ── loading ──
@[test]
function test_a_base_locale_answers_its_own_keys() -> void:
    var catalog = locale.create("en")
    defer: catalog.release()
    let added = catalog.add_locale("en", BASE_TABLE)
    expect(added >= 0, "the table parsed")
    let text = catalog.text("menu.title")
    expect(text == "Showcase", "the base string")
    expect_eq(catalog.misses, 0, "no miss")
    expect_eq(catalog.fallbacks, 0, "no fallback")


@[test]
function test_malformed_json_adds_nothing() -> void:
    var catalog = locale.create("en")
    defer: catalog.release()
    expect_eq(catalog.add_locale("xx", "{not json"), -1, "garbage is rejected")
    expect_eq(catalog.add_locale("xx", "[1,2,3]"), -1, "an array is not a table")


@[test]
function test_switching_to_an_unknown_locale_fails() -> void:
    var catalog = locale.create("en")
    defer: catalog.release()
    let _ = catalog.add_locale("en", BASE_TABLE)
    expect(not catalog.set_locale("de"), "never added")
    expect(catalog.set_locale("en"), "added")
    expect(catalog.active_code() == "en", "the active code")


# ── the fallback chain ──
@[test]
function test_a_translated_key_uses_the_active_locale() -> void:
    var catalog = locale.create("en")
    defer: catalog.release()
    let _ = catalog.add_locale("en", BASE_TABLE)
    let _ = catalog.add_locale("vi", VI_TABLE)
    expect(catalog.set_locale("vi"), "switched")
    expect(catalog.text("menu.title") == "Trung bay", "the vietnamese string")
    expect_eq(catalog.fallbacks, 0, "translated, so no fallback")


@[test]
function test_an_untranslated_key_falls_back_to_the_base() -> void:
    ## The 90%-translated catalogue: one missing key must not blank the HUD.
    var catalog = locale.create("en")
    defer: catalog.release()
    let _ = catalog.add_locale("en", BASE_TABLE)
    let _ = catalog.add_locale("vi", VI_TABLE)
    let _ = catalog.set_locale("vi")
    expect(catalog.text("hud.gems") == "Gems", "fell back to English")
    expect_eq(catalog.fallbacks, 1, "the fallback was counted")
    expect_eq(catalog.misses, 0, "and it was not a miss")


@[test]
function test_a_key_in_no_locale_returns_itself_and_counts() -> void:
    ## A placeholder is visible on screen; an empty string looks like a layout bug.
    var catalog = locale.create("en")
    defer: catalog.release()
    let _ = catalog.add_locale("en", BASE_TABLE)
    let placeholder = catalog.text("no.such.key")
    expect(placeholder == "no.such.key", "the key is the placeholder")
    expect_eq(catalog.misses, 1, "the miss was counted")
    expect_eq(catalog.fallbacks, 0, "a miss is not a fallback")


@[test]
function test_has_reports_the_active_locale_only() -> void:
    ## `has` is the completeness check a gate makes: it must not be satisfied by the
    ## base locale's string.
    var catalog = locale.create("en")
    defer: catalog.release()
    let _ = catalog.add_locale("en", BASE_TABLE)
    let _ = catalog.add_locale("vi", VI_TABLE)
    let _ = catalog.set_locale("vi")
    expect(catalog.has("menu.title"), "translated")
    expect(not catalog.has("hud.gems"), "only in the base locale")


@[test]
function test_reset_counts_clears_both() -> void:
    var catalog = locale.create("en")
    defer: catalog.release()
    let _ = catalog.add_locale("en", BASE_TABLE)
    let _ = catalog.text("nope")
    expect_eq(catalog.misses, 1)
    catalog.reset_counts()
    expect_eq(catalog.misses, 0)
    expect_eq(catalog.fallbacks, 0)


@[test]
function test_a_catalog_with_no_locale_answers_with_keys() -> void:
    ## `create` makes an empty base locale, so a lookup before any table loads is a
    ## miss rather than a crash.
    var catalog = locale.create("en")
    defer: catalog.release()
    expect(catalog.text("anything") == "anything", "the key")
    expect_eq(catalog.misses, 1)


# ── number formatting ──
@[test]
function test_number_grouping_uses_the_locale_separator() -> void:
    ## `1,234` is English, `1.234` is German.  The separator is the one thing a
    ## number needs from a locale.
    var english = locale.format_number(1234567, ',')
    defer: english.release()
    expect(english.as_str() == "1,234,567", "commas")
    var german = locale.format_number(1234567, '.')
    defer: german.release()
    expect(german.as_str() == "1.234.567", "dots")


@[test]
function test_number_grouping_handles_small_and_negative_values() -> void:
    var small = locale.format_number(42, ',')
    defer: small.release()
    expect(small.as_str() == "42", "no separator below four digits")
    var negative = locale.format_number(-1234, ',')
    defer: negative.release()
    expect(negative.as_str() == "-1,234", "the sign stays outside the grouping")
    var zero = locale.format_number(0, ',')
    defer: zero.release()
    expect(zero.as_str() == "0")
