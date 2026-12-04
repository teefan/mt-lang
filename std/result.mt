# Standard library: Result type
#
# Result[T, E] represents a fallible computation:
# either Success(T) or Failure(E).
# Imported automatically as part of the language prelude.

import std.mem.heap as heap
import std.option
import std.ownership as ownership

public variant Result[T, E]:
    success(value: T)
    failure(error: E)

extending Result[T, E]:
    ## Returns true when the result holds a success value.
    public function is_success() -> bool:
        match this:
            Result.success:
                return true
            Result.failure:
                return false

    ## Returns true when the result holds a failure value.
    public function is_failure() -> bool:
        match this:
            Result.success:
                return false
            Result.failure:
                return true

    ## Returns the success value or aborts via fatal.
    public function unwrap() -> T:
        match this:
            Result.success as payload:
                return payload.value
            Result.failure:
                fatal(c"called Result.unwrap on a failure value")

    ## Returns the success value or aborts with the given message.
    public function expect(msg: str) -> T:
        match this:
            Result.success as payload:
                return payload.value
            Result.failure:
                fatal(msg)

    ## Returns the failure error value or aborts via fatal.
    public function unwrap_error() -> E:
        match this:
            Result.success:
                fatal(c"called Result.unwrap_error on a success value")
            Result.failure as payload:
                return payload.error

    ## Returns the failure error value or aborts with the given message.
    public function expect_error(msg: str) -> E:
        match this:
            Result.success:
                fatal(msg)
            Result.failure as payload:
                return payload.error

    ## Returns the success value or a default.
    public function unwrap_or(default: T) -> T:
        match this:
            Result.success as payload:
                return payload.value
            Result.failure:
                return default

    ## Returns the success value or calls a fallback closure with the error.
    public function unwrap_or_else(f: proc(error: E) -> T) -> T:
        match this:
            Result.success as payload:
                return payload.value
            Result.failure as payload:
                return f(error=payload.error)

    ## Maps the error through a closure while preserving the success value.
    public function map_error[F](f: proc(error: E) -> F) -> Result[T, F]:
        match this:
            Result.success as payload:
                return Result[T, F].success(value = payload.value)
            Result.failure as payload:
                return Result[T, F].failure(error = f(payload.error))

    ## Converts the result into an Option, discarding the error.
    public function ok() -> Option[T]:
        match this:
            Result.success as payload:
                return Option[T].some(value = payload.value)
            Result.failure:
                return Option[T].none

    ## Converts the failure into an Option, discarding the success value.
    public function error() -> Option[E]:
        match this:
            Result.success:
                return Option[E].none
            Result.failure as payload:
                return Option[E].some(value = payload.error)

    ## Drops the contained success value or error.
    public editable function drop() -> void:
        match this:
            Result.success as payload:
                drop_element(ptr_of(payload.value))
            Result.failure as payload:
                drop_element(ptr_of(payload.error))


## Affine result storage. Exactly one of `value`/`error` is present while the
## result is live; both are absent after `take_success`/`take_error`.
@[affine]
public struct AffineResult[T, E]:
    value: Option[T]
    error: Option[E]


extending AffineResult[T, E]:
    public editable function is_success() -> bool:
        return this.value.is_some()


    public editable function is_failure() -> bool:
        return this.error.is_some()


    public editable function is_taken() -> bool:
        return this.value.is_none() and this.error.is_none()


    public editable function take_success() -> T:
        return this.value.take()


    public editable function take_error() -> E:
        return this.error.take()


    public editable function drop() -> void:
        this.value.drop()
        this.error.drop()


public function affine_success[T, E](consuming value: T) -> AffineResult[T, E]:
    return AffineResult[T, E](
        value = Option[T].some(value = value),
        error = Option[E].none
    )


public function affine_failure[T, E](consuming error: E) -> AffineResult[T, E]:
    return AffineResult[T, E](
        value = Option[T].none,
        error = Option[E].some(value = error)
    )
