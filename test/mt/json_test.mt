# In-language tests for std.json ownership and cloning.

import std.json as json
import std.string as string

@[test]
function test_json_clone_is_independent() -> void:
    match json.parse("{\"name\":\"milk\",\"items\":[1,2],\"nested\":{\"ok\":true}}"):
        Result.failure as payload:
            var error = payload.error
            error.release()
            expect(false, "json parse failed")
        Result.success as payload:
            var original = payload.value
            var cloned = json.clone_value(original)
            json.release_value(original)
            match json.render(cloned):
                Result.failure as render_payload:
                    var error = render_payload.error
                    error.release()
                    json.release_value(cloned)
                    expect(false, "json render failed")
                Result.success as render_payload:
                    var rendered = render_payload.value
                    expect(rendered.as_str().find_substring("\"name\":\"milk\"").is_some())
                    expect(rendered.as_str().find_substring("\"items\":[1,2]").is_some())
                    expect(rendered.as_str().find_substring("\"ok\":true").is_some())
                    rendered.release()
                    json.release_value(cloned)
