# Spec: docs/language-manual.md §3.2 Constants and variables

function parse(ok: bool) -> Result[int, str]:
    if ok:
        return Result[int, str].success(value = 7)
    return Result[int, str].failure(error = "bad")

function use(ok: bool) -> Result[int, str]:
    let value = try parse(ok)
    return Result[int, str].success(value = value + 1)

function main() -> int:
    match use(true):
        Result.success as ok:
            if ok.value != 8:
                return 1
        Result.failure:
            return 2
    match use(false):
        Result.success:
            return 3
        Result.failure as err:
            if err.error != "bad":
                return 4
    return 0
