import std.engine.gfx.batch2d as batch2d_mod
import std.engine.gfx.resources as resources_mod
import std.engine.handle as handle_mod
import std.engine.scene as scene_mod
import std.engine.types as types_mod


function near(left: float, right: float) -> bool:
    let delta = left - right
    return delta > -0.001 and delta < 0.001


@[test]
function test_scene_spawn_destroy_and_components() -> void:
    var scene = scene_mod.Scene.create()
    defer: scene.release()
    expect_eq(scene.count(), 0)
    let e = scene.spawn_at(vec2(x = 10.0, y = 20.0))
    expect(scene.is_alive(e))
    expect_eq(scene.count(), 1)
    let transform = scene.transform(e) else:
        expect(false, "spawned transform")
        return
    expect(transform.position.x == 10.0 and transform.position.y == 20.0)
    expect(transform.scale.x == 1.0 and transform.scale.y == 1.0)

    var sprite = scene_mod.Sprite2D.create(handle_mod.Handle[resources_mod.Texture].invalid())
    sprite.size = vec2(x = 8.0, y = 8.0)
    sprite.color = types_mod.RED
    expect(scene.set_sprite(e, sprite))
    let stored = scene.sprite(e) else:
        expect(false, "stored sprite")
        return
    expect(stored.size.x == 8.0 and stored.size.y == 8.0)
    expect(stored.color == types_mod.RED)
    expect(scene.remove_sprite(e))
    expect(scene.sprite(e).is_none())

    expect(scene.destroy(e))
    expect(not scene.is_alive(e))
    expect_eq(scene.count(), 0)
    expect(not scene.destroy(e))
    expect(not scene.set_transform(e, scene_mod.Transform2D.create()))
    expect(scene.transform(e).is_none())


@[test]
function test_scene_parent_transform_and_cycles() -> void:
    var scene = scene_mod.Scene.create()
    defer: scene.release()
    let parent = scene.spawn_at(vec2(x = 100.0, y = 50.0))
    var parent_transform = scene_mod.Transform2D.create()
    parent_transform.position = vec2(x = 100.0, y = 50.0)
    parent_transform.rotation = 1.5707963267948966
    parent_transform.scale = vec2(x = 2.0, y = 2.0)
    expect(scene.set_transform(parent, parent_transform))
    let child = scene.spawn_at(vec2(x = 10.0, y = 0.0))
    expect(scene.set_parent(child, parent))
    let world = scene.transform(child) else:
        expect(false, "child world transform")
        return
    expect(near(world.position.x, 100.0))
    expect(near(world.position.y, 70.0))
    expect(near(world.rotation, 1.5707963267948966))
    expect(near(world.scale.x, 2.0))

    let grandchild = scene.spawn_at(vec2(x = 0.0, y = 5.0))
    expect(scene.set_parent(grandchild, child))
    let grandchild_world = scene.transform(grandchild) else:
        expect(false, "grandchild world transform")
        return
    expect(near(grandchild_world.position.x, 90.0))
    expect(near(grandchild_world.position.y, 70.0))

    expect(not scene.set_parent(parent, child))
    expect(not scene.set_parent(parent, parent))
    expect(not scene.set_parent(child, child))
    expect(scene.clear_parent(child))
    let local = scene.transform(child) else:
        expect(false, "child local transform")
        return
    expect(near(local.position.x, 10.0))
    expect(near(local.position.y, 0.0))
    expect(near(local.scale.x, 1.0))


@[test]
function test_scene_tick_interpolation() -> void:
    var scene = scene_mod.Scene.create()
    defer: scene.release()
    let e = scene.spawn_at(vec2(x = 0.0, y = 0.0))
    scene.begin_tick()
    expect(scene.set_transform(e, scene_mod.Transform2D.at(vec2(x = 10.0, y = 20.0))))
    let middle = scene.render_transform(e, 0.5) else:
        expect(false, "middle transform")
        return
    expect(near(middle.position.x, 5.0))
    expect(near(middle.position.y, 10.0))
    let end = scene.render_transform(e, 1.0) else:
        expect(false, "end transform")
        return
    expect(near(end.position.x, 10.0))
    let start = scene.render_transform(e, 0.0) else:
        expect(false, "start transform")
        return
    expect(near(start.position.x, 0.0))
    expect(scene.destroy(e))
    expect(scene.render_transform(e, 0.5).is_none())


@[test]
function test_sprite_sheet_frame_on_scene_sprite() -> void:
    let sheet = batch2d_mod.SpriteSheet.create(
        handle_mod.Handle[resources_mod.Texture].invalid(),
        16u,
        16u,
        4u,
        2u,
        2u,
        1u,
    )
    var sprite = scene_mod.Sprite2D.create(handle_mod.Handle[resources_mod.Texture].invalid())
    expect(sprite.set_sheet_frame(sheet, 5u))
    expect(sprite.size.x == 16.0 and sprite.size.y == 16.0)
    let uv = sheet.frame_uv(5u) else:
        expect(false, "sheet frame 5")
        return
    expect(near(sprite.uv.x, uv.x))
    expect(near(sprite.uv.y, uv.y))
    expect(near(sprite.uv.z, uv.z))
    expect(near(sprite.uv.w, uv.w))
    expect(not sprite.set_sheet_frame(sheet, 8u))
