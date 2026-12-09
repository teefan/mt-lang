# Spec: docs/language-manual.md §3.4 (arithmetic) -- `%` is integer remainder, and
# the manual restricts it to integer lanes even for SIMD.  `& | ^ << >>` are
# integer by definition.
function main() -> int:
    let a = 7.0 % 2
    return 0
