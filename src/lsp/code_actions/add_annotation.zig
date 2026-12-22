//! Type annotations shared with inlay hints.
const std = @import("std");
const Allocator = std.mem.Allocator;
const ModuleEnv = @import("can").ModuleEnv;
const cir_queries = @import("../cir_queries.zig");
const actions_mod = @import("mod.zig");
const LspRange = cir_queries.LspRange;

/// An insertion that writes a binding's inferred type above it.
pub const AnnotationEdit = struct {
    /// Where the text goes. This inserts, so the range is empty.
    range: LspRange,
    /// The line to insert, newline included. Owned by whoever holds it.
    new_text: []u8,
};

/// Build the edit that writes `rendered` as `binding`'s annotation, or
/// null when the binding cannot take one.
///
/// The annotation is a line of its own above the binding, so the binding
/// has to open its line. Anything else in front of it - a block written on
/// a single line, for one - would be split across the inserted line break.
///
/// The caller has already established that `binding` is what its line
/// declares; a lambda parameter is not, and its line belongs to the
/// parameter list.
pub fn annotationInsertion(
    allocator: Allocator,
    module_env: *ModuleEnv,
    binding: cir_queries.UnannotatedBinding,
    rendered: []const u8,
    eol: []const u8,
) Allocator.Error!?AnnotationEdit {
    const line_starts = module_env.getLineStartsAll();
    if (binding.range.start_line >= line_starts.len) return null;
    const line_start = line_starts[binding.range.start_line];
    if (line_start > binding.region.start.offset) return null;

    const indent = module_env.common.source[line_start..binding.region.start.offset];
    for (indent) |byte| {
        if (byte != ' ' and byte != '\t') return null;
    }

    // The collected binding is spelled exactly its name, so the source
    // under it is the name to write the annotation for.
    const name = module_env.common.source[binding.region.start.offset..binding.region.end.offset];

    return AnnotationEdit{
        .range = .{
            .start_line = binding.range.start_line,
            .start_col = 0,
            .end_line = binding.range.start_line,
            .end_col = 0,
        },
        .new_text = try std.fmt.allocPrint(allocator, "{s}{s} : {s}{s}", .{ indent, name, rendered, eol }),
    };
}

/// Add one action per binding in the range that can take an annotation,
/// in source order.
///
/// A range covering several bindings has no one right answer, and the
/// protocol does not ask for one: `textDocument/codeAction` answers with a
/// menu. Every title names its binding, so the reader picks the intended
/// one instead of a rule guessing at it. Earlier rules did guess -- first
/// by the shortest name, then by the last position -- and each picked the
/// wrong binding for some arrangement of the same selection.
///
/// A cursor, which is how the request usually arrives, touches one name and
/// so still produces one action.
pub fn collect(ctx: actions_mod.Context, actions: *std.ArrayList(actions_mod.CodeAction)) Allocator.Error!void {
    const module_env = ctx.module_env;
    const start_offset = ctx.selection.start.offset;
    const end_offset = ctx.selection.end.offset;
    const eol = ctx.eol;
    var bindings = try cir_queries.collectUnannotatedBindings(module_env, start_offset, end_offset, ctx.allocator);
    defer bindings.deinit(ctx.allocator);
    if (bindings.items.len == 0) return;

    // The walk finds bindings in traversal order; the menu reads better in
    // the order the file writes them.
    std.mem.sort(cir_queries.UnannotatedBinding, bindings.items, {}, bindingPrecedes);

    var type_writer = try module_env.initTypeWriter();
    defer type_writer.deinit();

    for (bindings.items) |target| {
        // A lambda parameter and a destructured field are bindings too,
        // and an annotation belongs to neither: it is a line of its own
        // above what that line declares.
        if (!target.is_declaration) continue;

        type_writer.reset();
        type_writer.write(ModuleEnv.varFrom(target.pattern), .one_line) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };

        const rendered = type_writer.get();
        if (rendered.len == 0) continue;

        const edit = try annotationInsertion(ctx.allocator, module_env, target, rendered, eol) orelse continue;
        errdefer ctx.allocator.free(edit.new_text);

        const name = module_env.common.source[target.region.start.offset..target.region.end.offset];
        const title = try std.fmt.allocPrint(ctx.allocator, "Annotate '{s}' with its inferred type", .{name});
        errdefer ctx.allocator.free(title);

        try actions.append(ctx.allocator, .{
            .title = title,
            .kind = actions_mod.refactor_rewrite_kind,
            .range = edit.range,
            .new_text = edit.new_text,
        });
    }
}

/// Order two bindings by where their names are written.
fn bindingPrecedes(_: void, left: cir_queries.UnannotatedBinding, right: cir_queries.UnannotatedBinding) bool {
    return left.region.start.offset < right.region.start.offset;
}
