const shared = @import("shared");

pub const Ctx = struct { dummy: u8 = 0 };

pub const routes = struct {
    pub fn getClient(ctx: *Ctx, in: shared.ClientQuery) !shared.Client {
        _ = ctx;
        return .{ .id = in.id, .name = "example" };
    }
};
