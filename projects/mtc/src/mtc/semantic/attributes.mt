## Compiler-owned declaration attribute metadata shared by semantic checking
## and inspection: built-in names, contract names, target rules, reserved-name
## rules, and built-in parameter shapes.

public const CONTRACT_NO_HEAP: str = "no_heap"
public const CONTRACT_PURE: str = "pure"
public const CONTRACT_NO_ESCAPE: str = "no_escape"


public function is_contract_attribute_name(name: str) -> bool:
    return (
        name == CONTRACT_NO_HEAP
        or name == CONTRACT_PURE
        or name == CONTRACT_NO_ESCAPE
    )


public function is_implemented_contract_attribute_name(name: str) -> bool:
    return name == CONTRACT_NO_HEAP


public function is_reserved_contract_name(name: str) -> bool:
    return is_contract_attribute_name(name)


public function is_legacy_builtin_attribute_name(name: str) -> bool:
    return (
        name == "packed" or name == "align" or name == "deprecated"
        or name == "test" or name == "expect_fatal" or name == "panic_handler"
        or name == "naked" or name == "interrupt" or name == "section"
        or name == "export" or name == "link_name" or name == "used"
    )


public function is_builtin_attribute_name(name: str) -> bool:
    return is_legacy_builtin_attribute_name(name) or is_contract_attribute_name(name)


public function builtin_target_allowed(name: str, target: str) -> bool:
    if name == "packed":
        return target == "struct"
    if name == "align":
        return (
            target == "struct"
            or target == "function"
            or target == "const"
            or target == "var"
        )
    if name == "deprecated":
        return (
            target == "function"
            or target == "method"
            or target == "struct"
            or target == "const"
            or target == "var"
            or target == "enum"
            or target == "flags"
            or target == "union"
            or target == "variant"
            or target == "event"
        )
    if name == "test" or name == "expect_fatal":
        return target == "function"
    if (
        name == "section" or name == "export" or name == "link_name"
        or name == "used"
    ):
        return target == "function" or target == "const" or target == "var"
    if name == "panic_handler" or name == "naked" or name == "interrupt":
        return target == "function"
    if name == CONTRACT_NO_HEAP:
        return target == "function" or target == "method"
    return false


public function user_target_allowed(targets: span[str], target: str) -> bool:
    var index: ptr_uint = 0
    while index < targets.len:
        let declared = unsafe: read(targets.data + index)
        if declared == target:
            return true
        if declared == "callable":
            if (
                target == "function"
                or target == "method"
                or target == "interface method"
                or target == "external function"
            ):
                return true
        if declared == "var" and target == "external var":
            return true
        index += 1
    return false


public function builtin_param_count(name: str) -> ptr_uint:
    if name == "align" or name == "deprecated" or name == "section" or name == "link_name":
        return 1
    return 0


public function builtin_param_name(name: str, index: ptr_uint) -> str:
    if index != 0:
        return ""
    if name == "align":
        return "bytes"
    if name == "deprecated":
        return "message"
    if name == "section" or name == "link_name":
        return "name"
    return ""


public function builtin_param_type(name: str, index: ptr_uint) -> str:
    if index != 0:
        return ""
    if name == "align":
        return "int"
    if name == "deprecated" or name == "section" or name == "link_name":
        return "str"
    return ""


public function legacy_builtin_is_top_level_only(name: str) -> bool:
    return (
        name == "naked" or name == "interrupt" or name == "section"
        or name == "align" or name == "panic_handler"
        or name == "export" or name == "link_name" or name == "used"
    )
