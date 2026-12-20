## Rendering of a pack: a short preamble, the directory tree, and one block
## per text file, in the XML style (the default) or the Markdown style.

import std.bytes as bytes
import std.fs as fs
import std.path as path_ops
import std.stdio as stdio
import std.str as str
import std.string as string

import mtc.pack.collect as collect

public enum Style: int
    xml = 1
    markdown = 2

## Where a rendered document goes: stdout, or a file opened for writing.
public struct Sink:
    ## Null for stdout.
    stream: stdio.File?
    ## Set by a failed write; the pack is incomplete then.
    failed: bool


## A file extension and the fence language it is usually spelled with.
struct LanguageTag:
    extension: str
    tag: str

const LANGUAGE_TAG_COUNT: ptr_uint = 19

const LANGUAGE_TAGS: array[LanguageTag, 19] = array[LanguageTag, 19](
    LanguageTag(extension = ".mt", tag = "mt"),
    LanguageTag(extension = ".c", tag = "c"),
    LanguageTag(extension = ".h", tag = "c"),
    LanguageTag(extension = ".md", tag = "md"),
    LanguageTag(extension = ".markdown", tag = "markdown"),
    LanguageTag(extension = ".json", tag = "json"),
    LanguageTag(extension = ".toml", tag = "toml"),
    LanguageTag(extension = ".yml", tag = "yaml"),
    LanguageTag(extension = ".yaml", tag = "yaml"),
    LanguageTag(extension = ".sh", tag = "bash"),
    LanguageTag(extension = ".bash", tag = "bash"),
    LanguageTag(extension = ".py", tag = "python"),
    LanguageTag(extension = ".js", tag = "javascript"),
    LanguageTag(extension = ".ts", tag = "typescript"),
    LanguageTag(extension = ".rs", tag = "rust"),
    LanguageTag(extension = ".go", tag = "go"),
    LanguageTag(extension = ".html", tag = "html"),
    LanguageTag(extension = ".css", tag = "css"),
    LanguageTag(extension = ".txt", tag = "text"),
)

const XML_PREAMBLE: str = <<-XML
    This file is a merged representation of the entire codebase, packaged into a single document by `mtc pack`.

    <file_summary>
    This section contains a summary of this file.

    <purpose>
    This file contains a packed representation of a project's source tree. It is meant to be given to an AI assistant or a reviewer as a whole, so the project can be understood and reviewed without browsing the file system.
    </purpose>

    <file_format>
    The content is organized into two sections:
    1. directory_structure: every selected path, indented two spaces per level, with directories ending in a slash
    2. files: one file element per text file, named by its path attribute and holding that file's full content verbatim

    Paths are relative to the project root. A file that is not valid UTF-8 text, or that contains a NUL byte, is listed in the directory structure without a file element.
    </file_format>

    <usage_guidelines>
    - The text inside a file element is the exact content of that file, neither escaped nor modified.
    - A file's content may itself contain file tags; the path attribute is what tells the elements apart.
    </usage_guidelines>

    <notes>
    - Files excluded by ignore rules are not in this document.
    </notes>

    </file_summary>

    XML

const MARKDOWN_PREAMBLE: str = <<-MARKDOWN
    This file is a merged representation of the entire codebase, packaged into a single document by `mtc pack`.

    # File Summary

    ## Purpose
    This file contains a packed representation of a project's source tree. It is meant to be given to an AI assistant or a reviewer as a whole, so the project can be understood and reviewed without browsing the file system.

    ## File Format
    The content is organized into two sections:
    1. Directory Structure: every selected path, indented two spaces per level, with directories ending in a slash
    2. Files: one `## File: path` heading per text file, followed by that file's full content verbatim in a code block

    Paths are relative to the project root. A file that is not valid UTF-8 text, or that contains a NUL byte, is listed in the directory structure without a content block.

    ## Notes
    - Files excluded by ignore rules are not in this document.

    MARKDOWN


extending Sink:
    ## Stdout, with no failed write recorded.
    public static function to_stdout() -> Sink:
        var sink: Sink = zero[Sink]
        return sink

    ## None when the file cannot be opened for writing.
    public static function open(path: str) -> Option[Sink]:
        let stream = stdio.file_open(path, c"wb")
        if stream == null:
            return Option[Sink].none
        return Option[Sink].some(value = Sink(stream = stream, failed = false))

    public editable function write(text: str) -> void:
        if text.len == 0:
            return
        if this.stream == null:
            stdio.print(text)
            return
        unsafe:
            let written = stdio.file_write_bytes(const_ptr[void]<-text.data, 1, text.len, this.stream)
            if written != text.len:
                this.failed = true

    ## Close the file, when there is one.  Returns false when that failed or
    ## an earlier write did.
    public editable function close() -> bool:
        if this.stream == null:
            return not this.failed
        let closed = stdio.file_close(this.stream)
        this.stream = null
        return closed == 0 and not this.failed


## The style named on the command line.
public function style_from_name(name: str) -> Option[Style]:
    if name == "xml":
        return Option[Style].some(value = Style.xml)
    if name == "markdown":
        return Option[Style].some(value = Style.markdown)
    return Option[Style].none


## Write the whole document for `selection`.  Every text file is read again
## and streamed, so memory stays flat whatever the pack size.  Returns false
## when a write failed or a selected file could no longer be read.
public function render(sink: ref[Sink], style: Style, selection: ref[collect.Selection], root: str) -> bool:
    if style == Style.xml:
        sink.write(XML_PREAMBLE)
    else:
        sink.write(MARKDOWN_PREAMBLE)
    render_tree(sink, style, selection)
    return render_files(sink, style, selection, root)


## The directory tree, bare in XML and in a code block in Markdown.
function render_tree(sink: ref[Sink], style: Style, selection: ref[collect.Selection]) -> void:
    var tree = render_tree_text(selection)
    let fence = fence_for(tree.as_str())
    if style == Style.xml:
        sink.write("<directory_structure>\n")
        sink.write(tree.as_str())
        sink.write("</directory_structure>\n\n")
    else:
        sink.write("# Directory Structure\n")
        write_fence(sink, fence)
        sink.write("\n")
        sink.write(tree.as_str())
        write_fence(sink, fence)
        sink.write("\n\n")
    tree.release()


## One line per entry: its name, indented two spaces per path level, with a
## trailing slash for a directory.
function render_tree_text(selection: ref[collect.Selection]) -> string.String:
    var tree = string.String.create()
    var index: ptr_uint = 0
    while index < selection.entries.len():
        let entry = selection.entries.get(index) else:
            break
        let rel = unsafe: read(entry).rel.as_str()
        var depth: ptr_uint = 0
        var name_start: ptr_uint = 0
        var i: ptr_uint = 0
        while i < rel.len:
            if rel.byte_at(i) == 47:
                depth += 1
                name_start = i + 1
            i += 1
        var level: ptr_uint = 0
        while level < depth:
            tree.append("  ")
            level += 1
        tree.append(rel.slice(name_start, rel.len - name_start))
        if unsafe: read(entry).directory:
            tree.push_byte(47)
        tree.push_byte(10)
        index += 1
    return tree


function render_files(sink: ref[Sink], style: Style, selection: ref[collect.Selection], root: str) -> bool:
    if style == Style.xml:
        sink.write("<files>\nThis section contains the contents of the project's files.\n\n")
    else:
        sink.write("# Files\n\n")
    var index: ptr_uint = 0
    while index < selection.entries.len():
        let entry = selection.entries.get(index) else:
            break
        let is_text = unsafe: read(entry).text
        let rel = unsafe: read(entry).rel.as_str()
        if is_text:
            if not render_file(sink, style, root, rel):
                return false
        index += 1
    if style == Style.xml:
        sink.write("</files>\n")
    return not read(sink).failed


## One file's block.  The file was read and classified during the walk; a file
## that changed since is an error rather than a silently empty block.
function render_file(sink: ref[Sink], style: Style, root: str, rel: str) -> bool:
    var absolute = path_ops.join(root, rel)
    defer: absolute.release()
    var content = bytes.Bytes.empty()
    var unreadable = false
    match fs.read_bytes(absolute.as_str()):
        Result.failure as failed:
            var reason = failed.error
            reason.release()
            unreadable = true
        Result.success as payload:
            content = payload.value
    let text = content.as_str() else:
        content.release()
        stdio.print_err("pack: cannot read ")
        stdio.print_err_line(rel)
        return false
    if unreadable:
        stdio.print_err("pack: cannot read ")
        stdio.print_err_line(rel)
        return false
    if style == Style.xml:
        render_xml_file(sink, text, rel)
    else:
        render_markdown_file(sink, text, rel)
    content.release()
    return true


## `<file path="…">` + content + `</file>`.  The content is written verbatim;
## only the path attribute is escaped.
function render_xml_file(sink: ref[Sink], text: str, rel: str) -> void:
    sink.write("<file path=\"")
    var escaped = escape_attribute(rel)
    sink.write(escaped.as_str())
    escaped.release()
    sink.write("\">\n")
    sink.write(text)
    write_closing_newline(sink, text)
    sink.write("</file>\n\n")


## `## File: path` + a fenced block.  The fence is one backtick longer than
## the longest backtick run in the file, so content with fences of its own
## cannot close the block early.
function render_markdown_file(sink: ref[Sink], text: str, rel: str) -> void:
    let fence = fence_for(text)
    sink.write("## File: ")
    sink.write(rel)
    sink.write("\n")
    write_fence(sink, fence)
    let tag = language_tag(rel)
    if tag.len > 0:
        sink.write(tag)
    sink.write("\n")
    sink.write(text)
    write_closing_newline(sink, text)
    write_fence(sink, fence)
    sink.write("\n\n")


## The preamble and the closing line of each block start at column 0, so a
## file that does not end with a newline gets one.
function write_closing_newline(sink: ref[Sink], text: str) -> void:
    if text.len > 0 and text.byte_at(text.len - 1) != 10:
        sink.write("\n")


function write_fence(sink: ref[Sink], fence: ptr_uint) -> void:
    var count: ptr_uint = 0
    while count < fence:
        sink.write("`")
        count += 1


## At least three backticks, and more than any run inside `text`.
function fence_for(text: str) -> ptr_uint:
    var longest: ptr_uint = 0
    var run: ptr_uint = 0
    var index: ptr_uint = 0
    while index < text.len:
        if text.byte_at(index) == 96:
            run += 1
            if run > longest:
                longest = run
        else:
            run = 0
        index += 1
    if longest < 3:
        return 3
    return longest + 1


function escape_attribute(value: str) -> string.String:
    var escaped = string.String.create()
    var index: ptr_uint = 0
    while index < value.len:
        let current = value.byte_at(index)
        if current == 34:
            escaped.append("&quot;")
        else if current == 38:
            escaped.append("&amp;")
        else if current == 60:
            escaped.append("&lt;")
        else if current == 62:
            escaped.append("&gt;")
        else:
            escaped.push_byte(current)
        index += 1
    return escaped


function language_tag(rel: str) -> str:
    let extension = path_ops.extension(rel) else:
        return ""
    var index: ptr_uint = 0
    while index < LANGUAGE_TAG_COUNT:
        let entry = LANGUAGE_TAGS[index]
        if extension.equal(entry.extension):
            return entry.tag
        index += 1
    return ""
