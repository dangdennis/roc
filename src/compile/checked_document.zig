//! Read-only queries over one checked source revision. The build owns the
//! module, its source index and its sealed types for exactly the same lifetime.
const std = @import("std");
const base = @import("base");
const can = @import("can");
const check = @import("check");
const exhaustive = check.exhaustive;
const Allocator = std.mem.Allocator;
const Renderer = @import("pattern_render.zig").Renderer;
const Self = @This();

env: *const can.ModuleEnv,

/// Only a sealed module may be queried.
pub fn init(env: *const can.ModuleEnv) ?Self {
    if (!env.types.isSealed()) return null;
    return .{ .env = env };
}

/// Resolve names and literal regions against this document's source.
pub fn renderer(self: Self) Renderer {
    return .{ .idents = self.env.getIdentStoreConst(), .source = self.env.common.source };
}

/// Source selection in bytes and limits for each matching expression.
pub const Request = struct {
    selection: base.Region,
    max_cases: usize,
    max_depth: usize = 32,
    mode: enum { missing, enumerate_empty, both } = .both,

    fn includes(self: Request, region: base.Region) bool {
        const start = self.selection.start.offset;
        const end = self.selection.end.offset;
        if (start == end) return region.start.offset <= start and start < region.end.offset;
        return start < region.end.offset and end > region.start.offset;
    }
};

/// A complete set of patterns and the source locations needed for insertion.
pub const Cases = struct {
    region: base.Region,
    closing_brace: u32,
    first_pattern: ?u32,
    patterns: []const check.SourcePattern,
};

/// One answer per selected match. A failed query never includes a partial edit.
pub const Result = union(enum) {
    available: Cases,
    exceeds_budget: base.Region,
    unsupported: base.Region,
    invalid_condition: base.Region,
};

/// Borrow the document and the caller's result arena. Per-match scratch
/// storage is released before the next site, even for a whole-file request.
pub fn matchCases(self: Self, arena: Allocator, scratch: Allocator, request: Request) Allocator.Error![]const Result {
    var results: std.ArrayList(Result) = .empty;
    const store = &self.env.store;
    for (self.env.incomplete_matches.items()) |site| {
        const region = store.getExprRegion(site.expr);
        if (!request.includes(region)) continue;
        const end = region.end.offset;
        if (end <= region.start.offset or end > self.env.common.source.len or self.env.common.source[end - 1] != '}') continue;
        const match = store.getSourceExpr(site.expr).e_match;
        const empty = match.branches.span.len == 0;
        if (empty and request.mode == .missing) continue;
        if (!empty and request.mode == .enumerate_empty) continue;
        const patterns = (if (empty)
            exhaustive.enumerateCases(arena, self.env, match.cond, request.max_cases, request.max_depth)
        else
            self.missing(arena, scratch, site, match, request)) catch |err| {
            try results.append(arena, switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Unsupported => .{ .unsupported = region },
                error.InvalidCondition => .{ .invalid_condition = region },
                error.ExceedsBudget => .{ .exceeds_budget = region },
            });
            continue;
        };
        if (patterns.len == 0) continue;
        const first_pattern = if (empty) null else blk: {
            const branch = store.getMatchBranch(store.matchBranchSlice(match.branches)[0]);
            const first = store.getMatchBranchPattern(store.sliceMatchBranchPatterns(branch.patterns)[0]);
            break :blk store.getPatternRegion(first.pattern).start.offset;
        };
        try results.append(arena, .{ .available = .{
            .region = region,
            .closing_brace = end - 1,
            .first_pattern = first_pattern,
            .patterns = patterns,
        } });
    }
    return results.items;
}

const QueryError = check.SourcePattern.Error || error{InvalidCondition};

fn missing(self: Self, arena: Allocator, scratch: Allocator, site: can.ModuleEnv.IncompleteMatch, match: can.CIR.Expr.Match, request: Request) QueryError![]const check.SourcePattern {
    const env = self.env;
    var walk = base.SingleThreadArena.init(scratch);
    defer walk.deinit();
    var cache = exhaustive.NominalOpenCache.init(scratch);
    defer cache.deinit();
    var literals: exhaustive.LiteralRegions = .empty;
    const tags = if (site.constructed) |span| env.match_constructed_tags.sliceRange(span) else null;
    const coverage = exhaustive.checkMatchWithOptions(&walk, &env.types, env, &env.store, .{
        .idents = env.getIdentStoreConst(),
        .open_cache = &cache,
        .builtin_module = env.idents.builtin_module,
        .list = env.idents.list,
        .builtin_list = env.idents.builtin_list,
    }, match.branches, can.ModuleEnv.varFrom(match.cond), env.store.getExprRegion(site.expr), tags, .{
        .max_missing_patterns = request.max_cases,
        .literal_regions = &literals,
    }) catch |err| switch (err) {
        error.TypeError => return error.InvalidCondition,
        error.OutOfMemory => return error.OutOfMemory,
    };
    if (coverage.unlisted_missing != .none) return error.ExceedsBudget;
    return check.SourcePattern.fromCoverage(arena, coverage.missing_patterns, &literals, request.max_depth);
}

const BuildEnv = @import("compile_build.zig").BuildEnv;
const TestBuild = struct {
    tmp: std.testing.TmpDir,
    build: BuildEnv,
    document: Self,

    fn open(self: *TestBuild, source: []const u8) !void {
        const alloc = std.testing.allocator;
        const io = std.testing.io;
        self.tmp = std.testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        try self.tmp.dir.writeFile(io, .{ .sub_path = "Test.roc", .data = source });
        const cwd = try self.tmp.dir.realPathFileAlloc(io, ".", alloc);
        defer alloc.free(cwd);
        const path = try self.tmp.dir.realPathFileAlloc(io, "Test.roc", alloc);
        defer alloc.free(path);
        self.build = try BuildEnv.init(alloc, .single_threaded, 1, @import("roc_target").RocTarget.detectNative(), cwd, io, .lss);
        errdefer self.build.deinit();
        try self.build.build(path);
        const state = self.build.findModuleByPath(path) orelse return error.TestUnexpectedResult;
        self.document = init(state.moduleEnv() orelse return error.TestUnexpectedResult) orelse return error.TestUnexpectedResult;
    }

    fn deinit(self: *TestBuild) void {
        self.build.deinit();
        self.tmp.cleanup();
    }
};

test "a sealed document answers repeated coverage queries after all reports are freed" {
    var t: TestBuild = undefined;
    try t.open(
        \\module [label, other]
        \\label : [A, B, C, D, E, F, G, H, I, J] -> Str
        \\label = |tag| match tag { A => "a" }
        \\other : Bool -> Str
        \\other = |b| match b { _ => "done" }
    );
    defer t.deinit();
    const document = t.document;
    const reports = try t.build.drainReports();
    t.build.freeDrainedReports(reports);
    const alloc = std.testing.allocator;
    const selection: base.Region = .from_raw_offsets(0, @intCast(document.env.common.source.len));
    for ([_]usize{ 8, 9, 1, 64 }) |budget| {
        var arena = base.SingleThreadArena.init(alloc);
        defer arena.deinit();
        const results = try document.matchCases(arena.allocator(), alloc, .{ .selection = selection, .max_cases = budget });
        try std.testing.expectEqual(1, results.len);
        if (budget < 9) {
            try std.testing.expect(results[0] == .exceeds_budget);
        } else {
            const cases = results[0].available;
            try std.testing.expectEqual(9, cases.patterns.len);
            var text: std.ArrayList(u8) = .empty;
            defer text.deinit(alloc);
            try document.renderer().append(alloc, &text, cases.patterns[0]);
            try std.testing.expectEqualStrings("B", text.items);
        }
    }
}

test "checked document renders complete patterns which parse and cover the selected match" {
    const alloc = std.testing.allocator;
    const sources = [_][]const u8{
        "module [label]\nlabel : [Ready, Busy(Str), Done] -> Str\nlabel = |x| match x { Ready => \"yes\" }",
        "module [label]\nlabel : (Bool, Bool) -> Str\nlabel = |x| match x { (True, _) => \"yes\" }",
        "module [label]\nlabel : { flag : Bool } -> Str\nlabel = |x| match x { { flag: True } => \"yes\" }",
        "module [label]\nlabel : List(Bool) -> Str\nlabel = |x| match x { [] => \"empty\" }",
    };
    for (sources) |source| {
        var t: TestBuild = undefined;
        try t.open(source);
        defer t.deinit();
        const doc = t.document;
        var arena = base.SingleThreadArena.init(alloc);
        defer arena.deinit();
        const offset: u32 = @intCast(std.mem.find(u8, source, "match").?);
        const results = try doc.matchCases(arena.allocator(), alloc, .{ .selection = .from_raw_offsets(offset, offset), .max_cases = 64 });
        try std.testing.expectEqual(1, results.len);
        const cases = results[0].available;
        var updated: std.ArrayList(u8) = .empty;
        defer updated.deinit(alloc);
        try updated.appendSlice(alloc, source[0 .. cases.closing_brace - 1]);
        for (cases.patterns) |pattern| {
            try updated.appendSlice(alloc, ", ");
            try doc.renderer().append(alloc, &updated, pattern);
            try updated.appendSlice(alloc, " => \"added\"");
        }
        try updated.appendSlice(alloc, " }");
        var after: TestBuild = undefined;
        try after.open(updated.items);
        defer after.deinit();
        const reports = try after.build.drainReports();
        defer after.build.freeDrainedReports(reports);
        for (reports) |module| {
            for (module.reports) |report| try std.testing.expect(!report.severity.isError());
        }
        try std.testing.expectEqual(0, after.document.env.incomplete_matches.len());
    }
}
