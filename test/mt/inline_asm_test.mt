# In-language tests for the `asm(...)` builtin and `@[naked]` functions.


@[naked]
function naked_return() -> void:
    unsafe: asm("ret")


@[naked]
function naked_heredoc_return() -> void:
    unsafe: asm(<<-ASM
        ret
    ASM
    )


@[test]
function test_inline_asm_and_naked_function() -> void:
    unsafe: asm("nop")
    unsafe: asm(<<-ASM
        nop
    ASM
    )
    naked_return()
    naked_heredoc_return()
