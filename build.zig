const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Library module.
    const lib_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Static library.
    const lib = b.addLibrary(.{
        .name = "sudoku",
        .linkage = .static,
        .root_module = lib_mod,
    });

    b.installArtifact(lib);

    // Executable module.
    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{
                .name = "sudoku_lib",
                .module = lib_mod,
            },
        },
    });

    // Executable.
    const exe = b.addExecutable(.{
        .name = "sudoku",
        .root_module = exe_mod,
    });

    b.installArtifact(exe);

    // Run executable.
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());

    // Forward arguments after "--".
    run_cmd.addPassthruArgs();

    const run_step = b.step("run", "Run the app");
    run_step.dependOn(&run_cmd.step);

    // Library unit tests.
    const lib_tests = b.addTest(.{
        .root_module = lib_mod,
    });

    const run_lib_tests = b.addRunArtifact(lib_tests);

    // Executable unit tests.
    const exe_tests = b.addTest(.{
        .root_module = exe_mod,
    });

    const run_exe_tests = b.addRunArtifact(exe_tests);

    // Test step.
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_lib_tests.step);
    test_step.dependOn(&run_exe_tests.step);
}
