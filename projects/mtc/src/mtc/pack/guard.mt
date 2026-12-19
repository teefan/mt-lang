## The secret guard of `mtc pack`: keeps credential files and credential-shaped
## content out of a pack, because the output is meant for a third party.  Each
## check returns the reason a file is refused, or "" when it passes.

import std.str as str

const PRIVATE_KEY_BEGIN: str = "-----BEGIN "
const PRIVATE_KEY_END: str = "PRIVATE KEY"


## The bytes a token's run may consist of.
enum CharClass: ubyte
    letters_digits = 0
    upper_digits = 1
    letters_digits_dash_underscore = 2
    letters_digits_dash = 3
    upper = 4


## A credential token as it appears in text: a literal prefix followed by a
## run of at least `min_run` bytes from one class.
struct TokenShape:
    prefix: str
    min_run: ptr_uint
    run_class: CharClass
    reason: str

const TOKEN_SHAPE_COUNT: ptr_uint = 16

const TOKEN_SHAPES: array[TokenShape, 16] = array[TokenShape, 16](
    TokenShape(prefix = "AKIA", min_run = 16, run_class = CharClass.upper_digits, reason = "AWS access key id"),
    TokenShape(prefix = "ASIA", min_run = 16, run_class = CharClass.upper_digits, reason = "AWS access key id"),
    TokenShape(prefix = "ghp_", min_run = 36, run_class = CharClass.letters_digits, reason = "GitHub token"),
    TokenShape(prefix = "gho_", min_run = 36, run_class = CharClass.letters_digits, reason = "GitHub token"),
    TokenShape(prefix = "ghu_", min_run = 36, run_class = CharClass.letters_digits, reason = "GitHub token"),
    TokenShape(prefix = "ghs_", min_run = 36, run_class = CharClass.letters_digits, reason = "GitHub token"),
    TokenShape(prefix = "ghr_", min_run = 36, run_class = CharClass.letters_digits, reason = "GitHub token"),
    TokenShape(
        prefix = "github_pat_",
        min_run = 22,
        run_class = CharClass.letters_digits_dash_underscore,
        reason = "GitHub token",
    ),
    TokenShape(prefix = "xoxb-", min_run = 20, run_class = CharClass.letters_digits_dash, reason = "Slack token"),
    TokenShape(prefix = "xoxa-", min_run = 20, run_class = CharClass.letters_digits_dash, reason = "Slack token"),
    TokenShape(prefix = "xoxp-", min_run = 20, run_class = CharClass.letters_digits_dash, reason = "Slack token"),
    TokenShape(prefix = "xoxr-", min_run = 20, run_class = CharClass.letters_digits_dash, reason = "Slack token"),
    TokenShape(prefix = "xoxs-", min_run = 20, run_class = CharClass.letters_digits_dash, reason = "Slack token"),
    TokenShape(
        prefix = "AIza", min_run = 35, run_class = CharClass.letters_digits_dash_underscore, reason = "Google API key"
    ),
    TokenShape(prefix = "sk_live_", min_run = 20, run_class = CharClass.letters_digits, reason = "Stripe secret key"),
    TokenShape(
        prefix = "rk_live_", min_run = 20, run_class = CharClass.letters_digits, reason = "Stripe restricted key"
    ),
)


## Whether the file `name` holds credentials by convention.  The OpenSSH
## private-key names are refused while their `.pub` twins are public, and
## `.env.example`-style templates are not credentials.
public function name_reason(name: str) -> str:
    if name.equal(".env") or name.equal(".netrc") or name.equal(".htpasswd"):
        return "credential file name"
    if name.starts_with(".env.") and not is_env_template(name):
        return "credential file name"
    if name.ends_with(".pem") or name.ends_with(".key") or name.ends_with(".p12") or name.ends_with(".pfx"):
        return "key or certificate file name"
    if name.equal("id_rsa") or name.equal("id_dsa") or name.equal("id_ecdsa") or name.equal("id_ed25519"):
        return "private key file name"
    return ""


## Whether the text holds a credential token or a private key block.
public function content_reason(text: str) -> str:
    if contains_private_key(text):
        return "private key block"
    var index: ptr_uint = 0
    while index < TOKEN_SHAPE_COUNT:
        let shape = TOKEN_SHAPES[index]
        if contains_token(text, shape):
            return shape.reason
        index += 1
    return ""


function is_env_template(name: str) -> bool:
    return (
        name.ends_with(".example")
        or name.ends_with(".sample")
        or name.ends_with(".template")
        or name.ends_with(".dist")
    )


## `-----BEGIN <WORDS> PRIVATE KEY`, for RSA, EC, OpenSSH, PGP and encrypted
## blocks alike.  The label is uppercase words, so each word start is tested.
function contains_private_key(text: str) -> bool:
    var rest = text
    while true:
        let found = rest.find_substring(PRIVATE_KEY_BEGIN) else:
            return false
        var index = found + PRIVATE_KEY_BEGIN.len
        while index < rest.len:
            if rest.starts_with_at(index, PRIVATE_KEY_END):
                return true
            let word = class_run(rest, index, CharClass.upper)
            if word == 0:
                break
            index += word + 1
        rest = rest.slice(found + 1, rest.len - found - 1)


function contains_token(text: str, shape: TokenShape) -> bool:
    var rest = text
    while true:
        let found = rest.find_substring(shape.prefix) else:
            return false
        let run = class_run(rest, found + shape.prefix.len, shape.run_class)
        if run >= shape.min_run:
            return true
        rest = rest.slice(found + 1, rest.len - found - 1)


## The length of the run of `kind` bytes starting at `start`.
function class_run(text: str, start: ptr_uint, kind: CharClass) -> ptr_uint:
    var index = start
    while index < text.len and byte_in_class(text.byte_at(index), kind):
        index += 1
    return index - start


function byte_in_class(value: ubyte, kind: CharClass) -> bool:
    let digit = value >= 48 and value <= 57
    let upper = value >= 65 and value <= 90
    let lower = value >= 97 and value <= 122
    let alnum = digit or upper or lower
    if kind == CharClass.upper_digits:
        return digit or upper
    if kind == CharClass.upper:
        return upper
    if kind == CharClass.letters_digits_dash_underscore:
        return alnum or value == 45 or value == 95
    if kind == CharClass.letters_digits_dash:
        return alnum or value == 45
    return alnum
