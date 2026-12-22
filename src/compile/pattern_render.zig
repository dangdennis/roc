//! Roc spelling of source patterns. Layout of branches and branch bodies is
//! chosen by the consumer. Literal regions belong to the same checked source.
const std = @import("std");
const base = @import("base");
const Pattern = @import("check").SourcePattern;
const Allocator = std.mem.Allocator;

/// Resolve identifier and literal spelling against one source revision.
pub const Renderer = struct {
    idents: *const base.Ident.Store,
    source: []const u8,

    /// Append a single pattern without a branch arrow, body or line ending.
    pub fn append(self: Renderer, alloc: Allocator, out: *std.ArrayList(u8), pattern: Pattern) Allocator.Error!void {
        switch (pattern) {
            .wildcard => try out.append(alloc, '_'),
            .literal => |region| try out.appendSlice(alloc, self.source[region.start.offset..region.end.offset]),
            .tag, .opaque_type => |ctor| {
                try out.appendSlice(alloc, self.idents.getText(ctor.name));
                if (ctor.args.len != 0) {
                    if (pattern == .opaque_type) try out.append(alloc, '.');
                    try self.sequence(alloc, out, '(', ctor.args, null, ')');
                }
            },
            .tuple => |elems| try self.sequence(alloc, out, '(', elems, null, ')'),
            .list => |list| try self.sequence(alloc, out, '[', list.elements, list.rest_at, ']'),
            .record => |record| {
                try out.appendSlice(alloc, "{ ");
                for (record.names, record.values, 0..) |name, value, i| {
                    if (i != 0) try out.appendSlice(alloc, ", ");
                    try out.appendSlice(alloc, self.idents.getText(name));
                    try out.appendSlice(alloc, ": ");
                    try self.append(alloc, out, value);
                }
                try out.appendSlice(alloc, " }");
            },
        }
    }

    fn sequence(self: Renderer, alloc: Allocator, out: *std.ArrayList(u8), open: u8, items: []const Pattern, rest: ?usize, close: u8) Allocator.Error!void {
        try out.append(alloc, open);
        var index: usize = 0;
        for (0..items.len + @as(usize, @intFromBool(rest != null))) |i| {
            if (i != 0) try out.appendSlice(alloc, ", ");
            if (rest == i) {
                try out.appendSlice(alloc, "..");
            } else {
                try self.append(alloc, out, items[index]);
                index += 1;
            }
        }
        try out.append(alloc, close);
    }
};

test "source patterns retain exact literal spelling and the position of a list rest" {
    const alloc = std.testing.allocator;
    var idents = try base.Ident.Store.initCapacity(alloc, 2);
    defer idents.deinit(alloc);
    const tag = try idents.insert(alloc, try base.Ident.from_bytes("Ok"));
    const name = try idents.insert(alloc, try base.Ident.from_bytes("items"));
    const renderer = Renderer{ .idents = &idents, .source = "1.50" };
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);
    const list: Pattern = .{ .list = .{ .elements = &.{ .wildcard, .{ .literal = .from_raw_offsets(0, 4) } }, .rest_at = 1 } };
    const record: Pattern = .{ .record = .{ .names = &.{name}, .values = &.{list} } };
    try renderer.append(alloc, &out, .{ .tag = .{ .name = tag, .args = &.{record} } });
    try std.testing.expectEqualStrings("Ok({ items: [_, .., 1.50] })", out.items);
}
