const api = @import("api");

export fn go() u32 {
    const q: api.getClient.In = .{ .id = 3 };
    return q.id;
}
