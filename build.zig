const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const wasmTarget = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });

    const shared = b.createModule(.{ .root_source_file = b.path("examples/hello/shared/root.zig") });

    const app = b.createModule(.{
        .root_source_file = b.path("examples/hello/app/root.zig"),
        .imports = &.{.{ .name = "shared", .module = shared }},
    });

    const gen = b.addExecutable(.{
        .name = "gen",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/hello/gen/main.zig"),
            .target = b.graph.host,
            .imports = &.{
                .{ .name = "app", .module = app },
                .{ .name = "shared", .module = shared },
            },
        }),
    });

    const runGen = b.addRunArtifact(gen);
    const apiZig = runGen.addOutputFileArg("api.zig");

    const api = b.createModule(.{
        .root_source_file = apiZig,
        .imports = &.{
            .{ .name = "shared", .module = shared },
        },
    });

    const web = b.createModule(.{
        .root_source_file = b.path("examples/hello/web/root.zig"),
        .imports = &.{
            .{ .name = "shared", .module = shared },
            .{ .name = "api", .module = api },
        },
        .target = wasmTarget,
        .optimize = .small, // or safe or fast (we'll see)
    });

    const webExec = b.addExecutable(.{
        .name = "web",
        .root_module = web,
    });

    webExec.rdynamic = false;
    webExec.entry = .disabled;

    const engine = b.addExecutable(.{
        .name = "engine",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/hello/engine/main.zig"),
            .imports = &.{
                .{ .name = "shared", .module = shared },
                .{ .name = "app", .module = app },
            },
            .target = target,
            .optimize = optimize,
        }),
    });

    const engineArt = b.addInstallArtifact(engine, .{});
    const webArt = b.addInstallArtifact(webExec, .{});

    const install = b.getInstallStep();
    install.dependOn(&engineArt.step);
    install.dependOn(&webArt.step);

    const testStep = b.step("test", "run tests");

    const webEscapesRoot = b.addObject(.{
        .name = "web_escapes_root",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/hello/tests/boundary/web_escapes_root.zig"),
            .target = wasmTarget,
        }),
    });
    webEscapesRoot.expect_errors = .{ .contains = ":?:?: error: import of file outside module path" };

    const webImportsApp = b.addObject(.{
        .name = "web_imports_app",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/hello/tests/boundary/web_imports_app.zig"),
            .target = wasmTarget,
        }),
    });
    webImportsApp.expect_errors = .{ .contains = ":?:?: error: no module named 'app' available within module 'root'" };

    testStep.dependOn(&webEscapesRoot.step);
    testStep.dependOn(&webImportsApp.step);
}
