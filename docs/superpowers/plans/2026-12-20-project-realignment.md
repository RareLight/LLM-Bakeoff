# LLM Bakeoff Project Realignment Implementation Plan

> **For agentic workers** — After approval, use `superpowers:executing-plans` for native execution or `superpowers:subagent-driven-development` if the user selects delegated execution. Track each step with the checkboxes below.

**Status** — Implementation on `codex/project-realignment` is complete. All automated checks passed on the signed code revision `233ac34`. Ready for local review.

**Goal** — Keep scoring, timing and photo evidence consistent with the run being viewed, reduce repeated disk writes, and simplify the code that owns these decisions.

**Architecture** — The saved manifest, question snapshot and response JSON remain authoritative. The current run owns transient handoff state. Each report window retains its own verified image source. Markdown remains a derived, human-readable output.

**Tech stack** — Swift 6.2, SwiftUI, Foundation, SwiftData, Swift Testing, XCTest and the existing Python 3 scoring helper. The app targets macOS 27 on arm64.

**Spec** — The five-phase review agreed in chat, recorded below against `main` at `5038185`. See the [user workflows](../../../README.md), [development notes](../../DEVELOPMENT.md), [vision methodology](../../../vision/README.md) and [personal photo rules](../../../vision/templates/README.md).

## Approved decisions

| Phase | Proposed outcome | Acceptance condition |
| --- | --- | --- |
| 1 | Clear stale handoff selection and align timing with the saved visible limit | After retry the UI prompts for a new export. A historical exact-limit answer contributes no timing sample. |
| 2 | Keep photo previews tied to their original report | Switching data folders cannot substitute another collection’s image. |
| 3 | Refresh Markdown on completion and orderly interruption | Per-response JSON remains durable. A completed run writes each eligible question summary at most once per execution. |
| 4 | Separate report calculations and scoring UI from unrelated work | Each extraction has a named responsibility, independent tests and an unchanged user workflow. |
| 5 | Verify the integrated result | Record test outcomes, measured write counts, manual checks and any gaps against the same revision. |

**Markdown policy** — Refresh automatic `by_question/*.md` summaries on completion or orderly interruption. During execution and after a crash, `responses/*.json` is authoritative.

## Global constraints

- Keep changes local to the native LLM-Bakeoff repository. Leave the archived Python workspace, user runs, caches, personal photos and unpublished work untouched.
- Maintain the current model selection, provider unloading, memory fallback, timeouts, cache identity, tokenizer, scoring scales, ranking weights and full denominators.
- Retain previous run and report readers, issued handoff validation, optional reference reuse and legacy HTML support. No schema migration, new dependency or retroactive score recalculation.
- Preserve exact-set validation, human verification, image order and pair integrity. A preview must never read another user collection as a fallback.
- Preserve the full-row disclosure targets, accessibility, text zoom and current window behavior.
- Use isolated fixtures and temporary build products. Never send private data or invoke a real external scorer as part of automatic checks.

## Review focus

1. An export made before a same-directory retry can still appear current. Cover both successful retry and rejected preflight in 1A.
2. A saved `stop` at 512 visible tokens can count as a normal timing sample. Cover 511, 512, unlimited and legacy records in 1B.
3. Two photo collections can use the same question ID. Open a previously collapsed row after switching folders in 2.
4. An interrupted retry can leave old Markdown for an answer that is now ineligible. Exercise replacement, removal and recovery in 3.
5. A failed or cancelled import can strand the UI in a busy state after extraction. Exercise error recovery and a second operation in 4B.

---

## Execution setup after approval

- [x] Confirm the chosen approach and Phase 3 behavior. Inspect `git status -sb`, `git rev-parse HEAD` and changes since `5038185`. Reconcile any intervening fixes before adding work.
- [x] Start a clean branch such as `codex/project-realignment` from the reviewed baseline. Preserve existing user edits. Keep commits scoped to independently tested tasks. Pushing and merging remain separate decisions.
- [x] Establish a baseline using the core and helper commands below. The previous merge recorded 73 Swift and 5 Python tests passing. Record actual counts and any existing failures for this run.
- [x] Record a baseline for the Markdown measurements in Phase 3 before changing the coordinator. Use the same deterministic fixture and build configuration for both measurements.

### Paths and checks

Paths below are relative to `NativeApp/` unless prefixed with `repo/`. App sources live in `LLMBakeoff/`, core tests in `LLMBakeoffTests/`, and all UI cases below in `LLMBakeoffUITests/LLMBakeoffUITests.swift`. New symbols and test names below are proposals. Existing test names are identified as such.

Run commands from the repository root in the same shell. Set up a new temporary directory per implementation session.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
checks="$(mktemp -d "${TMPDIR:-/tmp}/bakeoff-realignment.XXXXXX")"

bakeoff_core_checks() {
    swift test --package-path NativeApp --scratch-path "$checks/swift" "$@"
}

bakeoff_xcode_checks() {
    xcodebuild -project NativeApp/LLMBakeoff.xcodeproj -scheme 'LLM Bakeoff' \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "$checks/xcode" \
        CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO \
        "$@" test
}

bakeoff_core_checks
python3 script/test_scorer.py
```

For focused UI checks use `bakeoff_xcode_checks -only-testing:LLMBakeoffUITests/LLMBakeoffUITests/TEST_NAME`, replacing `TEST_NAME` with the stated method. Repeat the flag to select multiple cases. Confirm each named test actually ran. Use an unlocked Mac and the existing fixture host, temporary runs root and isolated preferences. Avoid concurrent UI sessions.

## Phase 1 — Scoring and timing consistency

### 1A. Retire the selected handoff when execution restarts

**Files** — `ContentView.swift`, `RunViewModel.swift`, `RunActions.swift` and the UI tests. Keep the fingerprint check in `NativeReport.swift`.

- [x] Add `testRetryInvalidatesExportedHandoff` using the existing retry fixture in `testRunStopsResumesRetriesAndRepeatsExactQuestions` and export panel flow in `testSavedRunOffersHandoffAndNativeReport`. Export while a failed answer remains. Confirm **Show Exported Handoff** is available.
- [x] Retry successfully in the same directory. Require **Export Handoff…** after completion, no old **Show Exported Handoff** item and no stale sharing instructions. Verify the previous export still exists. Run the new UI test and confirm the current UI fails the selection assertion.
- [x] Move the selected URL to `RunViewModel` as `private(set) var handoffURL: URL?`. Add `recordHandoff(_ url: URL, directory: URL, operation: UUID)` that accepts only the active operation and run. Update the export success path and read it from the existing run in both views.
- [x] Clear selection in `beginExecution` alongside `reportURL` and in `reset()`. Remove the directory-only observer. Preserve selection if a file picker is cancelled or resume validation fails before execution. Never delete the issued copy or disable manual import.
- [x] Exercise an interrupted run, a rejected resume and a second successful export. Confirm the new export is selected, the importer rejects changed-response results from the first export, and unchanged valid exports remain importable.
- [x] Run the three UI cases above plus `bakeoff_core_checks --filter 'scoredHandoff|rejectsScoresFromAnotherRun'`. Require zero failures. Review the change alongside the other Phase 1 fix. Both share the run model and were committed together in `98a21e8`.

### 1B. Use one cutoff rule for eligibility and timing

**Files** — `ResponseEligibility.swift`, `PerformanceSummary.swift`, `RunViewModel.swift`, `NativeReport.swift`, `VisionScoring.swift`, `ScoringTests.swift` and `RunCoordinatorTests.swift`.

- [x] Add `performanceUsesSavedVisibleLimit` using the existing metrics fixture. Assert the following for fresh tokenized records. Run `bakeoff_core_checks --filter 'performanceUsesSavedVisibleLimit|savedExactLimit|weightingAndMetrics'` and confirm the exact-limit sample is currently counted as fresh.

| Finish | Visible tokens | Saved limit | Fresh samples | Truncated |
| --- | ---: | ---: | ---: | ---: |
| stop | 511 | 512 | 1 | 0 |
| stop | 512 | 512 | 0 | 1 |
| stop | 513 | 512 | 0 | 1 |
| stop | 512 | 0 | 1 | 0 |
| length | 0 | 512 | 0 | 1 |

- [x] Add a mixed fixture. A valid 2-second answer plus a 20-second cutoff must yield a 2-second median. Check first-output and wall-rate medians too. Confirm cached responses never enter medians, long reasoning alone cannot trigger a cutoff, and short successful vision answers still contribute timing.
- [x] Extract `ResponseEligibility.isVisibleCutoff(_ response: StoredResponse, maxTokens: Int) -> Bool`. Share explicit length stops and the positive-limit comparison for measured visible tokens. Preserve the existing legacy near-limit heuristic for scoring only. Retain existing error, timeout and processing-version precedence.
- [x] Pass the resolved limit through `ModelMetrics.init(id:responses:maxTokens:)`, `PerformanceSummary.init(responses:maxTokens:)` and `WorkReportImporter.summarize(model:questions:rows:responses:maxTokens:)`. Use `ResponseEligibility.maxTokens(for:manifest:)` at live, text-report and vision-report call sites. Honor saved per-model overrides before the manifest limit. Update test callers explicitly.
- [x] Test a per-model override, unknown output count, legacy response without a tokenizer and a cached cutoff. Keep the existing performance minimum-length exemption and provider completion-token throughput calculation. Existing published reports remain historical snapshots.
- [x] Run `bakeoff_core_checks --filter 'performanceUsesSavedVisibleLimit|weightingAndMetrics|savedExactLimit|exactAnswerLimit|reasoningCannotTrigger|nativeReport|visionRun'`. Inspect a reopened fixture and a newly generated report for consistent counts. Commit after both paths pass.

## Phase 2 — Keep vision evidence with its report

**Files** — `RunViewModel.swift`, `LLMBakeoffApp.swift`, `ReportView.swift`, `NativeReportView.swift`, `VisionCorpus.swift`, `VisionTests.swift` and the UI tests.

- [x] Add `testOpenVisionReportKeepsOriginalPhotosAcrossFolderChanges`. Use two temporary verified collections with the same `photo-001` ID and distinct image sets (two images in A, one in B). Open report A, leave the question collapsed, return to **New Test**, choose folder B and then expand A. Confirm the old lookup can select B. Cover a missing ID in the core test.
- [x] Add `reportPreviewUsesSnapshotImagesInOrder` in `VisionTests.swift`. Compare the actual image bytes or fixture digests for both images in a comparison question, including after the active source changes. Do not rely on an accessibility label alone as proof of image identity.
- [x] Capture a read-only `[String: Question]` index from the validated vision set for a new, resumed or reopened run. Reuse existing question values and retain encoded images only once per snapshot. Keep text runs empty. Avoid a second file read or eager decoding of the whole collection.
- [x] Pass the matching report and its index together from `LLMBakeoffApp` into `ReportWindow`. Retain both for that URL across main-window reset or opening another run. Release the main window’s reference on reset and the report window’s on close. Keep the index out of Codable report data, PDF output and preferences.
- [x] Thread the indexed question through `NativeReportView`, `ReportAnswers` and `ReportQuestionDetail`. Feed `VisionPreview` the precise question and decode `Question.images` lazily off the main thread. Keep live test previews correct. Cancel outdated loads and show an accessible unavailable state if the expected image cannot be decoded. Never substitute the current collection.
- [x] Preserve current verification on opening or replaying a saved set. Keep public and personal sources separate. Test simultaneous windows, reopening a valid saved run, comparison image order, disclosure clicks and text zoom.
- [x] Run `bakeoff_core_checks --filter 'VisionTests|reportPreview|executiveReport'` and the new UI case plus `testMyPhotosUsesSeparateVerifiedQuestionsAndReplays` and `testVisionCorpusScoresLocallyAndRepeatsImages`. Confirm no image bytes were added to report JSON or PDF. Verify that resetting the main run releases its index while the window retains the selected snapshot. Commit independently.

## Phase 3 — Reduce repeated Markdown writes

**Files** — `RunCoordinator.swift`, `RunStore.swift`, `RunCoordinatorTests.swift`, `RunStoreTests.swift`, `repo/README.md` and `repo/docs/DEVELOPMENT.md`.

- [x] Confirm the timing decision above. Check for external readers, including any personal workflow that browses `by_question` during inference. No production reader was found within the native app during review.
- [x] Measure a deterministic 200-question, 10-model all-eligible run, then a partial retry and a cache-hit run. Count actual Markdown writes and bytes separately from JSON saves using temporary test instrumentation. The current loop suggests 2,000 incremental writes for the fresh fixture. Verify it before claiming a reduction.
- [x] Extend `interruptedRunRetainsResponsesAndSnapshot` and `runStoreWritesCompleteQuestionSnapshot`. Capture the current file names, ordering, usable answers, cache annotations and formatting. Confirm parity with the existing renderer and demonstrate the redundant writes.
- [x] For the proposed default, add `RunStore.refreshMarkdown(questions:manifest:responses:in:)` using `QuestionSet`, `RunManifest`, `[ResponseKey: StoredResponse]` and `URL`. Reuse `writeScoringInput` and restrict updates to known generated question filenames. Preserve unrelated files and untouched historical runs.
- [x] Remove the initial full rewrite and the per-answer and cache-hit rewrites. Refresh once on completion or orderly interruption while the run lock is held. Include partial successes after errors. Keep response persistence immediate, unload the provider promptly and preserve the original cancellation or failure.
- [x] Surface a Markdown write failure as an actionable warning without invalidating saved responses or a published report. Verify that a failed refresh does not leave a partially written individual file. Document how to regenerate after a crash by resuming the run.
- [x] Address the independent review finding. Refresh before saving the completion state and provide **Run → Rebuild Markdown Summaries** for completed runs that have no answers left to retry. Verify the lock, recovery after a failed write, and preservation of the manifest. The added menu action runs only on request and uses local data.
- [x] Run `bakeoff_core_checks --filter 'markdown|runStoreWrites|coordinatorPersists|interruptedRun|Cache|scoredHandoff'`. Verify crash recovery from JSON, failed-write recovery, a partial retry, a cache-only run and an all-ineligible question. Compare final Markdown and scoring inputs against the baseline.
- [x] For the default, require at most 200 Markdown writes on the fresh fixture and all 2,000 response records durable. Record before/after bytes. Update user guidance and commit only the selected strategy.

## Phase 4 — Focused structural cleanup

Keep this phase behavior-preserving. Review each extraction individually. Defer it if it introduces duplicate state, wider access or extra coordination without removing an existing dependency.

### 4A. Separate aggregation from score import

**Files** — `NativeReport.swift`, proposed `LLMBakeoff/ReportAggregation.swift`, `VisionScoring.swift`, `Package.swift`, `ReportTests.swift` and `ScoringTests.swift`.

- [x] Pin the existing outputs for mixed ranking buckets, all-skipped rows, category totals, vision points, model identity notes and Phase 1 timing. Reuse `nativeReportUsesBenchmarkCategoryWeighting` and `previousReportUsesSavedQuestionGroupsAndPreservesCategoryTotals`.
- [x] Move only the shared summary calculation to `ReportAggregation.summarize(model:questions:rows:responses:maxTokens:) -> ReportModel` with Phase 1B’s inputs. Update text and vision callers. Leave the importer responsible for result validation and publication. Keep `RankingPolicy` as the single weighting rule.
- [x] Register the new core file in the SwiftPM source list and check Xcode’s synchronized target membership. Preserve serialized fields, policy versions, fingerprints and report discovery.
- [x] Run `bakeoff_core_checks --filter 'Report|scoredHandoff|rejectsScores|weightingAndMetrics|VisionTests'`. Compare equivalent report data allowing only generated timestamps and IDs to differ. Commit if aggregation has one owner and both workflows pass.

### 4B. Isolate scoring operations from the main view

**Files** — `ContentView.swift`, `RunActions.swift`, `RunViewModel.swift`, proposed `LLMBakeoff/ScoringHandoffModifier.swift`, `Package.swift` and the UI tests.

- [x] Characterize cancelled pickers, an invalid import followed by a valid import, a failed export and a successful retry. Require operation release, usable controls and no incorrect report window. Extend `testSavedRunOffersHandoffAndNativeReport` or add `testHandoffFailureReleasesOperation`.
- [x] Move the two scoring folder pickers and their callbacks into a focused SwiftUI modifier. Pass the existing run, presentation bindings, reference directory, progress and error bindings. Use the existing exporter and importer. Keep the selected URL solely in the run model.
- [x] Preserve security-scoped access through asynchronous work, main-actor UI updates, operation and directory checks, error presentation and report window opening. Avoid new global state. Exclude the SwiftUI-only source from the core package and confirm Xcode includes it.
- [x] Run the new failure case and both Phase 1 handoff UI flows. Confirm identical menu actions, keyboard defaults and recovery after cancellation. Commit this extraction independently.
- [x] Review remaining question-selection responsibilities. Defer a separate extraction unless this work exposes a specific duplicated decision. Keep `RunIndexRecord` in its existing SwiftData schema and retain the historical handoff plan. Record the rationale in the completion summary. No duplicated selection decision surfaced. The current schema preserves existing caches.

## Phase 5 — Integrated verification and handoff

- [x] Freeze the candidate revision. Run `git diff --check 5038185...HEAD` using the actual branch base if it changed, review the complete diff and confirm only intended files changed.
- [x] Run `bakeoff_core_checks` and `python3 script/test_scorer.py` independently. Capture exit codes, discovered test counts and failures. Confirm the new regression cases ran.
- [x] Run `bakeoff_xcode_checks -resultBundlePath "$checks/Realignment.xcresult"` for the full hosted core and macOS UI suites. Use a fresh result path on reruns. Investigate failures and distinguish application regressions from desktop or permission issues.
- [x] Exercise an older saved text run and an issued handoff using copies. Verify opening, replay, retry, rejection of outdated results, valid import, ranking, the summary PDF and legacy report reading. Preserve original files.
- [x] Exercise public vision, isolated personal collections, paired questions, two report windows, folder switching and repeated expansion. Confirm the displayed images and answers belong to the same run. Check keyboard navigation, text zoom and the caret’s outer click area.
- [x] Compare recorded Markdown results and response durability against Phase 3 acceptance criteria. Check that no test data, build products, reports, photos or credentials appear in the diff.
- [x] If provider-facing behavior changed, arrange a small live text and vision smoke test on an available, idle provider with explicit permission to unload models. Record which provider and build were tested. Prior live feedback applies to the merged baseline only.
- [x] Review the complete branch for regressions. If any check fails, fix the owning task and rerun affected checks before updating the final record. Keep blocked or unrun checks visible.
- [x] Record the final revision, selected Markdown policy, actual results, remaining risks and deferred work below. Stop for review before publication.

### Completion record

| Evidence | Result |
| --- | --- |
| Baseline and candidate | `5038185` → `233ac34` including the signed Markdown recovery fix. |
| Swift core and Python helper | Baseline 73 Swift and 5 Python. Candidate 78 Swift and 5 Python. Both commands exited 0. |
| Hosted core and UI suites | The full Xcode run exited 0 on `233ac34`. All 78 hosted core tests and 15 UI tests passed. Two additional UI checks in a disposable copy with identical app sources also passed. |
| Retry, cutoff and historical compatibility | Passed saved-limit, retry and handoff tests in core. A temporary fixture issued by `5038185` was copied, imported, reopened, exported to summary PDF, retried and replayed. The candidate rejected stale scores after retry and preserved the question fingerprint on replay. Legacy HTML discovery and rendering passed. |
| Vision source isolation and PDF privacy | Snapshot order, reset, public replay, pair scoring and JSON checks passed. A temporary vision PDF check found neither the sample images nor their Base64 data. The UI verified personal replay, folder switching and two simultaneous reports sharing a question ID. |
| Markdown policy and file counts | Automatic refresh on completion or orderly interruption. See file counts below. |
| Live checks, limitations and follow-up | Provider request and loading behavior stayed unchanged. Tests used local fixtures. Live providers were not exercised and no live models were unloaded. |

### Review and verification

- The independent branch review identified a gap in recovery after a Markdown write failure. With every response usable, **Retry Failed Responses** is unavailable. The new rebuild action addresses this without changing saved scores or loading models. A regression test reproduced the failure and passed after the fix.
- Before the scoring extraction, the UI test passed cancellation, export failure, invalid import and corrected import. During the first integrated run on `5e44193`, the scoring menu disappeared after focus was lost. Settings resize, text zoom and public vision then failed to activate the app. macOS reported a locked session. The updated test waits for the alert to close and reactivates the app.
- The unlocked rerun covered the scoring workflow through report reopening, disclosure clicks near the edge, keyboard shortcuts and zoom. The retry test also removed a generated summary from a disposable fixture and verified that **Rebuild Markdown Summaries** restored its exact bytes.
- The existing question selection and SwiftData schema remain in place. No duplicate selection decision was found. The prior scoring handoff plan is retained as history.

### Markdown output checks

A temporary debug fixture ran 200 questions against 10 synthetic models. Counts cover generated Markdown only. Response JSON stayed durable per answer. Background GPU workloads make runtime comparisons unreliable. Elapsed time, throughput and stop latency are excluded from the assessment. Timing calculations in the app are tested with fixed synthetic values.

| Scenario | Writes before → after | Bytes before → after | Saved responses after |
| --- | ---: | ---: | ---: |
| Fresh | 2,000 → 200 | 1,641,700 → 267,670 | 2,000 |
| Retry ten missing responses | 210 → 200 | 279,899 → 267,670 | 2,000 |
| Cache only | 2,000 → 200 | 1,685,700 → 275,670 | 2,000 cached |
| Orderly stop | 1,001 → 200 | 534,224 → 152,785 | 1,001 |

The recovery build produced the same Markdown write counts and byte totals as the initial implementation.

**Rollback** — Keep each task independently revertible. Reverse dependent extractions before reverting their inputs. Restore the previous Markdown scheduling if needed. No task requires deleting user files, changing the saved format, clearing a cache or rebuilding historical reports.
