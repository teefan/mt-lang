## Headless generative-image smoke.
##
## Loads the real vendored shared library through `std.ml.generative_image`,
## creates a lazy session without weights, checks the Qwen 2.1 Turbo and
## Z-Image Turbo presets, and writes a synthetic PNG.  No model weights, GPU
## sampler run, or display are needed; a missing library, a bad rpath, or a
## broken binding fails here.  The sdcpp_smoke gate builds and runs this in CI
## (CPU backend) and locally (CUDA when available).

import std.bytes as bytes
import std.fs as fs
import std.ml.generative_image as gen
import std.ml.image_model as model
import std.stdio as stdio


function main() -> int:
    match gen.load(model.Components.create()):
        Result.failure as failure:
            var error = failure.error
            error.release()
            stdio.print_format("stable-diffusion smoke: FAIL load\n")
            return 1
        Result.success as success:
            var session = success.value
            defer: session.close()

            let qwen = model.sampling_for(model.Family.qwen_image_2_1_turbo)
            if qwen.steps != 8 or int<-qwen.sigmas.count != 9:
                stdio.print_format("stable-diffusion smoke: FAIL qwen preset\n")
                return 1

            let z_image = model.sampling_for(model.Family.z_image_turbo)
            if z_image.steps != 8 or int<-z_image.sigmas.count != 0:
                stdio.print_format("stable-diffusion smoke: FAIL z-image preset\n")
                return 1

            var pixels = array[ubyte, 3](255, 0, 0)
            var image = gen.Image(
                width = 1,
                height = 1,
                channels = 3,
                pixels = bytes.Bytes.copy(unsafe: const_span[ubyte](
                    data = const_ptr[ubyte]<-ptr_of(pixels[0]),
                    len = 3,
                )),
            )
            defer: image.release()

            let path = "tmp/sdcpp-smoke.png"
            match image.save_png(path):
                Result.failure as failure:
                    var error = failure.error
                    error.release()
                    stdio.print_format("stable-diffusion smoke: FAIL png\n")
                    return 1
                Result.success:
                    pass
            let _ = fs.remove(path)

    stdio.print_format("stable-diffusion smoke: ok\n")
    return 0
