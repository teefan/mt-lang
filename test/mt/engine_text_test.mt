import std.engine.gfx.resources as resources_mod
import std.engine.gfx.text as text_mod
import std.engine.handle as handle_mod
import std.fs as fs


function near(left: float, right: float) -> bool:
    let delta = left - right
    return delta > -0.01 and delta < 0.01


@[test]
function test_ttf_atlas_build_and_glyph_lookup() -> void:
    match fs.read_bytes("examples/raylib/resources/anonymous_pro_bold.ttf"):
        Result.failure as failure:
            var error = failure.error
            error.release()
            expect(false, "read TTF font")
            return
        Result.success as payload:
            var data = payload.value
            defer: data.release()
            let ranges = text_mod.default_ranges()
            let atlas_opt = text_mod.TtfAtlas.build(data.as_span(), 24.0, ranges.as_span())
            var atlas = atlas_opt else:
                expect(false, "build TTF atlas")
                return
            defer: atlas.release()
            expect_eq(atlas.width, text_mod.TTF_ATLAS_WIDTH)
            expect_eq(atlas.height, text_mod.TTF_ATLAS_HEIGHT)
            expect(atlas.glyph_count > 100)
            expect_eq(
                atlas.rgba.len(),
                ptr_uint<-text_mod.TTF_ATLAS_WIDTH
                    * ptr_uint<-text_mod.TTF_ATLAS_HEIGHT
                    * 4,
            )
            let glyph_a = atlas.find_glyph(65u) else:
                expect(false, "find glyph A")
                return
            expect(glyph_a.width > 0.0)
            expect(glyph_a.height > 0.0)
            expect(glyph_a.advance > 0.0)
            expect(glyph_a.uv.width > 0.0 and glyph_a.uv.height > 0.0)
            let glyph_e_acute = atlas.find_glyph(233u) else:
                expect(false, "find glyph e-acute")
                return
            expect_eq(glyph_e_acute.codepoint, 233u)
            expect(atlas.find_glyph(0x10FFFFu).is_none())

            let font = text_mod.Font(
                texture = handle_mod.Handle[resources_mod.Texture].invalid(),
                cell_width = 0u,
                cell_height = 0u,
                atlas_width = uint<-atlas.width,
                atlas_height = uint<-atlas.height,
                kind = text_mod.FontKind.ttf,
                base_size = 24.0,
                ascent = atlas.ascent,
                descent = atlas.descent,
                line_gap = atlas.line_gap,
                line_height_px = atlas.line_height,
                glyphs = atlas.glyphs,
                glyph_count = atlas.glyph_count,
            )
            let metrics = font.measure("Aé\nB", 24.0)
            expect(metrics.width > 0.0)
            expect_eq(metrics.line_count, 2u)
            expect(near(metrics.height, atlas.line_height * 2.0))
            let glyph_missing = font.glyph(0x10FFFFu)
            expect(glyph_missing.is_none())
