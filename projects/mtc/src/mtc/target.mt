## Target triples/profiles recognized by the native build driver.
##
## `--target` and package.toml `[build] target` select a target profile.
## `x86_64-unknown-none` is a bare-metal freestanding x86_64 profile: it implies
## `--freestanding` and adds kernel-safe defaults such as `-mno-red-zone`.

public const X86_64_UNKNOWN_NONE: str = "x86_64-unknown-none"


## True when `name` is a recognized target triple/profile.
public function is_known(name: str) -> bool:
    return name == X86_64_UNKNOWN_NONE


## True when the target is a bare-metal/freestanding profile.
public function is_freestanding(name: str) -> bool:
    return name == X86_64_UNKNOWN_NONE


public function supported_text() -> str:
    return "x86_64-unknown-none"
