## Freestanding C runtime ABI symbols implemented in Milk Tea.
##
## Import this module in a `--freestanding` / `--target x86_64-unknown-none`
## kernel so the C compiler's implicit calls to `memcpy`, `memmove`, `memset`,
## `memcmp`, and `strlen` resolve without libc or a hand-written `shim.c`.
## The functions are exported with their standard C symbol names via
## `@[link_name(...)]`; normal Milk Tea calls can use them directly too.


@[link_name("memcpy")]
public function memcpy(destination: ptr[void], source: const_ptr[void], count: ptr_uint) -> ptr[void]:
    let dst = unsafe: reinterpret[ptr[ubyte]](destination)
    let src = unsafe: reinterpret[const_ptr[ubyte]](source)
    var i: ptr_uint = 0
    while i < count:
        let value = unsafe: read(src + i)
        unsafe: read(dst + i) = value
        i += 1
    return destination


@[link_name("memmove")]
public function memmove(destination: ptr[void], source: const_ptr[void], count: ptr_uint) -> ptr[void]:
    let dst = unsafe: reinterpret[ptr[ubyte]](destination)
    let src = unsafe: reinterpret[const_ptr[ubyte]](source)
    let dst_addr = unsafe: reinterpret[ptr_uint](dst)
    let src_addr = unsafe: reinterpret[ptr_uint](src)
    if dst_addr <= src_addr:
        var i: ptr_uint = 0
        while i < count:
            let value = unsafe: read(src + i)
            unsafe: read(dst + i) = value
            i += 1
    else:
        var i: ptr_uint = count
        while i > 0:
            i -= 1
            let value = unsafe: read(src + i)
            unsafe: read(dst + i) = value
    return destination


@[link_name("memset")]
public function memset(destination: ptr[void], value: int, count: ptr_uint) -> ptr[void]:
    let dst = unsafe: reinterpret[ptr[ubyte]](destination)
    let byte_value = ubyte<-(value & 0xFF)
    var i: ptr_uint = 0
    while i < count:
        unsafe: read(dst + i) = byte_value
        i += 1
    return destination


@[link_name("memcmp")]
public function memcmp(left: const_ptr[void], right: const_ptr[void], count: ptr_uint) -> int:
    let l = unsafe: reinterpret[const_ptr[ubyte]](left)
    let r = unsafe: reinterpret[const_ptr[ubyte]](right)
    var i: ptr_uint = 0
    while i < count:
        let a = int<-unsafe: read(l + i)
        let b = int<-unsafe: read(r + i)
        if a != b:
            return a - b
        i += 1
    return 0


@[link_name("strlen")]
public function strlen(text: const_ptr[char]) -> ptr_uint:
    let bytes = unsafe: reinterpret[const_ptr[ubyte]](text)
    var n: ptr_uint = 0
    while unsafe: read(bytes + n) != 0:
        n += 1
    return n
