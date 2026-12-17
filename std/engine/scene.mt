## Engine scene layer: entity allocator + transform/sprite component tables,
## 2D transform hierarchy, fixed-tick interpolation snapshots, and 2D sprite
## submission into Batch2D.

import std.component_table as component_table
import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.resources as resources_mod
import std.engine.handle as handle_mod
import std.engine.types as types_mod
import std.entity as entity
import std.math as math

public const MAX_TRANSFORM_DEPTH: ptr_uint = 16

public struct Transform2D:
    position: vec2
    rotation: float
    scale: vec2
    parent: entity.Entity
    has_parent: bool


extending Transform2D:
    public static function create() -> Transform2D:
        return Transform2D(
            position = vec2(x = 0.0, y = 0.0),
            rotation = 0.0,
            scale = vec2(x = 1.0, y = 1.0),
            parent = zero[entity.Entity],
            has_parent = false,
        )

    public static function at(position: vec2) -> Transform2D:
        var result = Transform2D.create()
        result.position = position
        return result

public struct Sprite2D:
    texture: handle_mod.Handle[resources_mod.Texture]
    size: vec2
    uv: vec4
    color: types_mod.Color
    pivot: vec2
    layer: uint
    order: uint
    blend: uint
    material: uint
    pass_id: uint
    visible: bool


extending Sprite2D:
    public static function create(texture: handle_mod.Handle[resources_mod.Texture]) -> Sprite2D:
        return Sprite2D(
            texture = texture,
            size = vec2(x = 0.0, y = 0.0),
            uv = vec4(x = 0.0, y = 0.0, z = 0.0, w = 0.0),
            color = types_mod.WHITE,
            pivot = vec2(x = 0.0, y = 0.0),
            layer = 0u,
            order = 0u,
            blend = batch2d_mod.BLEND_ALPHA,
            material = 0u,
            pass_id = 0u,
            visible = true,
        )

    public editable function set_sheet_frame(sheet: batch2d_mod.SpriteSheet, frame_index: uint) -> bool:
        let frame_uv = sheet.frame_uv(frame_index) else:
            return false
        this.texture = sheet.texture
        this.uv = frame_uv
        this.size = sheet.frame_size()
        return true

public struct Scene:
    entities: entity.EntityAllocator
    transforms: component_table.ComponentTable[Transform2D]
    previous_transforms: component_table.ComponentTable[Transform2D]
    sprites: component_table.ComponentTable[Sprite2D]


function resolve_scale(scale: vec2) -> vec2:
    if scale.x == 0.0 and scale.y == 0.0:
        return vec2(x = 1.0, y = 1.0)
    return scale


function compose_transforms(parent: Transform2D, child: Transform2D) -> Transform2D:
    let parent_scale = resolve_scale(parent.scale)
    let child_scale = resolve_scale(child.scale)
    let c = float<-math.cos(double<-parent.rotation)
    let s = float<-math.sin(double<-parent.rotation)
    let local_x = child.position.x * parent_scale.x
    let local_y = child.position.y * parent_scale.y
    let rotated_x = local_x * c - local_y * s
    let rotated_y = local_x * s + local_y * c
    return Transform2D(
        position = vec2(
            x = parent.position.x + rotated_x,
            y = parent.position.y + rotated_y,
        ),
        rotation = parent.rotation + child.rotation,
        scale = vec2(
            x = parent_scale.x * child_scale.x,
            y = parent_scale.y * child_scale.y,
        ),
        parent = zero[entity.Entity],
        has_parent = false,
    )


function interpolate_transforms(previous: Transform2D, current: Transform2D, alpha: float) -> Transform2D:
    var blend = alpha
    if blend < 0.0:
        blend = 0.0
    if blend > 1.0:
        blend = 1.0
    return Transform2D(
        position = vec2(
            x = previous.position.x + (current.position.x - previous.position.x) * blend,
            y = previous.position.y + (current.position.y - previous.position.y) * blend,
        ),
        rotation = previous.rotation + (current.rotation - previous.rotation) * blend,
        scale = vec2(
            x = previous.scale.x + (current.scale.x - previous.scale.x) * blend,
            y = previous.scale.y + (current.scale.y - previous.scale.y) * blend,
        ),
        parent = zero[entity.Entity],
        has_parent = false,
    )


extending Scene:
    public static function create() -> Scene:
        return Scene(
            entities = entity.EntityAllocator.create(),
            transforms = component_table.ComponentTable[Transform2D].create(),
            previous_transforms = component_table.ComponentTable[Transform2D].create(),
            sprites = component_table.ComponentTable[Sprite2D].create(),
        )

    public editable function release() -> void:
        this.sprites.release()
        this.previous_transforms.release()
        this.transforms.release()
        this.entities.release()

    public function count() -> ptr_uint:
        return this.entities.count()

    public function is_alive(e: entity.Entity) -> bool:
        return this.entities.is_alive(e)

    public editable function spawn(transform: Transform2D) -> entity.Entity:
        let created = this.entities.spawn()
        this.transforms.set(created.index, transform)
        this.previous_transforms.set(created.index, transform)
        return created

    public editable function spawn_at(position: vec2) -> entity.Entity:
        return this.spawn(Transform2D.at(position))

    public editable function spawn_sprite(
        transform: Transform2D,
        sprite: Sprite2D,
    ) -> entity.Entity:
        let created = this.spawn(transform)
        this.sprites.set(created.index, sprite)
        return created

    public editable function destroy(e: entity.Entity) -> bool:
        if not this.entities.is_alive(e):
            return false
        let _ = this.sprites.remove(e.index)
        let _ = this.previous_transforms.remove(e.index)
        let _ = this.transforms.remove(e.index)
        return this.entities.destroy(e)

    public editable function set_transform(e: entity.Entity, transform: Transform2D) -> bool:
        if not this.entities.is_alive(e):
            return false
        this.transforms.set(e.index, transform)
        return true

    public editable function set_position(e: entity.Entity, position: vec2) -> bool:
        if not this.entities.is_alive(e):
            return false
        let current_ptr = this.transforms.get(e.index) else:
            return false
        var current = unsafe: read(current_ptr)
        current.position = position
        this.transforms.set(e.index, current)
        return true

    public function local_transform(e: entity.Entity) -> Option[Transform2D]:
        if not this.entities.is_alive(e):
            return Option[Transform2D].none
        let current_ptr = this.transforms.get(e.index) else:
            return Option[Transform2D].none
        return Option[Transform2D].some(value = unsafe: read(current_ptr))

    public function transform(e: entity.Entity) -> Option[Transform2D]:
        if not this.entities.is_alive(e):
            return Option[Transform2D].none
        return this.world_transform_index(e.index)

    public function render_transform(e: entity.Entity, alpha: float) -> Option[Transform2D]:
        if not this.entities.is_alive(e):
            return Option[Transform2D].none
        return this.render_transform_index(e.index, alpha)

    public editable function set_parent(e: entity.Entity, parent: entity.Entity) -> bool:
        if not this.entities.is_alive(e) or not this.entities.is_alive(parent):
            return false
        if e.index == parent.index:
            return false
        var cursor = parent
        var depth: ptr_uint = 0
        while depth < MAX_TRANSFORM_DEPTH:
            if cursor.index == e.index:
                return false
            let parent_ptr = this.transforms.get(cursor.index) else:
                break
            let parent_transform = unsafe: read(parent_ptr)
            if not parent_transform.has_parent:
                break
            if not this.entities.is_alive(parent_transform.parent):
                break
            cursor = parent_transform.parent
            depth += 1
        if depth >= MAX_TRANSFORM_DEPTH:
            return false
        let current_ptr = this.transforms.get(e.index) else:
            return false
        var current = unsafe: read(current_ptr)
        current.parent = parent
        current.has_parent = true
        this.transforms.set(e.index, current)
        return true

    public editable function clear_parent(e: entity.Entity) -> bool:
        if not this.entities.is_alive(e):
            return false
        let current_ptr = this.transforms.get(e.index) else:
            return false
        var current = unsafe: read(current_ptr)
        current.has_parent = false
        current.parent = zero[entity.Entity]
        this.transforms.set(e.index, current)
        return true

    public editable function set_sprite(e: entity.Entity, sprite: Sprite2D) -> bool:
        if not this.entities.is_alive(e):
            return false
        this.sprites.set(e.index, sprite)
        return true

    public editable function remove_sprite(e: entity.Entity) -> bool:
        if not this.entities.is_alive(e):
            return false
        return this.sprites.remove(e.index)

    public function sprite(e: entity.Entity) -> Option[Sprite2D]:
        if not this.entities.is_alive(e):
            return Option[Sprite2D].none
        let sprite_ptr = this.sprites.get(e.index) else:
            return Option[Sprite2D].none
        return Option[Sprite2D].some(value = unsafe: read(sprite_ptr))

    public editable function begin_tick() -> void:
        var offset: ptr_uint = 0
        while true:
            let next = this.transforms.next_present(offset) else:
                break
            let index = next
            offset = index + 1
            let world = this.world_transform_index(uint<-index) else:
                continue
            this.previous_transforms.set(uint<-index, world)

    function world_transform_index(index: uint) -> Option[Transform2D]:
        let local_ptr = this.transforms.get(index) else:
            return Option[Transform2D].none
        let local = unsafe: read(local_ptr)
        var chain: array[Transform2D, MAX_TRANSFORM_DEPTH]
        var depth: ptr_uint = 0
        var node = local
        while depth < MAX_TRANSFORM_DEPTH:
            chain[depth] = node
            depth += 1
            if not node.has_parent:
                break
            if not this.entities.is_alive(node.parent):
                break
            let parent_ptr = this.transforms.get(node.parent.index) else:
                break
            node = unsafe: read(parent_ptr)
        var result = chain[depth - 1]
        var cursor: ptr_int = ptr_int<-depth
        cursor -= 2
        while cursor >= 0:
            result = compose_transforms(result, chain[ptr_uint<-cursor])
            cursor -= 1
        return Option[Transform2D].some(value = result)

    function render_transform_index(index: uint, alpha: float) -> Option[Transform2D]:
        let current = this.world_transform_index(index) else:
            return Option[Transform2D].none
        let previous_ptr = this.previous_transforms.get(index) else:
            return Option[Transform2D].some(value = current)
        let previous = unsafe: read(previous_ptr)
        return Option[Transform2D].some(value = interpolate_transforms(
            previous,
            current,
            alpha,
        ))

    public editable function render(
        batch2d: ref[batch2d_mod.Batch2D],
        resources: ref[resources_mod.Resources],
        alpha: float = 1.0,
    ) -> ptr_uint:
        if not batch2d.is_ready():
            return 0
        var drawn: ptr_uint = 0
        var offset: ptr_uint = 0
        while true:
            let next = this.sprites.next_present(offset) else:
                break
            let index = next
            offset = index + 1
            let sprite_ptr = this.sprites.get(uint<-index) else:
                continue
            let sprite = unsafe: read(sprite_ptr)
            if not sprite.visible:
                continue
            let transform_opt = this.render_transform_index(uint<-index, alpha)
            let transform = transform_opt else:
                continue
            let scale = resolve_scale(transform.scale)
            var desc = batch2d_mod.SpriteDesc.create()
            desc.position = transform.position
            desc.rotation = transform.rotation
            desc.uv = sprite.uv
            desc.color = sprite.color
            desc.pivot = sprite.pivot
            desc.layer = sprite.layer
            desc.order = sprite.order
            desc.blend = sprite.blend
            desc.material = sprite.material
            desc.pass_id = sprite.pass_id
            if sprite.size.x > 0.0 and sprite.size.y > 0.0:
                desc.size = vec2(x = sprite.size.x * scale.x, y = sprite.size.y * scale.y)
            else:
                let info = resources.texture_info(sprite.texture) else:
                    continue
                let base_w = if sprite.size.x > 0.0: sprite.size.x else: float<-info.width
                let base_h = if sprite.size.y > 0.0: sprite.size.y else: float<-info.height
                desc.size = vec2(x = base_w * scale.x, y = base_h * scale.y)
            batch2d.draw_sprite(resources, sprite.texture, desc)
            drawn += 1
        return drawn
