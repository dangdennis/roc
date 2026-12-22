//! The edit that adds a `match`'s missing cases.
//!
//! The compiler decides which patterns are missing and how they are spelled.
//! This decides where the branches go and how they are laid out.

const std = @import("std");
const base = @import("base");
const can = @import("can");
const compile = @import("compile");
const pos = @import("position.zig");

const Allocator = std.mem.Allocator;
const ModuleEnv = can.ModuleEnv;

/// The most branches one edit adds. Past this, a catch-all is what the author
/// wants, so nothing is offered.
const max_cases = 64;

/// Text to insert at a byte offset.
pub const Insertion = struct {
    offset: u32,
    /// Owned by whoever holds it.
    new_text: []u8,
};

/// Build the edit that adds every case `match_expr` is missing, or null when
/// it is missing none or they cannot all be written.
///
/// Branches go before the closing brace, leaving what the author wrote,
/// comments included, untouched.
pub fn missingCasesInsertion(
    allocator: Allocator,
    env: *ModuleEnv,
    match_expr: can.CIR.Expr.Idx,
    eol: []const u8,
) Allocator.Error!?Insertion {
    var arena = base.SingleThreadArena.init(allocator);
    defer arena.deinit();
    const cases = try compile.MissingCases.missingCases(arena.allocator(), allocator, env, match_expr, max_cases) orelse return null;
    if (cases.len == 0) return null;

    const source = env.common.source;
    const region = env.store.getExprRegion(match_expr);
    const start = region.start.offset;
    const close = region.end.offset - 1;
    std.debug.assert(source[close] == '}');

    const branches = env.store.sliceMatchBranches(env.store.getSourceExpr(match_expr).e_match.branches);
    const first: ?u32 = if (branches.len == 0) null else blk: {
        const patterns = env.store.sliceMatchBranchPatterns(env.store.getMatchBranch(branches[0]).patterns);
        break :blk env.store.getPatternRegion(env.store.getMatchBranchPattern(patterns[0]).pattern).start.offset;
    };

    const lines = env.getLineStartsAll();
    const close_line = lines[pos.lineContaining(lines, close)];
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    if (close_line <= start and first != null) {
        // Written on one line: stay on it, separated by commas.
        const body = std.mem.trimEnd(u8, source[start..close], " \t");
        for (cases, 0..) |case, i| {
            if (i > 0 or !std.mem.endsWith(u8, body, ",")) try out.append(allocator, ',');
            try out.print(allocator, " {s} => ...", .{case});
        }
        return .{ .offset = start + @as(u32, @intCast(body.len)), .new_text = try out.toOwnedSlice(allocator) };
    }

    // One branch per line, indented like the first branch when it opens its
    // line, and otherwise one level in from the line the match is on.
    const before_first = if (first) |offset| source[lines[pos.lineContaining(lines, offset)]..offset] else "";
    const match_line = source[lines[pos.lineContaining(lines, start)]..start];
    const base_indent = match_line[0 .. match_line.len - std.mem.trimStart(u8, match_line, " \t").len];
    const first_opens_line = first != null and std.mem.trim(u8, before_first, " \t").len == 0;
    const indent = if (first_opens_line) before_first else base_indent;
    const extra: []const u8 = if (first_opens_line) "" else if (std.mem.endsWith(u8, base_indent, "\t")) "\t" else "    ";

    const brace_opens_line = std.mem.trim(u8, source[close_line..close], " \t").len == 0;
    if (!brace_opens_line) try out.appendSlice(allocator, eol);
    for (cases) |case| try out.print(allocator, "{s}{s}{s} => ...{s}", .{ indent, extra, case, eol });
    if (!brace_opens_line) try out.appendSlice(allocator, base_indent);
    return .{ .offset = if (brace_opens_line) close_line else close, .new_text = try out.toOwnedSlice(allocator) };
}
