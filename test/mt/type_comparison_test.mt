## Compile-time type comparisons resolve local, imported, and constructed type
## identities including module qualification and generic type arguments.

import std.json.codec as codec
import std.json.strict as strict
import std.string as string
import std.vec as vec


struct Box:
    value: int


struct String:
    value: int


function is_box[T]() -> bool:
    when T == Box:
        true:
            return true
    return false


function is_std_string[T]() -> bool:
    when T == string.String:
        true:
            return true
    return false


function is_local_string[T]() -> bool:
    when T == String:
        true:
            return true
    return false


function is_int_vec[T]() -> bool:
    when T == vec.Vec[int]:
        true:
            return true
    return false


function is_str_vec[T]() -> bool:
    when T == vec.Vec[str]:
        true:
            return true
    return false


function is_opt_int[T]() -> bool:
    when T == Option[int]:
        true:
            return true
    return false


function is_opt_int_vec[T]() -> bool:
    when T == Option[vec.Vec[int]]:
        true:
            return true
    return false


function is_vec_opt_int[T]() -> bool:
    when T == vec.Vec[Option[int]]:
        true:
            return true
    return false


function is_int[T]() -> bool:
    when T == int:
        true:
            return true
    return false


function is_strict_error[T]() -> bool:
    when T == strict.Error:
        true:
            return true
    return false


function is_codec_error[T]() -> bool:
    when T == codec.Error:
        true:
            return true
    return false


@[test]
function test_named_type_identities_are_module_qualified() -> void:
    expect(is_box[Box]())
    expect(not is_box[string.String]())
    expect(not is_box[strict.Error]())

    expect(is_std_string[string.String]())
    expect(not is_std_string[String]())
    expect(is_local_string[String]())
    expect(not is_local_string[string.String]())

    expect(is_strict_error[strict.Error]())
    expect(not is_strict_error[codec.Error]())
    expect(is_codec_error[codec.Error]())
    expect(not is_codec_error[strict.Error]())


@[test]
function test_constructed_type_arguments_are_compared() -> void:
    expect(is_int_vec[vec.Vec[int]]())
    expect(not is_int_vec[vec.Vec[str]]())
    expect(is_str_vec[vec.Vec[str]]())
    expect(not is_str_vec[vec.Vec[int]]())
    expect(is_opt_int[Option[int]]())
    expect(not is_opt_int[Option[str]]())
    expect(not is_opt_int[Option[vec.Vec[int]]]())
    expect(is_opt_int_vec[Option[vec.Vec[int]]]())
    expect(not is_opt_int_vec[Option[vec.Vec[str]]]())
    expect(not is_opt_int_vec[vec.Vec[int]]())
    expect(is_vec_opt_int[vec.Vec[Option[int]]]())
    expect(not is_vec_opt_int[vec.Vec[Option[str]]]())
    expect(is_int[int]())
    expect(not is_int[str]())
    expect(not is_int[long]())
