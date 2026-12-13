## Headless stable-diffusion.cpp binding smoke.
##
## Loads the real vendored shared library, creates a lazy context, and frees it.
## No model weights, GPU sampler run, or display are needed; a missing library,
## a bad rpath, or a broken binding fails here.  The sdcpp_smoke gate builds and
## runs this in CI (CPU backend) and locally (CUDA when available).

import std.stable_diffusion as sd
import std.stdio as stdio


function main() -> int:
    let opts = sd.ctx_opt_create() else:
        stdio.print_format("stable-diffusion smoke: FAIL opt create\n")
        return 1

    var ctx: ptr[sd.ctx_t]
    let rc = sd.ctx_create(opts, ptr_of(ctx))
    sd.opt_free(opts)
    if rc != 0:
        stdio.print_format("stable-diffusion smoke: FAIL ctx create\n")
        return 1

    sd.ctx_free(ctx)
    stdio.print_format("stable-diffusion smoke: ok\n")
    return 0
