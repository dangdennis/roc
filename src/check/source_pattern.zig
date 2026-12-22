//! Source-level pattern shapes shared by coverage and constructor enumeration.
//! Only identifiers and literal locations refer back to the checked module.
//! No solver variables, opened types, or diagnostic text escape the query.
const std = @import("std");
const base = @import("base");
const exhaustive = @import("exhaustive.zig");
const Ident = base.Ident;
const Allocator = std.mem.Allocator;

/// A source pattern that can be rendered after the exhaustiveness walk ends.
pub const Pattern = union(enum) {
    wildcard,
    literal: base.Region,
    tag: Constructor,
    opaque_type: Constructor,
    tuple: []const Pattern,
    record: struct { names: []const Ident.Idx, values: []const Pattern },
    list: struct { elements: []const Pattern, rest_at: ?usize },

    /// A named constructor and its positional payloads.
    pub const Constructor = struct { name: Ident.Idx, args: []const Pattern };
    /// Reasons a complete source representation could not be produced.
    pub const Error = Allocator.Error || error{ ExceedsBudget, Unsupported };

    /// Copy only the printable shape into the result arena. Inputs can be
    /// released immediately after this call, including the walk's arena.
    pub fn fromCoverage(arena: Allocator, patterns: []const exhaustive.Pattern, literals: *const exhaustive.LiteralRegions, depth: usize) Error![]const Pattern {
        if (patterns.len == 0) return &.{};
        if (depth == 0) return error.ExceedsBudget;
        const result = try arena.alloc(Pattern, patterns.len);
        for (patterns, result) |pattern, *out| {
            out.* = switch (pattern) {
                .anything => .wildcard,
                .literal => |lit| .{ .literal = literals.get(lit) orelse return error.Unsupported },
                .list => |list| .{ .list = .{
                    .elements = try fromCoverage(arena, list.elements, literals, depth - 1),
                    .rest_at = switch (list.arity) {
                        .exact => null,
                        .slice => |slice| slice.prefix,
                    },
                } },
                .ctor => |ctor| blk: {
                    const args = try fromCoverage(arena, ctor.args, literals, depth - 1);
                    const family = ctor.union_info;
                    break :blk switch (family.render_as) {
                        .tuple => .{ .tuple = args },
                        .record => |record| .{ .record = .{ .names = try arena.dupe(Ident.Idx, record.names), .values = args } },
                        .tag => tag: {
                            const name = family.alternatives[ctor.tag_id.toInt()].name.tag;
                            if (name.isNone()) break :tag .wildcard;
                            break :tag .{ .tag = .{ .name = name, .args = args } };
                        },
                        .opaque_type => .{ .opaque_type = .{ .name = family.alternatives[ctor.tag_id.toInt()].name.opaque_type, .args = args } },
                    };
                },
            };
        }
        return result;
    }
};
