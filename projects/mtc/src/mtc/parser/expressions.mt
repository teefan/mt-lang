## Expressions — the precedence-climbing expression parser and its
## specialization-target disambiguation.  Extracted from parser.mt.

import std.mem.heap as heap
import std.vec as vec

import mtc.lexer.token_kinds as tk
import mtc.lexer.token as token_mod
import mtc.parser.ast as ast
import mtc.parser.call_args as call_args
import mtc.parser.state as pstate
import mtc.parser.parser as parser
import mtc.parser.declarations as declarations
import mtc.parser.specialization as specialization
import mtc.parser.expression_forms as expression_forms


public function parse_expr(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    if pstate.match_kind(s, tk.TokenKind.tk_if):
        return expression_forms.parse_if_expr(s)
    if pstate.match_kind(s, tk.TokenKind.tk_match):
        return expression_forms.parse_match_expr(s)
    if pstate.match_kind(s, tk.TokenKind.tk_unsafe):
        return expression_forms.parse_unsafe_expr(s)
    return parse_range(s)


## Column of a pattern/expression's own token (0 when it carries none).
function expr_column_of(ep: ptr[ast.Expr]) -> ptr_uint:
    unsafe:
        match read(ep):
            ast.Expr.expr_identifier as x:
                return x.column
            ast.Expr.expr_char_literal as x:
                return x.column
            ast.Expr.expr_null_literal as x:
                return x.column
            ast.Expr.expr_member_access as x:
                return x.column
            ast.Expr.expr_match as x:
                return x.column
            ast.Expr.expr_detach as x:
                return x.column
            ast.Expr.expr_expression_list as x:
                return x.column
            ast.Expr.expr_range as x:
                return x.column
            ast.Expr.expr_prefix_cast as x:
                return x.column
            ast.Expr.expr_unsafe as x:
                return x.column
            ast.Expr.expr_error as x:
                return x.column
            _:
                pass
    return 0


function parse_range(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    let left = parse_or(s)
    if pstate.match_kind(s, tk.TokenKind.dot_dot):
        let dd_tok = pstate.previous_token(s)
        var dd_ln: ptr_uint = 0
        unsafe:
            dd_ln = read(dd_tok).line
        let right = parse_or(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_range(
            start_expr = left,
            end_expr = right,
            line = dd_ln,
            column = expr_column_of(left),
        )
        return node
    return left


function parse_or(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_and(s)
    while pstate.match_kind(s, tk.TokenKind.tk_or):
        let op = parser.previous_lexeme(s)
        let op_tok = pstate.previous_token(s)
        var op_line: ptr_uint = 0
        var op_col: ptr_uint = 0
        unsafe:
            op_line = op_tok.line
            op_col = op_tok.column
        let right = parse_and(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_binary_op(operator = op, left = left, right = right, line = op_line, column = op_col)
        left = node
    return left


function parse_and(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_not(s)
    while pstate.match_kind(s, tk.TokenKind.tk_and):
        let op = parser.previous_lexeme(s)
        let op_tok = pstate.previous_token(s)
        var op_line: ptr_uint = 0
        var op_col: ptr_uint = 0
        unsafe:
            op_line = op_tok.line
            op_col = op_tok.column
        let right = parse_not(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_binary_op(operator = op, left = left, right = right, line = op_line, column = op_col)
        left = node
    return left


function parse_not(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    if pstate.match_kind(s, tk.TokenKind.tk_not):
        let op = parser.previous_lexeme(s)
        let operand = parse_not(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_unary_op(operator = op, operand = operand)
        return node
    return parse_is(s)


function parse_is(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_bitwise_or(s)
    # The arm pattern is parsed at `bitwise_or` precedence (not full expression),
    # so `e is A or e is B` groups as `(e is A) or (e is B)` — matching Ruby's
    # parse_is.  Using parse_expr here would greedily absorb the trailing
    # `or ...` into the pattern.  Left-associative via the `while` loop.
    while pstate.match_kind(s, tk.TokenKind.tk_is):
        let is_tok = pstate.previous_token(s)
        var is_ln: ptr_uint = 0
        var is_cn: ptr_uint = 0
        unsafe:
            is_ln = read(is_tok).line
            is_cn = read(is_tok).column
        let pattern = parse_bitwise_or(s)
        var pattern_len: ptr_uint = 0
        unsafe:
            pattern_len = token_mod.token_lexeme(read(pstate.previous_token(s)), s.source).len
        left = expression_forms.is_desugar(s, left, pattern, is_ln, is_cn, pattern_len)
    return left


function parse_bitwise_or(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_bitwise_xor(s)
    while pstate.match_kind(s, tk.TokenKind.pipe):
        let op = parser.previous_lexeme(s)
        let op_tok = pstate.previous_token(s)
        var op_line: ptr_uint = 0
        var op_col: ptr_uint = 0
        unsafe:
            op_line = op_tok.line
            op_col = op_tok.column
        let right = parse_bitwise_xor(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_binary_op(operator = op, left = left, right = right, line = op_line, column = op_col)
        left = node
    return left


public function parse_bitwise_xor(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_bitwise_and(s)
    while pstate.match_kind(s, tk.TokenKind.caret):
        let op = parser.previous_lexeme(s)
        let op_tok = pstate.previous_token(s)
        var op_line: ptr_uint = 0
        var op_col: ptr_uint = 0
        unsafe:
            op_line = op_tok.line
            op_col = op_tok.column
        let right = parse_bitwise_and(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_binary_op(operator = op, left = left, right = right, line = op_line, column = op_col)
        left = node
    return left


function parse_bitwise_and(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_equality(s)
    while pstate.match_kind(s, tk.TokenKind.amp):
        let op = parser.previous_lexeme(s)
        let op_tok = pstate.previous_token(s)
        var op_line: ptr_uint = 0
        var op_col: ptr_uint = 0
        unsafe:
            op_line = op_tok.line
            op_col = op_tok.column
        let right = parse_equality(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_binary_op(operator = op, left = left, right = right, line = op_line, column = op_col)
        left = node
    return left


function parse_equality(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_comparison(s)
    while pstate.check(s, tk.TokenKind.equal_equal) or pstate.check(s, tk.TokenKind.bang_equal):
        pstate.advance(s)
        let op = parser.previous_lexeme(s)
        let op_tok = pstate.previous_token(s)
        var op_line: ptr_uint = 0
        var op_col: ptr_uint = 0
        unsafe:
            op_line = op_tok.line
            op_col = op_tok.column
        let right = parse_comparison(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_binary_op(operator = op, left = left, right = right, line = op_line, column = op_col)
        left = node
    return left


function parse_comparison(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_shift(s)
    while (
        pstate.check(s, tk.TokenKind.less) or pstate.check(s, tk.TokenKind.less_equal)
        or pstate.check(s, tk.TokenKind.greater) or pstate.check(s, tk.TokenKind.greater_equal)
    ):
        pstate.advance(s)
        let op = parser.previous_lexeme(s)
        let op_tok = pstate.previous_token(s)
        var op_line: ptr_uint = 0
        var op_col: ptr_uint = 0
        unsafe:
            op_line = op_tok.line
            op_col = op_tok.column
        let right = parse_shift(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_binary_op(operator = op, left = left, right = right, line = op_line, column = op_col)
        left = node
    return left


function parse_shift(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_additive(s)
    while pstate.check(s, tk.TokenKind.shift_left) or pstate.check(s, tk.TokenKind.shift_right):
        pstate.advance(s)
        let op = parser.previous_lexeme(s)
        let op_tok = pstate.previous_token(s)
        var op_line: ptr_uint = 0
        var op_col: ptr_uint = 0
        unsafe:
            op_line = op_tok.line
            op_col = op_tok.column
        let right = parse_additive(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_binary_op(operator = op, left = left, right = right, line = op_line, column = op_col)
        left = node
    return left


function parse_additive(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_multiplicative(s)
    while pstate.check(s, tk.TokenKind.plus) or pstate.check(s, tk.TokenKind.minus):
        pstate.advance(s)
        let op = parser.previous_lexeme(s)
        let op_tok = pstate.previous_token(s)
        var op_line: ptr_uint = 0
        var op_col: ptr_uint = 0
        unsafe:
            op_line = op_tok.line
            op_col = op_tok.column
        let right = parse_multiplicative(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_binary_op(operator = op, left = left, right = right, line = op_line, column = op_col)
        left = node
    return left


function parse_multiplicative(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = parse_unary(s)
    while pstate.check(s, tk.TokenKind.star) or pstate.check(s, tk.TokenKind.slash) or pstate.check(
        s,
        tk.TokenKind.percent,
    ):
        pstate.advance(s)
        let op = parser.previous_lexeme(s)
        let op_tok = pstate.previous_token(s)
        var op_line: ptr_uint = 0
        var op_col: ptr_uint = 0
        unsafe:
            op_line = op_tok.line
            op_col = op_tok.column
        let right = parse_unary(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_binary_op(operator = op, left = left, right = right, line = op_line, column = op_col)
        left = node
    return left


public function parse_unary(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    if pstate.match_kind(s, tk.TokenKind.tk_unsafe):
        return expression_forms.parse_unsafe_expr(s)
    if pstate.match_kind(s, tk.TokenKind.tk_await):
        let operand = parse_unary(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_await(expression = operand)
        return node
    # Transitional syntax: `try expr` is the future propagation spelling; the
    # postfix `expr?` parser remains until the seed can parse `try`.
    if pstate.match_kind(s, tk.TokenKind.tk_try):
        let operand = parse_unary(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_unary_op(operator = "?", operand = operand)
        return node
    if pstate.match_kind(s, tk.TokenKind.tk_detach):
        var detach_line: ptr_uint
        var detach_col: ptr_uint
        let dtok = pstate.previous_token(s)
        unsafe:
            detach_line = dtok.line
            detach_col = dtok.column
        let expr_val = parse_unary(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_detach(expression = expr_val, line = detach_line, column = detach_col)
        return node
    if pstate.check(s, tk.TokenKind.minus) or pstate.check(s, tk.TokenKind.tilde) or pstate.check(s, tk.TokenKind.plus):
        pstate.advance(s)
        let op = parser.previous_lexeme(s)
        let operand = parse_unary(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_unary_op(operator = op, operand = operand)
        return node
    if pstate.check(s, tk.TokenKind.tk_out) or pstate.check(s, tk.TokenKind.tk_in) or pstate.check(
        s,
        tk.TokenKind.tk_inout,
    ):
        pstate.advance(s)
        let op = parser.previous_lexeme(s)
        let operand = parse_unary(s)
        let node = parser.alloc_expr(s)
        read(node) = ast.Expr.expr_unary_op(operator = op, operand = operand)
        return node
    let cast_result = expression_forms.try_parse_prefix_cast_expr(s)
    match cast_result:
        Option.some as cast_payload:
            return cast_payload.value
        Option.none:
            pass
    return parse_postfix(s)


function parse_postfix(s: ref[pstate.ParserState]) -> ptr[ast.Expr]:
    var left = specialization.parse_primary(s)
    while true:
        pstate.step(s)
        if pstate.match_kind(s, tk.TokenKind.dot):
            let dot_tok = pstate.previous_token(s)
            var has_member = parser.check_name(s)
            if not has_member:
                let next_tok = pstate.peek(s)
                if next_tok != null:
                    has_member = parser.is_keyword_token(unsafe: read(next_tok))
            if has_member:
                parser.consume_name_allowing_keywords(s, c"expected member name after '.'")
                let member = parser.previous_lexeme(s)
                let member_tok = pstate.previous_token(s)
                let node = parser.alloc_expr(s)
                unsafe:
                    let mt = read(member_tok)
                    read(node) = ast.Expr.expr_member_access(
                        receiver = left,
                        member_name = member,
                        line = mt.line,
                        column = mt.column,
                    )
                left = node
            else:
                # An incomplete access (`read(p).`): report the error and keep
                # the receiver as an empty-name member access.  The analyzer
                # records the receiver's type at the dot so completion can
                # answer even though no member token exists yet.  Rewind to the
                # error token and clear the panic so the enclosing statement
                # keeps this node instead of substituting its ErrorExpr.
                let had_panic = s.panic
                parser.consume_name_allowing_keywords(s, c"expected member name after '.'")
                let node = parser.alloc_expr(s)
                unsafe:
                    let dt = read(dot_tok)
                    read(node) = ast.Expr.expr_member_access(
                        receiver = left,
                        member_name = "",
                        line = dt.line,
                        column = dt.column,
                    )
                if s.panic and not had_panic:
                    parser.rewind_to_panic(s)
                left = node
        else if pstate.check(s, tk.TokenKind.lbracket):
            if postfix_bracket_starts_specialization(s, left):
                let spec_result = try_parse_specialization(s, left)
                match spec_result:
                    Option.some as spec_val:
                        left = spec_val.value
                    Option.none:
                        pstate.advance(s)
                        let idx = parse_expr(s)
                        pstate.consume(s, tk.TokenKind.rbracket, c"expected ']'")
                        let node = parser.alloc_expr(s)
                        read(node) = ast.Expr.expr_index_access(receiver = left, index = idx)
                        left = node
            else:
                pstate.advance(s)
                let idx = parse_expr(s)
                pstate.consume(s, tk.TokenKind.rbracket, c"expected ']'")
                let node = parser.alloc_expr(s)
                read(node) = ast.Expr.expr_index_access(receiver = left, index = idx)
                left = node
        else if pstate.match_kind(s, tk.TokenKind.lparen):
            let args = call_args.parse_call_args(s)
            pstate.consume(s, tk.TokenKind.rparen, c"expected ')' after call arguments")
            let node = parser.alloc_expr(s)
            read(node) = ast.Expr.expr_call(callee = left, args = args)
            left = node
        else:
            break
    return left


function postfix_bracket_starts_specialization(s: ref[pstate.ParserState], left: ptr[ast.Expr]) -> bool:
    if not specialization_target(left):
        return false
    # An integer in the bracket is normally an index: `fns[0]()` calls through
    # the element.  It is a genuine type argument only for a generic callable
    # with value parameters (`bytes_for[32]()`) or a builtin type constructor
    # (`str_buffer[64]()`, which is invalid but must parse as a specialization
    # so the analyzer can name the error), which the parser already knows by
    # name.  Without this exception the speculative type-argument parse accepts
    # `0` and the call loses its receiver, reaching lowering as a generic
    # specialization of a local.
    if (
        parser.check_next(s, tk.TokenKind.integer)
        and not specialization.generic_callable_specialization_target(s, left)
        and not specialization.builtin_specialization_target(left)
    ):
        return false
    return parser.matching_rbracket_index(s, s.stream.current).is_some()


public function specialization_target(left: ptr[ast.Expr]) -> bool:
    unsafe:
        let e = read(left)
        return e is ast.Expr.expr_identifier or e is ast.Expr.expr_member_access


function try_parse_specialization(s: ref[pstate.ParserState], left: ptr[ast.Expr]) -> Option[ptr[ast.Expr]]:
    let saved = s.stream.current
    # Speculatively parse the bracket as type arguments; if any error occurs
    # (e.g. the bracket actually holds an index expression like `arr[(a)+1]`),
    # suppress it and revert to index parsing — mirrors Ruby's rescue.
    let saved_suppress = s.suppress_errors
    let saved_flag = s.error_suppressed
    s.suppress_errors = true
    s.error_suppressed = false
    pstate.advance(s)
    var args_vec = vec.Vec[ast.TypeArgument].create()
    if not pstate.check(s, tk.TokenKind.rbracket):
        while true:
            pstate.step(s)
            let arg = declarations.parse_type_argument(s)
            let ta = ast.TypeArgument(value = arg)
            args_vec.push(ta)
            if not pstate.match_kind(s, tk.TokenKind.comma):
                break
            if pstate.check(s, tk.TokenKind.rbracket):
                break
    let closed = pstate.match_kind(s, tk.TokenKind.rbracket)
    let had_error = s.error_suppressed
    s.suppress_errors = saved_suppress
    s.error_suppressed = saved_flag
    if not closed or had_error:
        s.stream.current = saved
        return Option[ptr[ast.Expr]].none
    let args_span = args_vec.as_span()
    if pstate.match_kind(s, tk.TokenKind.lparen):
        let parsed_args = call_args.parse_call_args(s)
        pstate.consume(s, tk.TokenKind.rparen, c"expected ')' after call arguments")
        if not specialization.specialization_call_target(s, left, args_span, parsed_args):
            s.stream.current = saved
            return Option[ptr[ast.Expr]].none
        let spec = parser.alloc_expr(s)
        read(spec) = ast.Expr.expr_specialization(callee = left, arguments = args_span)
        let call = parser.alloc_expr(s)
        read(call) = ast.Expr.expr_call(callee = spec, args = parsed_args)
        return Option[ptr[ast.Expr]].some(value = call)
    if not specialization.specialization_value_target(s, left, args_span):
        s.stream.current = saved
        return Option[ptr[ast.Expr]].none
    let node = parser.alloc_expr(s)
    read(node) = ast.Expr.expr_specialization(callee = left, arguments = args_span)
    return Option[ptr[ast.Expr]].some(value = node)
