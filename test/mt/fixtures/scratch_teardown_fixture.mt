external

compiler_flag "-Itest/mt/fixtures"
compiler_flag "-DMT_SCRATCH_TEST_TELEMETRY"
include "scratch_teardown_fixture.h"


external function mt_scratch_register_teardown_probe() -> void
external function mt_scratch_probe_public_used() -> ptr_uint
external function mt_scratch_probe_public_reserved() -> ptr_uint
external function mt_scratch_probe_compiler_used() -> ptr_uint
external function mt_scratch_probe_compiler_reserved() -> ptr_uint
external function mt_scratch_probe_release_all() -> void
external function mt_scratch_probe_print(label: cstr, checksum: ptr_uint) -> void
external function mt_scratch_test_block_allocs() -> ptr_uint
