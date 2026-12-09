## Materials: a shader plus its named uniforms.
##
## A shader on its own is a program id and a set of integer locations, and raylib
## reports neither when a name is wrong: `get_shader_location` returns -1 for a
## misspelled uniform, and `set_shader_value` with -1 silently does nothing.  A
## material that quietly ignores half its inputs still draws — it just draws the
## default — which is the hardest kind of bug to see.
##
## So a `Material` resolves its uniform locations **once**, at construction, and
## reports the ones that did not resolve.  `missing()` is the check a game can make
## at startup, and the reason `set_*` by name is worth having at all.
##
## **The shader source is data, not a build artifact.**  GLSL that ships in a file
## is a file: the showcase packs its `.vs`/`.fs` alongside its atlas and loads them
## through `packed_assets`, which is why this module takes a compiled `Shader`
## rather than a path.  A caller that hard-codes its shader can pass one from
## `load_shader_from_memory`.
##
## This is a helper over raw raylib, not a shader graph: there is no editor, no
## pass graph and no automatic batching (ADR-001).
##
##   var mat = material.create(shader, uniforms = ["tint", "strength"])
##   if mat.missing() > 0: log("material lost a uniform")
##   mat.set_vec4("tint", 0.9, 0.2, 0.3, 1.0)
##   mat.set_float("strength", 0.5)
##   mat.begin()
##   draw(...)
##   mat.end()
import std.raylib as rl
import std.str
import std.string as string
import std.vec as vec

## A compiled shader and the uniform locations resolved by name.
public struct Material:
    shader: rl.Shader
    ## Uniform names, in the order they were given, **owned**.
    ##
    ## A borrowed `str` would dangle: `location_of` reads these on every `set_*`
    ## call, and a caller that passed `f"..."` would have handed over a temporary.
    ## The same defect was found in `Atlas` by valgrind.
    names: vec.Vec[string.String]
    ## Locations parallel to `names`; -1 means the shader does not have it.
    locations: vec.Vec[int]

## Compile a material from a shader and a list of uniform names.
##
## Locations are resolved here and never again: a per-frame `get_shader_location`
## is a driver call per uniform per draw, and the name cannot change at runtime.
public function create(shader: rl.Shader, uniforms: span[str]) -> Material:
    var material = Material(shader = shader, names = vec.Vec[string.String].create(), locations = vec.Vec[int].create())
    # An invalid shader must not be queried: `get_shader_location` dereferences the
    # program id, so asking it about a shader that failed to compile crashes rather
    # than returning -1.  Recording the names against -1 keeps the material usable
    # as a description of what it wanted.
    let usable = rl.is_shader_valid(shader)
    var i: ptr_uint = 0
    while i < uniforms.len:
        let name = uniforms[i]
        material.names.push(string.String.from_str(name))
        material.locations.push(if usable: rl.get_shader_location(shader, name) else: -1)
        i += 1
    return material

extending Material:
    public function is_valid() -> bool:
        return rl.is_shader_valid(this.shader)

    public function missing() -> int:
        ## How many of the declared uniforms the shader does not have.
        ##
        ## A typo'd name and a uniform the compiler optimised away both land here,
        ## and both are worth knowing: the second is why a shader that "should"
        ## work draws the default.
        var count = 0
        var i: ptr_uint = 0
        while i < this.locations.len():
            let slot = this.locations.get(i) else:
                break
            if unsafe: read(slot) < 0:
                count += 1
            i += 1
        return count

    public function location_of(name: str) -> int:
        ## The resolved location of `name`, or -1.
        var i: ptr_uint = 0
        while i < this.names.len():
            let slot = this.names.get(i) else:
                break
            if unsafe: read(slot).as_str().equal(name):
                let loc = this.locations.get(i) else:
                    return -1
                return unsafe: read(loc)
            i += 1
        return -1

    public editable function set_float(name: str, value: float) -> bool:
        ## Set a float uniform.  False when the uniform is not in the shader, so a
        ## caller that cares can notice rather than drawing the default forever.
        let location = this.location_of(name)
        if location < 0:
            return false
        rl.set_shader_value(this.shader, location, value, int<-rl.ShaderUniformDataType.SHADER_UNIFORM_FLOAT)
        return true

    public editable function set_vec4(name: str, x: float, y: float, z: float, w: float) -> bool:
        ## Set a `vec4` uniform, which is what a colour is to a shader.
        let location = this.location_of(name)
        if location < 0:
            return false
        let value = vec4(x = x, y = y, z = z, w = w)
        rl.set_shader_value(this.shader, location, value, int<-rl.ShaderUniformDataType.SHADER_UNIFORM_VEC4)
        return true

    public editable function set_color(name: str, color: rl.Color) -> bool:
        ## Set a `vec4` uniform from an `rl.Color`, normalised to `[0, 1]`.
        ##
        ## The conversion is the module's job because every caller would otherwise
        ## write `/ 255.0` in four places and get one of them wrong.
        return this.set_vec4(name, float<-color.r / 255.0, float<-color.g / 255.0, float<-color.b / 255.0, float<-color.a / 255.0)

    public function begin() -> void:
        ## Draw everything after this through the material, until `end`.
        rl.begin_shader_mode(this.shader)

    public function end() -> void:
        rl.end_shader_mode()

    public editable function release() -> void:
        ## Release the bookkeeping.  The shader is **borrowed**: its texture slots
        ## and its own lifetime belong to whoever loaded it, which is why this does
        ## not unload it.
        var i: ptr_uint = 0
        while i < this.names.len():
            let entry = this.names.get(i) else:
                break
            unsafe: read(entry).release()
            i += 1
        this.names.release()
        this.locations.release()
