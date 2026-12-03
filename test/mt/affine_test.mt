# In-language tests for the opt-in affine type attribute.

@[affine]
struct AffineBuffer:
    value: int

extending AffineBuffer:
    public editable function drop() -> void:
        this.value = 0


@[test]
function test_affine_attribute_is_reflected() -> void:
    expect(has_attribute(AffineBuffer, affine))
