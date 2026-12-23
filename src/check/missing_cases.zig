//! The complete list of patterns a checked `match` leaves uncovered, for an
//! editor that writes them as branches.
//!
//! A diagnostic shows a sample; an edit needs every pattern or none. The query
//! reads a sealed module and runs only when asked, so checking records nothing
//! for it.

const std = @import("std");
const base = @import("base");
const Can = @import("can");
const Check = @import("Check.zig");
const exhaustive = @import("exhaustive.zig");

const Allocator = std.mem.Allocator;
const CIR = Can.CIR;
const Ident = base.Ident;
const ModuleEnv = Can.ModuleEnv;

/// How many aliases, nominal types and tuples deep constructors are looked for.
const max_enumeration_depth = 32;

/// Every pattern `match_expr` leaves uncovered, spelled as Roc source, in the
/// order a diagnostic lists them. Null when no complete list can be written:
/// more than `limit` patterns, a rejected match, a literal whose spelling the
/// analysis does not keep, or a pattern that must name an imported type, whose
/// name in this module depends on its imports. An exhaustive
/// match has an empty list.
///
/// A match with no branches lists every constructor of its condition's type
/// instead of the single `_` that would cover it, or null for a type without
/// a closed set of constructors.
///
/// The strings are allocated in `arena`.
pub fn missingCases(
    arena: Allocator,
    scratch: Allocator,
    env: *const ModuleEnv,
    match_expr: CIR.Expr.Idx,
    limit: usize,
) Allocator.Error!?[]const []const u8 {
    if (!env.types.isSealed()) return null;
    const expr = env.store.getSourceExpr(match_expr);
    if (expr != .e_match) return null;
    const match = expr.e_match;
    if (match.branches.span.len == 0) {
        const patterns = exhaustive.enumerateCases(arena, env, match.cond, limit, max_enumeration_depth) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unsupported, error.InvalidCondition, error.ExceedsBudget => return null,
        };
        return try spell(arena, scratch, env, patterns);
    }
    if (env.store.getExpr(match_expr) != .e_match) return null;
    if (match.is_try_suffix or match.skip_exhaustiveness) return null;
    const cond_var = ModuleEnv.varFrom(match.cond);
    if (env.types.resolveVar(cond_var).desc.content == .err) return null;

    var constructed: std.ArrayList(Ident.Idx) = .empty;
    defer constructed.deinit(scratch);
    const all_constructed = try Check.collectConstructedTagsForExpr(scratch, &env.store, match.cond, &constructed);

    var walk = base.SingleThreadArena.init(scratch);
    defer walk.deinit();
    var open_cache = exhaustive.NominalOpenCache.init(scratch);
    defer open_cache.deinit();
    const result = exhaustive.checkMatchListing(&walk, &env.types, env, &env.store, .{
        .idents = env.getIdentStoreConst(),
        .open_cache = &open_cache,
        .builtin_module = env.idents.builtin_module,
        .list = env.idents.list,
        .builtin_list = env.idents.builtin_list,
    }, match.branches, cond_var, env.store.getExprRegion(match_expr), if (all_constructed) constructed.items else null, limit) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.TypeError => return null,
    };
    if (result.unlisted_missing != .none) return null;

    return spell(arena, scratch, env, result.missing_patterns);
}

/// Write each pattern as Roc source, or null when one cannot be.
fn spell(arena: Allocator, scratch: Allocator, env: *const ModuleEnv, patterns: []const exhaustive.Pattern) Allocator.Error!?[]const []const u8 {
    const cases = try arena.alloc([]const u8, patterns.len);
    for (patterns, cases) |pattern, *case| {
        if (try holdsUnspellable(scratch, env, pattern)) return null;
        var text = std.array_list.Managed(u8).init(arena);
        _ = try exhaustive.formatPattern(&text, env.getIdentStoreConst(), &env.common.strings, pattern, "_");
        case.* = text.items;
    }
    return cases;
}

/// Whether a pattern has a part with no spelling to offer. A report describes a
/// literal; source needs the digits or escapes the author wrote. An imported
/// type is written the way this module imports it, which a sealed module does
/// not record.
fn holdsUnspellable(gpa: Allocator, env: *const ModuleEnv, root: exhaustive.Pattern) Allocator.Error!bool {
    var pending: std.ArrayList(exhaustive.Pattern) = .empty;
    defer pending.deinit(gpa);
    try pending.append(gpa, root);
    while (pending.pop()) |pattern| switch (pattern) {
        .anything => {},
        .literal => return true,
        .ctor => |ctor| {
            switch (ctor.union_info.render_as) {
                .opaque_type => |declared_in| if (declared_in != env.selfModuleIdentity()) return true,
                .tag, .record, .tuple => {},
            }
            try pending.appendSlice(gpa, ctor.args);
        },
        .list => |list| try pending.appendSlice(gpa, list.elements),
    };
    return false;
}
