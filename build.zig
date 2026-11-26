const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const module = b.addModule("zshortuuid", .{
        .root_source_file = b.path("src/shortuuid.zig"),
        .target = target,
        .optimize = optimize,
    });

    const module_tests = b.addTest(.{
        .root_module = module,
    });
    const run_module_tests = b.addRunArtifact(module_tests);

    const compatibility_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/shortuuid_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "zshortuuid", .module = module },
            },
        }),
    });
    const run_compatibility_tests = b.addRunArtifact(compatibility_tests);

    const test_step = b.step("test", "Run unit and Go compatibility tests");
    test_step.dependOn(&run_module_tests.step);
    test_step.dependOn(&run_compatibility_tests.step);

    const bench = b.addExecutable(.{
        .name = "zshortuuid-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/bench.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "zshortuuid", .module = module },
            },
        }),
    });
    const run_bench = b.addRunArtifact(bench);
    const bench_step = b.step("bench", "Run allocation-free encoding benchmarks");
    bench_step.dependOn(&run_bench.step);
}
