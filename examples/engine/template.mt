import std.engine as engine


function main() -> int:
    var config = engine.EngineConfig.create()
    config.title = "MilkTea Engine Template"
    config.width = 960
    config.height = 540
    config.hot_reload = true
    engine.init_with_config(config)
    defer: engine.shutdown()

    var elapsed: double = 0.0
    while engine.begin_frame():
        if engine.key_pressed(engine.KEY_ESCAPE):
            engine.request_quit()

        elapsed += engine.dt()
        engine.clear(engine.rgb(16ub, 20ub, 28ub))
        engine.draw_text("Hello, MilkTea!", 24.0, 24.0, 20.0, engine.WHITE)
        engine.end_frame()

    return 0
