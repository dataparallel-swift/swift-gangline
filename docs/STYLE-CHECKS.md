# Style Checks

SwiftFormat owns layout and conventional syntax rewrites. SwiftLint owns a
small, explicit set of likely-bug checks. Neither enforces function/file length,
parameter-count limits or complexity scores. Preflight runs both without
mutating source; CI installs the same pinned versions. See
[Local and CI Validation](VALIDATION.md) for installation and entry points.

## SwiftLint

`.swiftlint.yml` uses `only_rules`, not a default set plus exclusions. New
upstream rules do not silently become project policy. The initial set is:

| Rule | Purpose |
| --- | --- |
| `duplicate_conditions` | Flag repeated conditions in a conditional chain. |
| `duplicated_key_in_dictionary_literal` | Catch duplicate literal keys. |
| `identical_operands` | Flag suspicious same-operand expressions. |
| `unused_setter_value` | Catch setters that ignore the incoming value. |
| `unhandled_throwing_task` | Flag discarded throwing tasks that can lose errors. |
| `invalid_swiftlint_command` | Detect malformed lint directives. |
| `superfluous_disable_command` | Remove invalid or obsolete suppressions. |

All seven are syntax-based rules in pinned SwiftLint 0.65.1; none requires
SourceKit or a compiler build log. These are heuristics, not proofs of bugs.
An intentional equality test uses one line-specific `identical_operands`
exception because independently constructed equal shapes are exactly what it
tests. Other legitimate exceptions may include IEEE floating-point expressions
or repeated effectful calls. Explain the reason beside a narrow suppression;
do not rewrite sound code merely to disguise it from a rule.

Force unwrap/cast/try bans, unused-capture policies, layout, naming and size rules
are deliberately absent. Low-level code can legitimately trap when an invariant
fails, and retaining an owner can itself be the purpose of a capture. Lint
cannot establish our unsafe-memory or data-parallel execution contracts.

Rule definitions: [SwiftLint rule directory](https://realm.github.io/SwiftLint/rule-directory.html).

## SwiftFormat Review

`.swiftformat` is a small set of overrides on the defaults of the pinned
SwiftFormat release, not an explicit formatting-rule allowlist. The existing
overrides fit this project and are retained:

| Setting | Decision and rationale |
| --- | --- |
| Apache header template | Consistent with the repository license and current source headers. |
| Disable `andOperator` | Preserve an author's choice of boolean expressions versus comma-separated conditions. |
| Disable `consecutiveSpaces` | Preserve intentional column alignment. This also permits accidental extra spaces; that is the tradeoff. |
| Disable `preferKeyPath` | Preserve closure-based composition rather than forcing key-path syntax. |
| Disable `redundantSelf` | Permit explicit `self` where it clarifies member access. It does not require explicit `self` everywhere. |
| `--indent 4` | Keep existing four-space indentation. |
| `--swiftversion 6` | Select syntax transformations appropriate to Swift 6. This neither pins the formatter version nor selects compiler language mode. |

The defaults go beyond whitespace: examples include merging equivalent guards,
rewriting generic syntax, and replacing force-try/unwrap patterns in tests with
throwing test forms. Those are formatter policy too, even though SwiftLint has
no corresponding bans. We retain the pinned defaults rather than replacing
them with a new large rule list in this change. Review proposed diffs when
upgrading the formatter; a lint pass is not a semantic-equivalence proof.

The source header uses the fixed year 2026. Do not use the formatter's
`{year}` token: it expands to the current year and can make a formatting check
fail without any source change.

Rule definitions: [SwiftFormat 0.64.0 rules](https://github.com/nicklockwood/SwiftFormat/blob/0.64.0/Rules.md).
