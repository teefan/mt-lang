# Milk Tea reflection review · 12f8ae92

Continue fix/reflection-target-identity. The rework passed all 11 prior checks and 16 targeted test files on my rebuilt compiler. Keep those fixes. The eight new programs expose six remaining errors. Read observed.txt. From the repository root, run these on a fresh compiler with KIT pointing to the extracted directory.

    bash "$KIT/previous/run.sh" tmp/mtc-dev
    bash "$KIT/run.sh" tmp/mtc-dev
    bash "$KIT/check-negative.sh" tmp/mtc-dev

The second script compares seven programs byte-for-byte. The last requires a located missing-attribute diagnostic. Manually check its cause before claiming success. Port both review rounds into permanent automated coverage, including the negative test with a precise assertion. Keep model modules in separate import roots.

## 1. Preserve the lexical receiver

In lowering/inline.mt, inline_for_member_subst, inline_for_type_subst, inline_for_eval_const and field-type guards must all resolve the receiver. Replace every semantic use of the single inline_for_element slot with a lookup of the referenced binding. Use the lexical local binding index or existing binder ID, with an optional ComptimeElement attached to the corresponding local or keyed by its live slot. Push and restore on every iteration and exit. The nearest ordinary local masks a same-spelled reflection binding. Fall through to ordinary member lowering when its receiver is ordinary. Use the same mechanism in comptime.mt and const_eval.mt. Remove obsolete single-slot state after auditing all callers. Keep type-position, size_of, enum and generic dispatch in sync.

Acceptance includes outer.name = w, inner.name = s, outer.type = int, inner.type = ubyte, and user.name remaining Long inside the loop. Keep the successful outer attribute and post-loop restoration checks.

## 2. Resolve the attribute in its defining environment

alias/main regressed from correct on eb435f25 to wrong. The model's ann denotes actual. The caller's unrelated ann denotes decoy. Their parameter orders differ. Resolve the annotation alias in the module containing the annotated declaration exactly once during semantic analysis. Store the resolved attribute declaration key (defining module plus declaration ID) against the original application ordinal and canonical target. Retain it through imports and specialization. Read parameter slots only from that exact declaration. Delete the consumer-context alias lookup and target-module spelling override in const_eval.mt. No global first-match search. Test both positional and named arguments and a model that itself declares an unrelated tool.

## 3. Preserve selector identity

Resolve a qualified selector in the query's own scope. Compare its key to the stored application key for has_attribute, attributes_of, attribute_of and argument reads. Keep established unambiguous bare selector behavior. Diagnose unresolved ambiguity. Do not globally recognize attribute declarations as arbitrary values. selectors/main must only print red. selectors/direct must reject blue.tool with an accurate source location. Also test filtering attributes_of by the wrong module and two same-spelled attributes applied together where legal.

## 4. Verify and report

The generic helper and alias control already pass. Preserve them. Run all original acceptance requirements, bootstrap, compiler and language suites, diagnostic and other recorded oracles per AGENTS.md. Add a compiled manual example. Provide exact commands, counts, actual outputs, permanent test paths, eliminated fallback paths, and any skips in HANDOFF.md. Commit and push this branch for independent review. Do not merge, tag or release.
