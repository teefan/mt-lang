# expect-error: unknown module string in type string.String
# expect-error: unknown module input in type input.InputSnapshot
public struct Snapshot:
    name: Option[string.String]
    input: input.InputSnapshot


public function wrap(value: Option[string.String]) -> Option[input.InputSnapshot]:
    return Option.none
