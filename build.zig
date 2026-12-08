const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const dnf_mod = b.createModule(.{
        .root_source_file = b.path("src/dnf/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const term_mod = b.createModule(.{
        .root_source_file = b.path("src/term/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const app_mod = b.createModule(.{
        .root_source_file = b.path("src/app/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "dnf", .module = dnf_mod },
            .{ .name = "term", .module = term_mod },
        },
    });

    const exe = b.addExecutable(.{
        .name = "dnfscope",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "dnf", .module = dnf_mod },
                .{ .name = "term", .module = term_mod },
                .{ .name = "app", .module = app_mod },
            },
        }),
    });

    b.installArtifact(exe);

    const run_step = b.step("run", "Run dnfscope");
    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);
    run_cmd.step.dependOn(b.getInstallStep());

    const test_step = b.step("test", "Run all unit tests");

    const term_tests = b.addTest(.{ .root_module = term_mod });
    const dnf_tests = b.addTest(.{ .root_module = dnf_mod });
    const app_tests = b.addTest(.{ .root_module = app_mod });
    const main_tests = b.addTest(.{ .root_module = exe.root_module });

    test_step.dependOn(&b.addRunArtifact(term_tests).step);
    test_step.dependOn(&b.addRunArtifact(dnf_tests).step);
    test_step.dependOn(&b.addRunArtifact(app_tests).step);
    test_step.dependOn(&b.addRunArtifact(main_tests).step);

    const fmt_paths = [_]std.Build.LazyPath{
        b.path("src"),
        b.path("build.zig"),
        b.path("build.zig.zon"),
    };

    const fmt_step = b.step("fmt", "Format all Zig source files");
    fmt_step.dependOn(&b.addFmt(.{
        .paths = &fmt_paths,
    }).step);

    const fmt_check = b.addFmt(.{
        .paths = &fmt_paths,
        .check = true,
    });

    const check_step = b.step("check", "Run formatting check, full compilation, and all tests");
    check_step.dependOn(&fmt_check.step);
    check_step.dependOn(b.getInstallStep());
    check_step.dependOn(test_step);
}
