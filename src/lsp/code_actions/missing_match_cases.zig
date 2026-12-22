//! Translate complete checked match results into insertions.
const std = @import("std");
const Allocator = std.mem.Allocator;
const ModuleEnv = @import("can").ModuleEnv;
const cir_queries = @import("../cir_queries.zig");
const actions_mod = @import("mod.zig");
const base = @import("base");
const Document = @import("compile").CheckedDocument;
const pos = @import("../position.zig");

/// Offer a quick fix for each match whose complete edit fits the branch limit.
pub fn collect(ctx: actions_mod.Context, actions: *std.ArrayList(actions_mod.CodeAction)) Allocator.Error!void {
    const document = Document.init(ctx.module_env) orelse return;
    var arena = base.SingleThreadArena.init(ctx.allocator);
    defer arena.deinit();
    const results = try document.matchCases(arena.allocator(), ctx.allocator, .{
        .selection = ctx.selection,
        .max_cases = 64,
    });
    for (results) |result| {
        const match = switch (result) {
            .available => |cases| cases,
            .exceeds_budget, .unsupported, .invalid_condition => continue,
        };
        const edit = try renderMissingCases(ctx.allocator, ctx.module_env, match, document.renderer(), ctx.eol);
        errdefer ctx.allocator.free(edit.text);
        const range = cir_queries.regionToRange(ctx.module_env, .from_raw_offsets(edit.offset, edit.offset)) orelse {
            ctx.allocator.free(edit.text);
            continue;
        };
        const line = pos.lineContaining(ctx.module_env.getLineStartsAll(), match.region.start.offset);
        const title = try std.fmt.allocPrint(ctx.allocator, "Add missing match cases (line {d})", .{line + 1});
        errdefer ctx.allocator.free(title);
        try actions.append(ctx.allocator, .{ .title = title, .kind = "quickfix", .range = range, .new_text = edit.text });
    }
}

const Insertion = struct { offset: u32, text: []u8 };

/// Insert before the closing brace, leaving branch bodies and trailing
/// comments untouched. Preserve comma separation on a single line.
fn renderMissingCases(
    allocator: Allocator,
    env: *ModuleEnv,
    match: Document.Cases,
    renderer: @import("compile").pattern_render.Renderer,
    eol: []const u8,
) Allocator.Error!Insertion {
    const source = env.common.source;
    const start = match.region.start.offset;
    const lines = env.getLineStartsAll();
    const close = match.closing_brace;
    const close_line = lines[pos.lineContaining(lines, close)];
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (close_line <= start and match.first_pattern != null) {
        const body = std.mem.trimEnd(u8, source[start..close], " \t");
        for (match.patterns, 0..) |pattern, i| {
            if (i > 0 or !std.mem.endsWith(u8, body, ",")) try out.append(allocator, ',');
            try out.append(allocator, ' ');
            try renderer.append(allocator, &out, pattern);
            try out.appendSlice(allocator, " => ...");
        }
        return .{ .offset = start + @as(u32, @intCast(body.len)), .text = try out.toOwnedSlice(allocator) };
    }
    const own_line = std.mem.trim(u8, source[close_line..close], " \t").len == 0;
    const prefix = if (match.first_pattern) |first| source[lines[pos.lineContaining(lines, first)]..first] else "";
    const match_line = lines[pos.lineContaining(lines, start)];
    const before = source[match_line..start];
    const base_indent = before[0 .. before.len - std.mem.trimStart(u8, before, " \t").len];
    const inline_first = match.first_pattern == null or std.mem.trim(u8, prefix, " \t").len != 0;
    if (!own_line) try out.appendSlice(allocator, eol);
    for (match.patterns) |pattern| {
        try out.appendSlice(allocator, if (inline_first) base_indent else prefix);
        if (inline_first) try out.appendSlice(allocator, if (std.mem.endsWith(u8, base_indent, "\t")) "\t" else "    ");
        try renderer.append(allocator, &out, pattern);
        try out.appendSlice(allocator, " => ...");
        try out.appendSlice(allocator, eol);
    }
    if (!own_line) try out.appendSlice(allocator, base_indent);
    return .{ .offset = if (own_line) close_line else close, .text = try out.toOwnedSlice(allocator) };
}
