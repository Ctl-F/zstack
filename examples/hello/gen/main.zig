const std = @import("std");
const app = @import("app");
const shared = @import("shared");

fn sharedName(comptime T: type) ?[]const u8 {
    const sharedInfo = @typeInfo(shared).@"struct";

    inline for (sharedInfo.decl_names) |decl_name| {
        const v = @field(shared, decl_name);
        if (@TypeOf(v) == type and v == T) return decl_name;
    }
    return null;
}

fn compileErrorMessage(comptime sourceName: []const u8, comptime detailName: []const u8, comptime message: []const u8) noreturn {
    @compileError("Error:" ++ sourceName ++ ":" ++ detailName ++ ": " ++ message);
}

// this wont work for what I was thinking, but we can keep it here commented out if we ever do need to revive this
// const OptionalArgs = struct {
//     strictRoutesTable: bool = true, // enable to error on non-function declarations on the routes table
//
//     // match (name + "Opt") -> to declare the option in args
//     // match (name + "Result") -> to declare resulting value if option is set (for boolean params)
//     const strictRoutesTableOpt: []const u8 = "--no-strict";
//     const strictRoutesTableResult: bool = false;
//
//     fn apply(args: []const []const u8) @This() {
//         const thisInfo = @typeInfo(@This());
//         var flags = @This(){};
//
//         for (args) |arg| {
//             inline for (thisInfo.@"struct".decl_names) |decl| {
//                 if (std.mem.endsWith(u8, decl, "Opt")) {
//                     const flag = @field(@This(), decl);
//                     const fieldName = decl[0 .. decl.len - "Opt".len];
//                     const resultName = fieldName ++ "Result";
//
//                     if (std.mem.eql(u8, arg, flag)) {
//                         @field(flags, fieldName) = @field(@This(), resultName);
//                     }
//                 }
//             }
//         }
//     }
// };

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var aw: std.Io.Writer.Allocating = .init(init.gpa);
    defer aw.deinit();
    const w = &aw.writer;

    try w.writeAll(
        \\// GENERATED. DO NOT EDIT.
        \\const shared = @import("shared");
        \\
        \\
    );

    inline for (@typeInfo(app.routes).@"struct".decl_names) |name| {
        const f = @field(app.routes, name);

        // skip over non-function declarations rather than assuming that
        // only functions can exist in the routes table. I'm not ready to force
        // the routes table to only have functions on a policy level
        //
        const maybeFn = @typeInfo(@TypeOf(f));
        if (comptime maybeFn == .@"fn") {
            const info = maybeFn.@"fn";

            // TODO: decide whether or not to allow route types with multiple parameters
            // or functions that aren't routes. For now disallow

            if (info.param_types.len != 2) {
                comptime compileErrorMessage("app." ++ name, "fn", "Expected exactly two parameters.");
            }

            const inType = info.param_types[1].?;

            // validate that the output is an error union and grab the payload
            const outPayload = if (info.return_type) |retTy| blk: {
                const outInfo = @typeInfo(retTy);

                if (outInfo != .error_union) {
                    comptime compileErrorMessage("app." ++ name, "fn", "Expected an error union return type. Found: " ++ @typeName(retTy));
                }

                break :blk outInfo.error_union.payload;
            } else comptime compileErrorMessage("app." ++ name, "fn", "Expected a return type, none found.");

            const inString, const outString = comptime blk: {
                const i = sharedName(inType);
                const o = sharedName(outPayload);

                break :blk .{
                    i orelse compileErrorMessage("app." ++ name, @typeName(inType), "Could not find required type in shared module."),
                    o orelse compileErrorMessage("app." ++ name, @typeName(outPayload), "Could not find required type in shared module."),
                };
            };

            try w.print("pub const {s} = struct {{ pub const In = shared.{s}; pub const Out = shared.{s}; }};\n", .{
                name,
                inString,
                outString,
            });
        }
    }

    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = aw.written() });
}
