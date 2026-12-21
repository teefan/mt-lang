import std.string as string

## Component declaration used by the inspection contract example.
public attribute [struct] doc_component(id: str, version: int)
public attribute [field] doc_field(id: str, units: str)

## One demo component.
@[doc_component(id = "demo.item", version = 1)]
public struct Item:
    ## Display name.
    @[doc_field(id = "item.name", units = "text")]
    name: string.String

## Identifier alias retained distinctly in type output.
public type Id = int

## Generic box with a type parameter reference.
public struct Box[T]:
    value: T

## Demo enum with documentation on a member.
public enum State: ubyte
    ## Idle member.
    idle = 0
    busy = 1

## Demo variant with payload and empty arms.
public variant Shape:
    circle(radius: int)
    empty


## Demo function with an omitted default parameter.
public function helper(value: int = 1) -> bool:
    return value > 0
