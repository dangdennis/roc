//! Offer tests for the functions touched by the selection.
const std = @import("std");
const Allocator = std.mem.Allocator;
const ModuleEnv = @import("can").ModuleEnv;
const cir_queries = @import("../cir_queries.zig");
const actions_mod = @import("mod.zig");
const code_action = @import("../code_action.zig");

/// Add one action per top-level function in the range that a test can be
/// written for, in source order.
///
/// A range covering several functions has no one right answer, for the
/// same reason an annotation over several bindings does not: nothing about
/// the range says which function was meant. Every function the range
/// reaches is offered, named, and the reader picks.
///
/// A cursor, which is how the request usually arrives, touches one
/// function and so still produces at most one action.
pub fn collect(ctx: actions_mod.Context, actions: *std.ArrayList(actions_mod.CodeAction)) Allocator.Error!void {
    const module_env = ctx.module_env;
    const start_offset = ctx.selection.start.offset;
    const end_offset = ctx.selection.end.offset;
    const eol = ctx.eol;
    var definitions = try cir_queries.collectTopLevelDefinitionsInRange(module_env, start_offset, end_offset, ctx.allocator);
    defer definitions.deinit(ctx.allocator);

    for (definitions.items) |definition| {
        const new_text = try code_action.renderExpectTest(
            ctx.allocator,
            module_env,
            definition.name,
            ModuleEnv.varFrom(definition.pattern),
            eol,
        ) orelse continue;
        errdefer ctx.allocator.free(new_text);

        const title = try std.fmt.allocPrint(ctx.allocator, "Generate an expect test for '{s}'", .{definition.name});
        errdefer ctx.allocator.free(title);

        try actions.append(ctx.allocator, .{
            .title = title,
            .kind = actions_mod.refactor_rewrite_kind,
            .range = .{
                .start_line = definition.end.line,
                .start_col = definition.end.character,
                .end_line = definition.end.line,
                .end_col = definition.end.character,
            },
            .new_text = new_text,
        });
    }
}
