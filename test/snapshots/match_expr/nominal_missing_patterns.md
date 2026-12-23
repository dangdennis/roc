# META
~~~ini
description=Missing patterns name a nominal type that a branch must name
type=file:NominalMissingPatterns.roc
~~~
# SOURCE
~~~roc
NominalMissingPatterns := {}.{
	Color := [Red, Green]
	Outer := Color
	Pair := (Bool, Bool)

	from_outer : Outer -> Str
	from_outer = |outer| match outer {
		Outer.(Red) => "red"
	}

	from_pair : (Color, Pair) -> Str
	from_pair = |value| match value {
		(Red, Pair.((True, _))) => "first"
	}
}
~~~
# EXPECTED
NON EXHAUSTIVE MATCH - nominal_missing_patterns.md:7:23:7:28
NON EXHAUSTIVE MATCH - nominal_missing_patterns.md:12:22:12:27
# PROBLEMS
~~~clojure
(reports
	(report
		(severity runtime_error)
		(title "Non Exhaustive Match")
		(region (start 7 23) (end 7 28))
		(headline
			(reflow "This match expression doesn't cover all possible cases."))
		(document
			(source-region (file "nominal_missing_patterns.md") (start 7 23) (end 7 28) (annotation error) (line-text "\tfrom_outer = |outer| match outer {"))
			(line-break)
			(reflow "The value being matched on has type:")
			(line-break)
			(text "        ")
			(annotated type "NominalMissingPatterns.Outer")
			(line-break)
			(line-break)
			(reflow "Missing patterns:")
			(line-break)
			(text "    ")
			(annotation-start code-block)
			(indent 1)
			(text "NominalMissingPatterns.Outer.(Green)")
			(annotation-end)
			(line-break)
			(line-break)
			(reflow "Hint: Add branches to handle these cases, or use")
			(reflow " ")
			(annotated keyword "_")
			(reflow " ")
			(reflow "to match anything.")))
	(report
		(severity runtime_error)
		(title "Non Exhaustive Match")
		(region (start 12 22) (end 12 27))
		(headline
			(reflow "This match expression doesn't cover all possible cases."))
		(document
			(source-region (file "nominal_missing_patterns.md") (start 12 22) (end 12 27) (annotation error) (line-text "\tfrom_pair = |value| match value {"))
			(line-break)
			(reflow "The value being matched on has type:")
			(line-break)
			(text "        ")
			(annotated type "(NominalMissingPatterns.Color, NominalMissingPatterns.Pair)")
			(line-break)
			(line-break)
			(reflow "Missing patterns:")
			(line-break)
			(text "    ")
			(annotation-start code-block)
			(indent 1)
			(text "(Green, _)")
			(annotation-end)
			(line-break)
			(text "    ")
			(annotation-start code-block)
			(indent 1)
			(text "(Red, NominalMissingPatterns.Pair.((False, _)))")
			(annotation-end)
			(line-break)
			(line-break)
			(reflow "Hint: Add branches to handle these cases, or use")
			(reflow " ")
			(annotated keyword "_")
			(reflow " ")
			(reflow "to match anything."))))
~~~
# TOKENS
~~~zig
UpperIdent,OpColonEqual,OpenCurly,CloseCurly,Dot,OpenCurly,
UpperIdent,OpColonEqual,OpenSquare,UpperIdent,Comma,UpperIdent,CloseSquare,
UpperIdent,OpColonEqual,UpperIdent,
UpperIdent,OpColonEqual,OpenRound,UpperIdent,Comma,UpperIdent,CloseRound,
LowerIdent,OpColon,UpperIdent,OpArrow,UpperIdent,
LowerIdent,OpAssign,OpBar,LowerIdent,OpBar,KwMatch,LowerIdent,OpenCurly,
UpperIdent,Dot,NoSpaceOpenRound,UpperIdent,CloseRound,OpFatArrow,StringStart,StringPart,StringEnd,
CloseCurly,
LowerIdent,OpColon,OpenRound,UpperIdent,Comma,UpperIdent,CloseRound,OpArrow,UpperIdent,
LowerIdent,OpAssign,OpBar,LowerIdent,OpBar,KwMatch,LowerIdent,OpenCurly,
OpenRound,UpperIdent,Comma,UpperIdent,Dot,NoSpaceOpenRound,NoSpaceOpenRound,UpperIdent,Comma,Underscore,CloseRound,CloseRound,CloseRound,OpFatArrow,StringStart,StringPart,StringEnd,
CloseCurly,
CloseCurly,
EndOfFile,
~~~
# PARSE
~~~clojure
(file
	(type-mod)
	(statements
		(s-type-decl
			(header (name "NominalMissingPatterns")
				(args))
			(ty-record)
			(associated
				(s-type-decl
					(header (name "Color")
						(args))
					(ty-tag-union
						(tags
							(ty (name "Red"))
							(ty (name "Green")))))
				(s-type-decl
					(header (name "Outer")
						(args))
					(ty (name "Color")))
				(s-type-decl
					(header (name "Pair")
						(args))
					(ty-tuple
						(ty (name "Bool"))
						(ty (name "Bool"))))
				(s-type-anno (name "from_outer")
					(ty-fn
						(ty (name "Outer"))
						(ty (name "Str"))))
				(s-decl
					(p-ident (raw "from_outer"))
					(e-lambda
						(args
							(p-ident (raw "outer")))
						(e-match
							(e-ident (raw "outer"))
							(branches
								(branch
									(p-tag (raw "Outer")
										(p-tag (raw "Red")))
									(e-string
										(e-string-part (raw "red"))))))))
				(s-type-anno (name "from_pair")
					(ty-fn
						(ty-tuple
							(ty (name "Color"))
							(ty (name "Pair")))
						(ty (name "Str"))))
				(s-decl
					(p-ident (raw "from_pair"))
					(e-lambda
						(args
							(p-ident (raw "value")))
						(e-match
							(e-ident (raw "value"))
							(branches
								(branch
									(p-tuple
										(p-tag (raw "Red"))
										(p-tag (raw "Pair")
											(p-tuple
												(p-tag (raw "True"))
												(p-underscore))))
									(e-string
										(e-string-part (raw "first"))))))))))))
~~~
# FORMATTED
~~~roc
NO CHANGE
~~~
# CANONICALIZE
~~~clojure
(can-ir
	(d-let
		(p-assign (ident "NominalMissingPatterns.from_outer"))
		(e-lambda
			(args
				(p-assign (ident "outer")))
			(e-match
				(match
					(cond
						(e-lookup-local
							(p-assign (ident "outer"))))
					(branches
						(branch
							(patterns
								(pattern (degenerate false)
									(p-nominal
										(p-applied-tag))))
							(value
								(e-string
									(e-literal (string "red")))))))))
		(annotation
			(ty-fn (effectful false)
				(ty-lookup (name "Outer") (local))
				(ty-lookup (name "Str") (builtin)))))
	(d-let
		(p-assign (ident "NominalMissingPatterns.from_pair"))
		(e-lambda
			(args
				(p-assign (ident "value")))
			(e-match
				(match
					(cond
						(e-lookup-local
							(p-assign (ident "value"))))
					(branches
						(branch
							(patterns
								(pattern (degenerate false)
									(p-tuple
										(patterns
											(p-applied-tag)
											(p-nominal
												(p-tuple
													(patterns
														(p-applied-tag)
														(p-underscore))))))))
							(value
								(e-string
									(e-literal (string "first")))))))))
		(annotation
			(ty-fn (effectful false)
				(ty-tuple
					(ty-lookup (name "Color") (local))
					(ty-lookup (name "Pair") (local)))
				(ty-lookup (name "Str") (builtin)))))
	(s-nominal-decl
		(ty-header (name "NominalMissingPatterns"))
		(ty-record))
	(s-nominal-decl
		(ty-header (name "NominalMissingPatterns.Color"))
		(ty-tag-union
			(ty-tag-name (name "Red"))
			(ty-tag-name (name "Green"))))
	(s-nominal-decl
		(ty-header (name "NominalMissingPatterns.Outer"))
		(ty-lookup (name "Color") (local)))
	(s-nominal-decl
		(ty-header (name "NominalMissingPatterns.Pair"))
		(ty-tuple
			(ty-lookup (name "Bool") (builtin))
			(ty-lookup (name "Bool") (builtin)))))
~~~
# TYPES
~~~clojure
(inferred-types
	(defs
		(patt (type "NominalMissingPatterns.Outer -> Str"))
		(patt (type "(NominalMissingPatterns.Color, NominalMissingPatterns.Pair) -> Str")))
	(type_decls
		(nominal (type "NominalMissingPatterns")
			(ty-header (name "NominalMissingPatterns")))
		(nominal (type "NominalMissingPatterns.Color")
			(ty-header (name "NominalMissingPatterns.Color")))
		(nominal (type "NominalMissingPatterns.Outer")
			(ty-header (name "NominalMissingPatterns.Outer")))
		(nominal (type "NominalMissingPatterns.Pair")
			(ty-header (name "NominalMissingPatterns.Pair"))))
	(expressions
		(expr (type "NominalMissingPatterns.Outer -> Str"))
		(expr (type "(NominalMissingPatterns.Color, NominalMissingPatterns.Pair) -> Str"))))
~~~
