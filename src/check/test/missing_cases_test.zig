//! Tests for listing every pattern a checked `match` leaves uncovered.

const std = @import("std");
const base = @import("base");
const missingCases = @import("../missing_cases.zig").missingCases;
const TestEnv = @import("TestEnv.zig");

/// Check the cases missing from the `match` that is `label`'s body, or that is
/// `label` itself. Null means no complete list is offered.
fn expectMissing(source: []const u8, limit: usize, expected: ?[]const []const u8) TestEnv.TestEnvError!void {
    var t = try TestEnv.init("Test", source);
    defer t.deinit();
    const value = try t.defExpr("label");
    const expr = t.module_env.store.getExpr(value);
    const match = if (expr == .e_lambda) expr.e_lambda.body else value;

    var arena = base.SingleThreadArena.init(std.testing.allocator);
    defer arena.deinit();
    const cases = try missingCases(arena.allocator(), std.testing.allocator, t.module_env, match, limit);
    if (expected == null or cases == null) {
        try std.testing.expect(expected == null and cases == null);
        return;
    }
    const wanted = try std.mem.join(arena.allocator(), "\n", expected.?);
    const found = try std.mem.join(arena.allocator(), "\n", cases.?);
    if (!std.mem.eql(u8, wanted, found)) {
        std.debug.print("expected:\n{s}\nfound:\n{s}\n", .{ wanted, found });
        return error.TestExpectedEqual;
    }
}

test "missing cases - the list is complete or absent, whatever a diagnostic shows" {
    const source =
        \\label : [A, B, C, D, E, F, G, H, I, J] -> Str
        \\label = |tag| match tag { A => "a" }
    ;
    try expectMissing(source, 64, &.{ "B", "C", "D", "E", "F", "G", "H", "I", "J" });
    try expectMissing(source, 9, &.{ "B", "C", "D", "E", "F", "G", "H", "I", "J" });
    try expectMissing(source, 8, null);
}

test "missing cases - an exhaustive match is missing none" {
    try expectMissing(
        \\label : Bool -> Str
        \\label = |flag| match flag { True => "yes", False => "no" }
    , 64, &.{});
}

test "missing cases - payloads, tuples, records and lists are spelled as patterns" {
    try expectMissing(
        \\label : [Ready, Busy(Str), Done] -> Str
        \\label = |state| match state { Ready => "ready" }
    , 64, &.{ "Busy(_)", "Done" });
    try expectMissing(
        \\label : (Bool, Bool) -> Str
        \\label = |pair| match pair { (True, _) => "yes" }
    , 64, &.{"(False, _)"});
    try expectMissing(
        \\label : { flag : Bool } -> Str
        \\label = |record| match record { { flag: True } => "yes" }
    , 64, &.{"{ flag: False }"});
    try expectMissing(
        \\label : List(Bool) -> Str
        \\label = |items| match items { [] => "empty" }
    , 64, &.{"[_, ..]"});
}

test "missing cases - tags the condition never constructs are not missing" {
    try expectMissing(
        \\Color := [Red, Green, Blue]
        \\flag : Bool
        \\flag = True
        \\label = match (if flag Color.Red else Color.Green) { Red => "red" }
    , 64, &.{"Green"});
}

test "missing cases - a pattern testing a literal has no spelling to offer" {
    try expectMissing(
        \\label : (U64, Bool) -> Str
        \\label = |pair| match pair {
        \\    (1, True) => "one"
        \\    (2, _) => "two"
        \\}
    , 64, null);
}

test "missing cases - a match whose patterns fail to type-check offers none" {
    try expectMissing(
        \\label : Bool -> Str
        \\label = |flag| match flag { "text" => "yes" }
    , 64, null);
}

test "missing cases - every listed pattern covers a nominal union written as source" {
    var t = try TestEnv.init("Test",
        \\Color := [Red, Green, Blue(U64)]
        \\label : Color -> Str
        \\label = |color| match color {
        \\    Red => "red"
        \\    Green => ...
        \\    Blue(_) => ...
        \\}
    );
    defer t.deinit();
    try t.assertNoErrors();
    try expectMissing(
        \\Color := [Red, Green, Blue(U64)]
        \\label : Color -> Str
        \\label = |color| match color { Red => "red" }
    , 64, &.{ "Blue(_)", "Green" });
}

test "missing cases - an empty match lists its condition's constructors" {
    try expectMissing(
        \\label : [Ready, Busy(Str), Done] -> Str
        \\label = |state| match state {}
    , 64, &.{ "Busy(_)", "Done", "Ready" });
}

test "missing cases - an empty match on a tuple lists the product, within its limit" {
    // `Err` holds an empty type, so it has no values to match.
    const source =
        \\label : (Bool, Try(Str, []), Bool) -> Str
        \\label = |triple| match triple {}
    ;
    try expectMissing(source, 4, &.{ "(False, Ok(_), False)", "(False, Ok(_), True)", "(True, Ok(_), False)", "(True, Ok(_), True)" });
    try expectMissing(source, 3, null);
}

test "missing cases - an empty match without a closed set of constructors offers none" {
    try expectMissing(
        \\label : U64 -> Str
        \\label = |n| match n {}
    , 64, null);
    try expectMissing(
        \\Origin := [ListMap, IterMap, ..]
        \\label : Origin -> Str
        \\label = |origin| match origin {}
    , 64, null);
}
