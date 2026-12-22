//! Dispatch only requested action kinds. All providers borrow the same build.
const std = @import("std");
const base = @import("base");
const LspRange = @import("../cir_queries.zig").LspRange;
pub const annotation = @import("add_annotation.zig");
const expect_test = @import("generate_expect.zig");
const missing = @import("missing_match_cases.zig");

/// LSP kind shared by annotation and test generation.
pub const refactor_rewrite_kind = "refactor.rewrite";
/// Providers selected by the client and permitted for the current build.
pub const Kinds = struct { quickfix: bool, refactor_rewrite: bool };
/// Source and selection borrowed for a single code action request.
pub const Context = struct {
    allocator: std.mem.Allocator,
    module_env: *@import("can").ModuleEnv,
    selection: base.Region,
    eol: []const u8,
};

/// One edit the editor may offer, ready to be sent as a `CodeAction`.
pub const CodeAction = struct {
    /// What the editor shows in its menu. Owned by the result.
    title: []u8,
    /// The LSP `CodeActionKind` this belongs under.
    kind: []const u8,
    /// Where the text goes. All actions insert, so this range is empty.
    range: LspRange,
    /// The source to insert there. Owned by the result.
    new_text: []u8,
};

/// The actions offered for one requested range.
pub const CodeActionsResult = struct {
    actions: []CodeAction,

    pub fn deinit(self: CodeActionsResult, allocator: std.mem.Allocator) void {
        for (self.actions) |action| {
            allocator.free(action.title);
            allocator.free(action.new_text);
        }
        allocator.free(self.actions);
    }
};

/// Append actions in menu order and transfer their strings to the result.
pub fn collect(ctx: Context, kinds: Kinds) std.mem.Allocator.Error!CodeActionsResult {
    var actions: std.ArrayList(CodeAction) = .empty;
    errdefer {
        for (actions.items) |action| {
            ctx.allocator.free(action.title);
            ctx.allocator.free(action.new_text);
        }
        actions.deinit(ctx.allocator);
    }
    if (kinds.quickfix) try missing.collect(ctx, &actions);
    if (kinds.refactor_rewrite) {
        try annotation.collect(ctx, &actions);
        try expect_test.collect(ctx, &actions);
    }
    return .{ .actions = try actions.toOwnedSlice(ctx.allocator) };
}
