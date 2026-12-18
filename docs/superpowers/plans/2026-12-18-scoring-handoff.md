# Efficient scoring handoff implementation plan

> For agentic workers, use superpowers:executing-plans for sequential implementation. Track each step with the checkboxes below.

**Goal** — Reduce scoring input, repeated research and administrative output without changing the grading scales, eligible answers, ranking or the meaning of an imported score.

**Architecture** — Keep the current export and local issued copy for audit. Give the scorer a compact, separately shareable directory, an optional standard-library helper and a short prompt. Add opt-in, versioned local storage for reference material after successful import.

**Tech stack** — Swift 6.2, Foundation, CryptoKit, existing offline tokenizer, Swift Testing, optional Python 3 on the scoring side only.

**Spec** — The approved three-phase proposal in this conversation and the existing contract in [Development](../../DEVELOPMENT.md#scoring-and-interpretation).

## Global constraints

- Preserve old version 2 handoffs and fully bound JSON results. Keep failed answers in the denominator and all grading notes and eligible answer bytes intact.
- No runtime downloads, cloud scoring dependency, execution of contestant code, or automatic trust in external files. Keep mapping, speed, cache flags and model IDs out of the scoring view.
- Use the existing working tree on a local feature branch. Leave changes uncommitted together because the tokenizer, package manifest and UI include pending user work.
- Do not automatically reuse scores. A different scoring model, reference or calibration could invalidate them. Reuse evidence and assess every eligible answer independently.

## Review focus

1. Two categorical rubrics with equal maxima and different scales must stay separate.
2. Very large questions must remain complete, even as singleton batches.
3. Interrupted work, duplicate keys, missing answers and changed exports must never pass validation silently.
4. Partial or rejected imports must not populate shared storage.
5. Stale, unsafe, mismatched or untrusted research must never silently become an answer key.

### Task 1: Compact grading inputs and shared evidence

**Files** — Change `NativeApp/LLMBakeoff/ChatGPTHandoff.swift`, `NativeReport.swift`, `NativeApp/Package.swift`. Add `GradingPackage.swift` beside the exporter and `NativeApp/LLMBakeoffTests/GradingTests.swift`.

**Interface** — `GradingPackage` receives the issued question documents and writes `grading/index.json`, numbered rubric files and one compact file per question. `ChatGPTHandoff.export(runDirectory:to:)` still returns the root. The importer checks issued grading files and copies them into the audit report.

- [x] Add `compactGradingPackage` and `gradingBatchLimits` tests for exact Unicode answers, notes, missing responses, distinct scales, reuse, grouping and oversized files. Run `swift test --package-path NativeApp --filter Grading` and confirm missing grading inputs.
- [x] Group by full expanded rubric and dimensions, then category for locality. Budget 16,000 cl100k_base input tokens per batch including the rubric, at most four questions. Flag oversized singletons. Keep skipped entries in the audit files.
- [x] Update PROMPT.md to establish one task-appropriate reference before grading, share verified claims across related questions, recheck consequential differences and propagate corrections. Preserve complete answers and independent scoring.
- [x] Run `swift test --package-path NativeApp --filter 'Grading|Scoring'` and expect zero failures including changed-file rejection.

### Task 2: Result assembly and restart

**Files** — Add `NativeApp/LLMBakeoff/score.py.txt` as a copied resource and `script/test_scorer.py`. Update the exporter, grading package, package manifest and grading tests.

**Interface** — `python3 -I score.py status` lists pending and invalid work. `python3 -I score.py write 0001` accepts a JSON scores object on stdin for eligible labels only and writes a complete bound result into `results/0001.json`. Keep a documented direct JSON fallback.

- [x] Add failing helper tests for duplicate keys, range/type violations, categorical and medical grading, all-skipped cases, interruptions and overwrite prevention. Run `python3 script/test_scorer.py`.
- [x] Generate a machine-only binding file under grading. Load the helper from the app bundle. Support compact display of a pending batch and atomic publication of validated results without overwriting prior work. Preserve the native importer as final authority.
- [x] Exercise the exported helper and import its real results against temporary runs. Run the Python and focused Swift tests with zero failures.

### Task 3: Versioned research reuse

**Files** — Add `NativeApp/LLMBakeoff/ScoringReference.swift` and a bundled medical source index derived from [Medical](../../MEDICAL.md). Update the exporter, importer, helper, package manifest, ContentView, SettingsView, grading tests, README and development notes.

**Interface** — Optional result field `reference` carries criteria, sources, verified date and freshness policy. `ScoringReference` validates, fingerprints and stores each entry in the selected app data folder. Read the same cache during export. Provide previous research as untrusted guidance and share it on demand within a run.

- [x] Add tests for valid reuse across exports, changed question, guidance and rubric, stale or unsafe entries, disabled caching, failed imports and selective medical references. Verify initial failures.
- [x] Use SHA-256 over versioned question and scoring content, excluding contestants and export IDs. Scope medical links to matching bundled questions. Require current verification for changing or high-stakes claims. Reject invalid or future dates, unbounded payloads and unsafe source schemes. Keep stable reasoning reusable without copying answers.
- [x] Save only after report publication. Make storage opt-in and tolerate unreadable caches. Document sharing, validation, invalidation, deletion and the fallback workflow.
- [x] Run both test suites, build the native app and verify resources. Compare token counts and complete-answer equality on the newer 80-question export using temporary files only. Check deterministic report parity between helper and direct JSON.

## Acceptance and rollout

Review the working diff and run `git diff --check`. Keep run data out of source control. For a live evaluation, use the same judge and settings on both formats with an identical stratified sample. Blindly adjudicate changed penalties, medical safety decisions, factual discrepancies and ranking changes, then compare wall time, input/output tokens and research calls. Report any unmeasured outcomes explicitly. Never send a private handoff externally as part of automated tests.

## Implementation record

- The compact view and helper share an input checksum over the exact expanded rubric and question bytes. The helper checks it when displaying questions, assembling scores, resuming work or reading prior references. It detects accidental changes to a scoring copy. Only run a trusted helper. A checksum cannot establish that a human or model graded honestly.
- The importer requires UTF-8 JSON so that duplicate-field validation reads the same keys as Foundation. Import still works with the original version 3 prompt and its normal UTF-8 output.
- The reference store defaults off. Recheck entries expire after 30 days. All factual and medical entries require rechecking even if the scorer labels them stable. No automatic score reuse or network requests were introduced.
- The 80-question sample retained 398 eligible answer byte sequences. Input dropped from 367,111 tokens in the original question files to 289,047 in 28 helper batches, counting repeated rubric displays and suggested sources. The largest was 15,791. This excludes the prompt, command output outside batches, scoring output, reasoning and research.
- Both the Swift package and hosted app passed 68 tests. The optional Python helper passed five tests. Two targeted UI tests covered the app data folder and handoff through report reopening. The final validation fixes were checked in both core suites and helper tests. No live model-backed quality or timing measurements were made.
