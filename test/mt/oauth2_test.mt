import std.oauth2 as oauth2


@[test]
function test_config_affine_authorization_url() -> void:
    var scopes = array[str, 2]("read", "write")
    let config = oauth2.create_config(
        "client",
        "secret",
        "https://auth.example/authorize",
        "https://auth.example/token",
        "https://app.example/callback",
        scopes.as_span()
    )
    var url = oauth2.build_authorization_url(config, "state", Option[str].none)
    expect(url.as_str().starts_with("https://auth.example/authorize?"))
    url.release()


@[test]
function test_pkce_pair_affine_result() -> void:
    var parsed = oauth2.generate_pkce()
    expect(parsed.is_success())
    var pair = parsed.take_success()
    expect(pair.verifier.len() > 0)
    expect(pair.challenge.len() > 0)


@[test]
function test_generate_state_affine_result() -> void:
    var parsed = oauth2.generate_state()
    expect(parsed.is_success())
    var state = parsed.take_success()
    expect(state.len() > 0)
    state.release()
