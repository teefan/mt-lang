## In-language tests for the agent-facing `mtc docs` and `mtc examples`
## retrieval surface.  Run with `mtc test projects/mtc`.

import std.path as path_ops
import std.string as string
import std.vec as vec

import mtc.docs_app as docs_app
import mtc.docs_cli as docs_cli
import mtc.main.std_cli as std_cli


@[test]
function test_slugify_title() -> void:
    var empty = docs_cli.slugify_title("")
    defer: empty.release()
    expect_eq(empty.as_str(), "")

    var match_slug = docs_cli.slugify_title("Match")
    defer: match_slug.release()
    expect_eq(match_slug.as_str(), "match")

    var parallel_slug = docs_cli.slugify_title("Parallel For (data-parallel)")
    defer: parallel_slug.release()
    expect_eq(parallel_slug.as_str(), "parallel-for-data-parallel")

    var backticks = docs_cli.slugify_title("`const function`")
    defer: backticks.release()
    expect_eq(backticks.as_str(), "const-function")


@[test]
function test_parse_topics_skips_fences_and_builds_preface() -> void:
    let source = <<-MD
        # Manual

        Intro.

        ## 1. First Topic

        Body.

        ```mt
        ## not a heading
        ```

        ### 1.1 Sub Topic

        More.

        ## 2. Second

        End.
        MD

    var topics = docs_cli.parse_topics(source)
    defer: docs_cli.release_topics(ref_of(topics))
    expect(topics.len() == 4)

    let preface = topics.get(0) else:
        expect(false, "missing preface")
        return
    expect_eq(unsafe: read(preface).slug.as_str(), "preface")

    let first = topics.get(1) else:
        expect(false, "missing first topic")
        return
    expect_eq(unsafe: read(first).slug.as_str(), "first-topic")
    expect_eq(unsafe: read(first).number.as_str(), "1")
    expect_eq(unsafe: read(first).title.as_str(), "First Topic")

    let sub = topics.get(2) else:
        expect(false, "missing sub topic")
        return
    expect_eq(unsafe: read(sub).slug.as_str(), "sub-topic")
    expect_eq(unsafe: read(sub).number.as_str(), "1.1")
    expect(unsafe: read(sub).level == 3)

    let second = topics.get(3) else:
        expect(false, "missing second topic")
        return
    expect_eq(unsafe: read(second).slug.as_str(), "second")

    match docs_cli.find_topic(ref_of(topics), "1.1"):
        Option.some as found:
            expect(found.value == 2)
        Option.none:
            expect(false, "section number did not resolve")
    match docs_cli.find_topic(ref_of(topics), "Second"):
        Option.some as found:
            expect(found.value == 3)
        Option.none:
            expect(false, "slugified title did not resolve")
    match docs_cli.find_topic(ref_of(topics), "nope"):
        Option.some:
            expect(false, "unknown topic resolved")
        Option.none:
            pass


@[test]
function test_collect_topic_matches_attributes_the_deepest_topic() -> void:
    let source = <<-MD
        # Manual

        Intro needle one.

        ## 1. First

        needle two
        needle three

        ### 1.1 Sub

        needle four

        ## 2. Second

        no hit
        MD

    var topics = docs_cli.parse_topics(source)
    defer: docs_cli.release_topics(ref_of(topics))
    var matches = docs_cli.collect_topic_matches(ref_of(topics), source, "needle")
    defer: matches.release()
    expect(matches.len() == 3)

    let preface = matches.get(0) else:
        expect(false, "missing preface match")
        return
    expect(unsafe: read(preface).topic_index == 0)
    expect(unsafe: read(preface).count == 1)

    let first = matches.get(1) else:
        expect(false, "missing first-topic matches")
        return
    expect(unsafe: read(first).topic_index == 1)
    expect(unsafe: read(first).count == 2)

    let sub = matches.get(2) else:
        expect(false, "missing sub-topic match")
        return
    expect(unsafe: read(sub).topic_index == 2)
    expect(unsafe: read(sub).count == 1)


@[test]
function test_parse_examples_sections() -> void:
    let source = <<-MT
        # =============================================================================
        # 1  Alpha
        # =============================================================================

        function alpha() -> int:
            return 1

        # =============================================================================
        # 1b  Beta Topic
        # =============================================================================

        function beta() -> int:
            return 2
        MT

    var sections = docs_cli.parse_examples(source)
    defer: docs_cli.release_examples(ref_of(sections))
    expect(sections.len() == 2)

    let first = sections.get(0) else:
        expect(false, "missing first section")
        return
    expect_eq(unsafe: read(first).id.as_str(), "1")
    expect_eq(unsafe: read(first).slug.as_str(), "alpha")

    let second = sections.get(1) else:
        expect(false, "missing second section")
        return
    expect_eq(unsafe: read(second).id.as_str(), "1b")
    expect_eq(unsafe: read(second).slug.as_str(), "beta-topic")

    let second_body = source.slice(
        unsafe: read(second).start_byte, unsafe: read(second).end_byte - unsafe: read(second).start_byte
    )
    expect(second_body.contains_substring("function beta"))
    expect(not second_body.contains_substring("function alpha"))

    match docs_cli.find_example(ref_of(sections), "1b"):
        Option.some as found:
            expect(found.value == 1)
        Option.none:
            expect(false, "example id did not resolve")
    match docs_cli.find_example(ref_of(sections), "beta-topic"):
        Option.some as found:
            expect(found.value == 1)
        Option.none:
            expect(false, "example slug did not resolve")


@[test]
function test_declaration_signature_includes_multiline_parameters() -> void:
    let source = <<-MT
        extending Vec[T]:
            public function binary_search_by(
                target: ptr[T],
                comparator: proc(left: ptr[T], right: ptr[T]) -> int,
            ) -> Option[ptr_uint]:
                return Option[ptr_uint].none
        MT

    var declarations = docs_app.extract_declarations(source)
    defer: docs_app.release_declarations(ref_of(declarations))
    expect(declarations.len() == 1)

    let entry = declarations.get(0) else:
        expect(false, "missing declaration")
        return
    let declaration = unsafe: read(entry)
    expect_eq(declaration.name.as_str(), "Vec.binary_search_by")

    var signature = std_cli.declaration_signature(source, declaration)
    defer: signature.release()
    expect(signature.as_str().contains_substring("comparator: proc("))
    expect(signature.as_str().contains_substring(") -> Option[ptr_uint]:"))
    expect(not signature.as_str().contains_substring("return"))


@[test]
function test_std_resolve_accepts_std_prefix() -> void:
    # Show/doc names are relative to std/, but imports spell the package prefix;
    # accept both `vec` and `std.vec` / `std/vec`.
    var dotted = std_cli.std_resolve_module("std", "std.vec").unwrap()
    defer: dotted.release()
    expect_eq(path_ops.basename(dotted.as_str()), "vec.mt")

    var slashed = std_cli.std_resolve_module("std", "std/vec").unwrap()
    defer: slashed.release()
    expect_eq(path_ops.basename(slashed.as_str()), "vec.mt")

    var plain = std_cli.std_resolve_module("std", "vec").unwrap()
    defer: plain.release()
    expect_eq(path_ops.basename(plain.as_str()), "vec.mt")


@[test]
function test_doc_declarations_record_visibility_and_include_struct_fields() -> void:
    let actual_source = <<-MT
        public struct Exit:
            code: int
            reason: str

        private struct Hidden:
            value: int

        function helper() -> int:
            return 1

        public function visible() -> int:
            return 2
    MT
    var declarations = docs_app.extract_declarations(actual_source)
    defer: docs_app.release_declarations(ref_of(declarations))
    expect_eq(int<-declarations.len(), 4)

    var found_exit = false
    var found_hidden = false
    var found_helper = false
    var found_visible = false
    var i: ptr_uint = 0
    while i < declarations.len():
        let entry = declarations.get(i) else:
            break
        let declaration = unsafe: read(entry)
        if declaration.name.as_str() == "Exit":
            found_exit = true
            expect(declaration.is_public)
            var signature = std_cli.declaration_signature(actual_source, declaration)
            defer: signature.release()
            expect(signature.as_str().contains_substring("    code: int"))
            expect(signature.as_str().contains_substring("    reason: str"))
        else if declaration.name.as_str() == "Hidden":
            found_hidden = true
            expect(not declaration.is_public)
        else if declaration.name.as_str() == "helper":
            found_helper = true
            expect(not declaration.is_public)
        else if declaration.name.as_str() == "visible":
            found_visible = true
            expect(declaration.is_public)
        i += 1
    expect(found_exit)
    expect(found_hidden)
    expect(found_helper)
    expect(found_visible)


@[test]
function test_doc_declarations_include_enum_members_and_hide_private_methods() -> void:
    let source = <<-MT
        private struct Hidden:
            x: int

        extending Hidden:
            public editable function release() -> void:
                let _ = this

        public enum Mode: ubyte
            low = 0
            high = 1
    MT
    var declarations = docs_app.extract_declarations(source)
    defer: docs_app.release_declarations(ref_of(declarations))
    expect_eq(int<-declarations.len(), 3)

    var found_struct = false
    var found_method = false
    var found_enum = false
    var i: ptr_uint = 0
    while i < declarations.len():
        let entry = declarations.get(i) else:
            break
        let declaration = unsafe: read(entry)
        if declaration.name.as_str() == "Hidden":
            found_struct = true
            expect(not declaration.is_public)
        else if declaration.name.as_str() == "Hidden.release":
            found_method = true
            expect(not declaration.is_public)
        else if declaration.name.as_str() == "Mode":
            found_enum = true
            expect(declaration.is_public)
            var signature = std_cli.declaration_signature(source, declaration)
            defer: signature.release()
            expect(signature.as_str().contains_substring("    low = 0"))
            expect(signature.as_str().contains_substring("    high = 1"))
        i += 1
    expect(found_struct)
    expect(found_method)
    expect(found_enum)
