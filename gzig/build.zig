const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const portable = b.option(bool, "portable", "Build single-file Windows GUI portable binary (no console window, stripped)") orelse false;

    const gzig_dep = b.dependency("gzig", .{
        .target = target,
        .optimize = optimize,
    });

    const root_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = if (portable) true else null,
        .imports = &.{
            .{ .name = "gzig", .module = gzig_dep.module("gzig") },
        },
    });

    const exe = b.addExecutable(.{
        .name = "ctdozlite-gzig",
        .root_module = root_mod,
    });
    if (portable and target.result.os.tag == .windows) {
        exe.subsystem = .windows;
    }
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    if (b.args) |args| run_cmd.addArgs(args);
    b.step("run", "Run ctdozlite-gzig desktop client").dependOn(&run_cmd.step);

    const tests = b.addTest(.{
        .root_module = root_mod,
    });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Run protocol, crypto, and 100-frame headless GZig benchmark tests").dependOn(&run_tests.step);
}
