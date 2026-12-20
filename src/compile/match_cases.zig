//! Source-level match queries for one checked document. Byte offsets and
//! pattern spellings belong to that build. No protocol or editor policy here.
const std = @import("std");
const base = @import("base");
const ModuleEnv = @import("can").ModuleEnv;
const BuildEnv = @import("compile_build.zig").BuildEnv;
const Allocator = std.mem.Allocator;

pub const Request = struct {
    selection: base.Region,
    max_cases: usize,

    fn includes(self: Request, region: base.Region) bool {
        const start = self.selection.start.offset;
        const end = self.selection.end.offset;
        return start < region.end.offset and
            (end > region.start.offset or (start == end and start == region.start.offset));
    }
};

pub const Cases = struct {
    region: base.Region,
    closing_brace: u32,
    first_pattern: ?u32,
    patterns: []const []const u8,
};

pub const Result = union(enum) {
    available: Cases,
    exceeds_budget: base.Region,
    incomplete: base.Region,
};

/// The build drains its reports before an editor can ask for actions.
/// Keep the checker's structured answers, never the rendered diagnostics.
pub const Index = struct {
    storage: base.SingleThreadArena.State = .{},
    entries: std.ArrayList(Entry) = .empty,

    const Entry = struct {
        region: base.Region,
        first_pattern: u32,
        patterns: ?[]const []const u8,
    };

    pub fn deinit(self: *Index, allocator: Allocator) void {
        self.storage.promote(allocator).deinit();
    }

    pub fn retain(self: *Index, allocator: Allocator, path: []const u8, drained: ?[]BuildEnv.DrainedModuleReports) Allocator.Error!void {
        var arena = self.storage.promote(allocator);
        defer self.storage = arena.state;
        const alloc = arena.allocator();
        for (drained orelse return) |entry| {
            if (!std.mem.eql(u8, entry.abs_path, path)) continue;
            for (entry.reports) |report| {
                const match = report.missing_match orelse continue;
                const patterns = if (match.patterns) |items| blk: {
                    const owned = try alloc.alloc([]const u8, items.len);
                    for (items, owned) |item, *dest| dest.* = try alloc.dupe(u8, item);
                    break :blk owned;
                } else null;
                try self.entries.append(alloc, .{ .region = match.region, .first_pattern = match.first_pattern, .patterns = patterns });
            }
        }
    }

    /// One answer per selected non-exhaustive site. No sites means an empty
    /// slice. Results borrow both the request arena and this document's index.
    pub fn query(self: *const Index, arena: Allocator, env: *const ModuleEnv, request: Request) Allocator.Error![]const Result {
        var answers: std.ArrayList(Result) = .empty;
        for (self.entries.items) |entry| {
            if (!request.includes(entry.region)) continue;
            const close = closingBrace(env, entry.region) orelse continue;
            const patterns = entry.patterns orelse {
                try answers.append(arena, .{ .incomplete = entry.region });
                continue;
            };
            try answers.append(arena, if (patterns.len > request.max_cases)
                .{ .exceeds_budget = entry.region }
            else
                .{ .available = .{ .region = entry.region, .closing_brace = close, .first_pattern = entry.first_pattern, .patterns = patterns } });
        }
        return answers.items;
    }
};

fn closingBrace(env: *const ModuleEnv, region: base.Region) ?u32 {
    const end = region.end.offset;
    const source = env.common.source;
    if (end <= region.start.offset or end > source.len or source[end - 1] != '}') return null;
    return end - 1;
}
