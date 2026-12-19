# Snapshot corpus fixture sources, for the native snapshot corpus.

public const MAIN_SOURCE: str = <<-MT
    import mod_alpha as alpha
    import mod_beta as beta
    import flat_mod

    ## A sample struct.
    ## @param x the x value
    struct Sample:
        x: int
        y: int

    extending Sample:
        function sum() -> int:
            return this.x + this.y

    interface Shape:
        function area() -> float

    struct Circle implements Shape:
        radius: float

    extending Circle:
        function area() -> float:
            return 3.14159 * this.radius * this.radius

    enum Color:
        red
        green
        blue

    variant Token:
        ident(text: str)
        eof

    function compute(a: int, b: int) -> int:
        return a + b

    function main() -> int:
        var total: int = 0
        let s = Sample(x = 1, y = 2)
        total += s.sum()
        total += compute(3, 4)
        let _color = Color.green
        total += alpha.fn_alpha(10)
        total += flat_mod.flat_fn(5)
        let c = Circle(radius = 1.0)
        let area = c.area()
        let _a = area
        let asset = "assets/file.txt"
        let _asset = asset
        total += make_sample().sum()
        return total

    function make_sample() -> Sample:
        return Sample(x = 2, y = 3)
MT

public const ALPHA_SOURCE: str = <<-MT
    ## Alpha helper module.
    public function fn_alpha(value: int) -> int:
        return value * 2

    public struct Widget:
        size: int

    extending Widget:
        function grow() -> int:
            return this.size + 1
MT

public const BETA_SOURCE: str = <<-MT
    ## Beta helper module.
    public function fn_beta(value: int) -> int:
        return value + 3
MT

public const FLAT_SOURCE: str = <<-MT
    public function flat_fn(value: int) -> int:
        return value + 2
MT

public const HELPER_SOURCE: str = <<-MT
    public function helper_sum(a: int, b: int) -> int:
        return a + b
MT

public const USER_SOURCE: str = <<-MT
    import helper

    function user_call() -> int:
        return int<-helper_sum(1, 2)
MT

public const GENERICS_SOURCE: str = <<-MT
    public struct Pair[A, B]:
        left: A
        right: B
        cb: fn(value: A) -> bool

    public variant Maybe[T]:
        Some(value: T)
        None

    public flags Level:
        low = 1
        high = 2

    extending Pair[A, B]:
        public static function of(left: A, right: B) -> Pair[A, B]:
            return Pair[A, B](left = left, right = right, cb = always)

        public editable function swap(self: ref[Pair[A, B]]) -> void:
            let tmp = self.left
            self.left = self.right
            self.right = tmp

        public async function fetch(self: ref[Pair[A, B]]) -> int:
            return 1

    public function always(value: int) -> bool:
        return true

    public function make[A](value: A) -> Pair[A, int]:
        return Pair[A, int](left = value, right = 0, cb = always)
MT

public const CONTAINERS_SOURCE: str = <<-MT
    import std.vec as vec

    function containers_demo() -> int:
        let v = vec.Vec[int].create()
        let elem = v.get(0)
        let n = v.len()
        let as_iter = v.iter()
        let _elem = elem
        let _iter = as_iter
        return int<-n

    # `var` plus an `editable` method call: correct code the host does not warn
    # about, so prefer-let must not fire either.
    function containers_mutating() -> int:
        var v = vec.Vec[int].create()
        v.push(1)
        let n = v.len()
        v.release()
        return int<-n
MT

public const INLAY_SOURCE: str = <<-MT
    function inlay_compute(a: int, b: int) -> int:
        return a + b

    struct Sample:
        x: int
        y: int

    extending Sample:
        function sum() -> int:
            return this.x + this.y

        function scale(f: int) -> int:
            return this.x * f

    async function af_noarrow():
        return

    function main() -> int:
        let s = Sample(x = 1, y = 2)
        let total = s.sum()
        total += inlay_compute(3, 4)
        let scaled = s.scale(2)
        let _scaled = scaled
        return total
MT

public const RESERVED_SOURCE: str = <<-MT
    function int(a: int, b: int) -> int:
        return a + b

    function main() -> int:
        let x = int(1, 2)
        return x
MT

public const FORMAT_SOURCE: str = <<-MT
    function format_demo(seed: int) -> int:
        let local_value = seed + 1
        let msg = f"value #{local_value}"
        return local_value
MT

public const HOLDING_SOURCE: str = <<-MT
    import std.map as map_mod

    public struct Holder:
        lookup: map_mod.Map[str, int]

    extending Holder:
        public function put(key: str, value: int) -> void:
            this.lookup.set(key, value)
MT

public const IMPORTED_SOURCE: str = <<-MT
    import mod_holding as holding

    function imported_demo(r: ref[holding.Holder], h: holding.Holder) -> int:
        let via_ref = r.lookup.len()
        let via_value = h.lookup.len()
        let _via_ref = via_ref
        let _via_value = via_value
        return 0
MT

public const PACKAGE_MANIFEST: str = <<-MT
    [package]
    name = "probe_pkg"
    version = "0.1.0"
    source_root = "src"
MT

public const PACKAGE_LOCAL_SOURCE: str = <<-MT
    public variant Local:
        one(value: int)
        two

    public struct Box:
        value: int

    extending Box:
        public function get() -> int:
            return this.value
MT

public const PACKAGE_USER_SOURCE: str = <<-MT
    import local_mod as local

    function pkg_demo(v: local.Local) -> int:
        match v:
            local.Local.one as o:
                return o.value
            local.Local.two:
                return 0

    function box_demo(b: local.Box) -> int:
        return b.get()
MT

public const STR_METHOD_SOURCE: str = <<-MT
    import std.string as string

    function str_eq(a: str, b: str) -> bool:
        return a.equal(b)

    struct Named:
        name: str

    function named_eq(n: Named) -> bool:
        return n.name.equal("x")

    struct Holder:
        size: int

    extending Holder:
        function doubled() -> int:
            return this.size * 2

    function maybe_holder() -> Holder?:
        return null

    function guarded_holder() -> int:
        var holder = maybe_holder() else:
            return 0
        return holder.doubled()

    function maybe_text() -> Option[string.String]:
        return Option[string.String].none

    function guarded_text() -> str:
        var text = maybe_text() else:
            return ""
        return text.as_str()
MT

public const NESTED_TYPES_SOURCE: str = <<-MT
    struct Sample:
        x: int

    variant Pair[A, B]:
        left(a: A)
        right(b: B)

    function plain() -> Sample:
        return Sample(x = 1)

    function nullable() -> Sample?:
        return null

    function optioned() -> Option[Sample]:
        return Option[Sample].none

    function generic_pair() -> Pair[int, Sample]:
        return Pair[int, Sample].left(a = 1)
MT
