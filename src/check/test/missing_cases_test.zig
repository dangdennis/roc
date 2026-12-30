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
    try expectMissingIn(&t, limit, expected);
}

fn expectMissingIn(t: *TestEnv, limit: usize, expected: ?[]const []const u8) TestEnv.TestEnvError!void {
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

test "missing cases - a nominal type's name is written where a pattern needs it" {
    // Every expected pattern type-checks as a branch beside the first one.
    const cases = [_]struct { source: []const u8, missing: []const []const u8 }{
        .{ .source =
        \\Pair := (Bool, Bool)
        \\label : Pair -> Str
        \\label = |pair| match pair { Pair.((True, _)) => "a" }
        , .missing = &.{"Pair.((False, _))"} },
        .{ .source =
        \\Color := [Red, Green]
        \\Outer := Color
        \\label : Outer -> Str
        \\label = |outer| match outer { Outer.(Red) => "a" }
        , .missing = &.{"Outer.(Green)"} },
        .{ .source =
        \\Tags : [Red, Green]
        \\Outer := Tags
        \\Renamed : Outer
        \\label : Renamed -> Str
        \\label = |outer| match outer { Outer.(Red) => "a" }
        , .missing = &.{"Outer.(Green)"} },
        .{ .source =
        \\Pair := (Bool, Bool)
        \\Outer := Pair
        \\label : Outer -> Str
        \\label = |outer| match outer { Outer.(Pair.((True, _))) => "a" }
        , .missing = &.{"Outer.(Pair.((False, _)))"} },
        .{ .source =
        \\Pair(a) := (a, Bool)
        \\label : [A(Pair(Bool)), B] -> Str
        \\label = |value| match value { A(Pair.((True, _))) => "a" }
        , .missing = &.{ "A(Pair.((False, _)))", "B" } },
        .{ .source =
        \\Pair := (Bool, Bool)
        \\label : { pair : Pair, flag : Bool } -> Str
        \\label = |value| match value { { pair: Pair.((True, _)), flag: _ } => "a" }
        , .missing = &.{"{ pair: Pair.((False, _)), flag: _ }"} },
        .{ .source =
        \\Pair := (Bool, Bool)
        \\label : List(Pair) -> Str
        \\label = |pairs| match pairs { [] => "a", [Pair.((True, _)), ..] => "b" }
        , .missing = &.{"[Pair.((False, _)), ..]"} },
    };
    for (cases) |case| try expectMissing(case.source, 64, case.missing);
}

test "missing cases - a nominal type's name is left out where a pattern can" {
    try expectMissing(
        \\Point := { x : Bool }
        \\label : Point -> Str
        \\label = |point| match point { { x: True } => "a" }
    , 64, &.{"{ x: False }"});
    try expectMissing(
        \\Color := [Red, Green]
        \\Pair := (Bool, Bool)
        \\label : (Color, Pair) -> Str
        \\label = |value| match value { (Red, _) => "a" }
    , 64, &.{"(Green, _)"});
}

test "missing cases - a pattern that must name an imported type is not offered" {
    var lib = try TestEnv.init("Lib",
        \\module [Pair, Color]
        \\
        \\Pair := (Bool, Bool)
        \\Color := [Red, Green]
    );
    defer lib.deinit();
    var named = try TestEnv.initWithImport("Main",
        \\import Lib exposing [Pair]
        \\
        \\label : Pair -> Str
        \\label = |pair| match pair { Pair.((True, _)) => "a" }
    , "Lib", &lib);
    defer named.deinit();
    try expectMissingIn(&named, 64, null);
    var unnamed = try TestEnv.initWithImport("Main",
        \\import Lib exposing [Color]
        \\
        \\label : Color -> Str
        \\label = |color| match color { Red => "a" }
    , "Lib", &lib);
    defer unnamed.deinit();
    try expectMissingIn(&unnamed, 64, &.{"Green"});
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

test "missing cases - an empty match offers none for a nominal type that patterns must name" {
    // Patterns may leave out the name only when the backing is a tag union.
    const cases = [_][]const u8{
        \\Pair := (Bool, Bool)
        \\label : Pair -> Str
        \\label = |pair| match pair {}
        ,
        \\Pair := (Bool, Bool)
        \\Renamed : Pair
        \\label : Renamed -> Str
        \\label = |pair| match pair {}
        ,
        \\Pair := (Bool, Bool)
        \\Outer := Pair
        \\label : Outer -> Str
        \\label = |outer| match outer {}
        ,
        \\Shape : (Bool, Bool)
        \\Pair := Shape
        \\label : Pair -> Str
        \\label = |pair| match pair {}
        ,
        \\Pair := (Bool, Bool)
        \\label : (Bool, Pair) -> Str
        \\label = |value| match value {}
        ,
        \\Color := [Red, Green]
        \\Outer := Color
        \\label : Outer -> Str
        \\label = |outer| match outer {}
        ,
        \\Flag := Bool
        \\label : Flag -> Str
        \\label = |flag| match flag {}
        ,
        \\Tags : [Red, Green]
        \\Outer := Tags
        \\label : (Bool, Outer) -> Str
        \\label = |value| match value {}
        ,
    };
    for (cases) |source| try expectMissing(source, 64, null);
}

test "missing cases - an empty match looks through nominal unions and tuple aliases" {
    try expectMissing(
        \\Pair := (Bool, Bool)
        \\Wrap := [A(Pair), B]
        \\label : Wrap -> Str
        \\label = |value| match value {}
    , 64, &.{ "A(_)", "B" });
    try expectMissing(
        \\Pair : (Bool, Bool)
        \\label : Pair -> Str
        \\label = |pair| match pair {}
    , 64, &.{ "(False, False)", "(False, True)", "(True, False)", "(True, True)" });
    try expectMissing(
        \\Color := [Red, Green]
        \\label : (Bool, Color) -> Str
        \\label = |value| match value {}
    , 64, &.{ "(False, Green)", "(False, Red)", "(True, Green)", "(True, Red)" });
}
