## gitignore-style rule parsing and matching for `mtc pack`.
##
## A `Rules` list holds the patterns of one source in file order.  A path is
## decided by the last rule that matches it in the highest-precedence list that
## has a match — git's "last matching pattern decides", one list per source.

import std.str as str
import std.string as string
import std.vec as vec

import mtc.strings as strings

## One parsed ignore pattern.  `pattern` and `base` are views into the
## `Rules.text` pool that owns them, so a rule copies by value.
public struct Rule:
    ## Written with a leading `!`: re-includes instead of excluding.
    negated: bool
    ## Written with a trailing `/`: selects directories only.
    dir_only: bool
    ## Contains a separator: matched against the path relative to `base`.
    ## A bare name matches at any depth below `base`.
    anchored: bool
    pattern: str
    ## Directory holding the ignore file, relative to the walk's rule origin.
    base: str

## Parsed rules plus the pool owning their text.  Shallow copies share both
## vectors, so only the creator releases.
public struct Rules:
    rules: vec.Vec[Rule]
    text: vec.Vec[string.String]

## The verdict of one list for one path.
public enum Decision: int
    undecided = 0
    ## The deciding rule was negated: the path is re-included.
    include = 1
    ## The deciding rule was not negated: the path is excluded.
    exclude = 2

## Up to three byte runs compared as one text, so a pattern can be matched
## against `dir + "/" + name` without building the joined path.
public struct MatchText:
    a: str
    b: str
    c: str


extending Rules:
    public static function create() -> Rules:
        return Rules(rules = vec.Vec[Rule].create(), text = vec.Vec[string.String].create())

    public function len() -> ptr_uint:
        return this.rules.len()

    public function is_empty() -> bool:
        return this.rules.len() == 0

    public editable function release() -> void:
        release_strings(ref_of(this.text))
        this.rules.release()

    ## Parse one ignore-file line and append its rule.  Blank lines and
    ## comments are skipped; `line` and `base` are copied.
    public editable function add_line(line: str, base: str) -> void:
        this.append_rule(line, this.intern(base))

    ## Add one rule per line of an ignore file.  A trailing `\r` is dropped;
    ## `base` is the file's directory relative to the rule origin.
    public editable function add_lines(text: str, base: str) -> void:
        let pooled = this.intern(base)
        var lines = strings.split_lines(text)
        defer: lines.release()
        var index: ptr_uint = 0
        while index < lines.len():
            var line = lines.as_span()[index]
            if line.len > 0 and line.byte_at(line.len - 1) == 13:
                line = line.slice(0, line.len - 1)
            this.append_rule(line, pooled)
            index += 1

    ## Copy `value` into the pool and return a view of the copy.
    editable function intern(value: str) -> str:
        this.text.push(string.String.from_str(value))
        return this.view_last()

    ## `base` must already be pooled.
    editable function append_rule(line: str, base: str) -> void:
        var owned = string.String.create()
        let rule = parse_line(line, ref_of(owned)) else:
            owned.release()
            return
        this.text.push(owned)
        this.rules.push(
            Rule(
                negated = rule.negated,
                dir_only = rule.dir_only,
                anchored = rule.anchored,
                pattern = this.view_last(),
                base = base,
            ),
        )

    function view_last() -> str:
        let last = this.text.last() else:
            return ""
        return unsafe: read(last).as_str()


extending MatchText:
    public function len() -> ptr_uint:
        return this.a.len + this.b.len + this.c.len

    ## The byte at `index`; callers keep `index` below `len()`.
    public function at(index: ptr_uint) -> ubyte:
        if index < this.a.len:
            return this.a.byte_at(index)
        let b_index = index - this.a.len
        if b_index < this.b.len:
            return this.b.byte_at(b_index)
        return this.c.byte_at(index - this.a.len - this.b.len)


## Release every string in `values`, then the vector.
public function release_strings(values: ref[vec.Vec[string.String]]) -> void:
    var index: ptr_uint = 0
    while index < values.len():
        let value = values.get(index) else:
            break
        unsafe: read(value).release()
        index += 1
    values.release()


## Parse one ignore-file line into `normalized`, which receives the normalized
## pattern, and return the rule borrowing it — or none for a blank line or a
## comment.  Leading `!`, a leading `/` and a trailing `/` are consumed into
## the flags and `\x` escapes are unfolded.
function parse_line(line: str, normalized: ref[string.String]) -> Option[Rule]:
    var start: ptr_uint = 0
    var end = line.len
    # Trailing spaces are not significant unless a backslash quotes them.
    while end > 0 and line.byte_at(end - 1) == 32 and (end < 2 or line.byte_at(end - 2) != 92):
        end -= 1
    if end == 0 or line.byte_at(start) == 35:
        return Option[Rule].none

    var negated = false
    if line.byte_at(start) == 33:
        negated = true
        start += 1
    # A leading separator anchors the pattern at the ignore file's directory.
    var anchored = false
    if start < end and line.byte_at(start) == 47:
        anchored = true
        start += 1

    var index = start
    while index < end:
        let value = line.byte_at(index)
        if value == 92 and index + 1 < end:
            index += 1
            normalized.push_byte(line.byte_at(index))
        else:
            normalized.push_byte(value)
        index += 1

    var dir_only = false
    if normalized.len() > 0 and normalized.as_str().byte_at(normalized.len() - 1) == 47:
        dir_only = true
        normalized.truncate(normalized.len() - 1)
    if normalized.is_empty():
        return Option[Rule].none
    return Option[Rule].some(value = Rule(
        negated = negated,
        dir_only = dir_only,
        anchored = anchored or normalized.contains_substring("/"),
        pattern = normalized.as_str(),
        base = "",
    ))


## The last matching rule decides; `undecided` when no rule matches.
public function decide(rules: Rules, dir: str, name: str, is_dir: bool) -> Decision:
    let items = rules.rules.as_span()
    var index = items.len
    while index > 0:
        index -= 1
        let rule = items[index]
        if rule_matches(rule, dir, name, is_dir):
            if rule.negated:
                return Decision.include
            return Decision.exclude
    return Decision.undecided


## `rules` overrides `current` only when one of its rules matches.
public function redecide(current: Decision, rules: Rules, dir: str, name: str, is_dir: bool) -> Decision:
    let decided = decide(rules, dir, name, is_dir)
    if decided == Decision.undecided:
        return current
    return decided


## Whether an `--include` list selects the path: its last matching pattern is
## not negated.  The list has the opposite polarity of an ignore list, so the
## verdict that means "excluded" there means "kept" here.
public function forces(rules: Rules, dir: str, name: str, is_dir: bool) -> bool:
    return decide(rules, dir, name, is_dir) == Decision.exclude


## Whether `rule` selects the entry `name` inside directory `dir`.  `dir` and
## the rule's `base` are relative to the same origin, and a rule never reaches
## outside its own `base`.
public function rule_matches(rule: Rule, dir: str, name: str, is_dir: bool) -> bool:
    if rule.dir_only and not is_dir:
        return false
    let tail = dir_tail(dir, rule.base) else:
        return false
    if not rule.anchored or tail.len == 0:
        return wildmatch(rule.pattern, MatchText(a = name, b = "", c = ""))
    return wildmatch(rule.pattern, MatchText(a = tail, b = "/", c = name))


## The part of `dir` below `base`, or none when `dir` is not inside `base`.
function dir_tail(dir: str, base: str) -> Option[str]:
    if base.len == 0:
        return Option[str].some(value = dir)
    if dir.equal(base):
        return Option[str].some(value = "")
    if not dir.starts_with(base) or dir.byte_at(base.len) != 47:
        return Option[str].none
    return Option[str].some(value = dir.slice(base.len + 1, dir.len - base.len - 1))


## Shell glob with gitignore's `**`: `*`, `?` and `[...]` never match `/`,
## `**` matches across separators, and `**/` also matches zero directories.
public function wildmatch(pattern: str, text: MatchText) -> bool:
    return match_from(pattern, 0, text, 0)


function match_from(pattern: str, start: ptr_uint, text: MatchText, offset: ptr_uint) -> bool:
    var p = start
    var t = offset
    while p < pattern.len:
        let value = pattern.byte_at(p)
        if value == 42:
            return match_star(pattern, p, text, t)
        if value == 63:
            if t >= text.len() or text.at(t) == 47:
                return false
            p += 1
            t += 1
            continue
        if value == 91:
            let stop = class_end(pattern, p)
            if stop > p:
                if t >= text.len() or text.at(t) == 47:
                    return false
                if not class_matches(pattern, p, stop, text.at(t)):
                    return false
                p = stop + 1
                t += 1
                continue
            # An unterminated class is a literal `[`.
        if t >= text.len() or text.at(t) != value:
            return false
        p += 1
        t += 1
    return t == text.len()


function match_star(pattern: str, star: ptr_uint, text: MatchText, offset: ptr_uint) -> bool:
    let doubled = byte_or_zero(pattern, star + 1) == 42
    if doubled and byte_or_zero(pattern, star + 2) == 47:
        # `**/` matches zero directories, or one directory and then itself.
        if match_from(pattern, star + 3, text, offset):
            return true
        var index = offset
        while index < text.len():
            if text.at(index) == 47 and match_from(pattern, star, text, index + 1):
                return true
            index += 1
        return false
    if doubled:
        # `**` matches anything, separators included.
        var index = offset
        while index <= text.len():
            if match_from(pattern, star + 2, text, index):
                return true
            index += 1
        return false
    # `*` matches a run of bytes without a separator.
    var index = offset
    while true:
        if match_from(pattern, star + 1, text, index):
            return true
        if index >= text.len() or text.at(index) == 47:
            return false
        index += 1


function byte_or_zero(text: str, index: ptr_uint) -> ubyte:
    if index >= text.len:
        return 0
    return text.byte_at(index)


## The index of the `]` closing the class that opens at `bracket`, or
## `bracket` when the class is unterminated.  A `]` right after the bracket is
## a member.
function class_end(pattern: str, bracket: ptr_uint) -> ptr_uint:
    var index = bracket + 1
    let first = byte_or_zero(pattern, index)
    if first == 33 or first == 94:
        index += 1
    if byte_or_zero(pattern, index) == 93:
        index += 1
    while index < pattern.len:
        if pattern.byte_at(index) == 93:
            return index
        index += 1
    return bracket


## Whether the class `pattern[bracket..stop]` selects `value`; `!` or `^`
## after the bracket negates it and `a-z` is a range.
function class_matches(pattern: str, bracket: ptr_uint, stop: ptr_uint, value: ubyte) -> bool:
    var index = bracket + 1
    var negated = false
    let first = pattern.byte_at(index)
    if first == 33 or first == 94:
        negated = true
        index += 1
    var found = false
    while index < stop:
        let low = pattern.byte_at(index)
        if index + 2 < stop and pattern.byte_at(index + 1) == 45:
            if value >= low and value <= pattern.byte_at(index + 2):
                found = true
            index += 3
            continue
        if low == value:
            found = true
        index += 1
    return found != negated
