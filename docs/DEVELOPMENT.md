# Development

The app target and shared scheme are in `NativeApp/LLMBakeoff.xcodeproj`. `NativeApp/Package.swift` builds the non-UI benchmark core and its tests with Swift Package Manager. Xcode builds the app and runs hosted core and UI tests. The project targets macOS 27 on arm64 and does not require Python, Conda, or a cloud scoring API.

## Resources

- `NativeApp/Resources/catalog.json` is the text catalog actually bundled with the app. The markdown files in `questions/` are reference sources; there is no native corpus compiler in this repository. Keep the catalog and its tests consistent when editing questions.
- `NativeApp/Resources/generation-defaults.json` supplies prompts and generation defaults. `scoring-rubrics.json` supplies text scoring rubrics included in handoffs. The app validates imported scoring results before creating reports.
- `vision/` is a folder resource included by the Xcode project. Manifests, answer keys, images and hashes are required for the public vision corpus and saved-set validation. Preserve the accompanying credits and licenses. The personal photo templates are copied into My Photos in the selected app data folder when a user opens My Photos.
- `LLMBakeoff/cl100k_base.tiktoken.gz` contains the [cl100k_base vocabulary](https://openaipublic.blob.core.windows.net/encodings/cl100k_base.tiktoken) from [tiktoken](https://github.com/openai/tiktoken). The uncompressed SHA-256 is `223921b76ee99bde995b7ff738513eef100fb51d18c93597a113bcffe865b2a7`. Keep `tiktoken-license.txt` alongside it. Both targets bundle these resources. The Swift tokenizer counts ordinary text only and never downloads data.
- Runs are independent snapshots in the selected app data folder. The default is Application Support. Do not add user data, personal images, local tokens or exported reports to the repository.

## Checks

The coordinator writes response JSON before publishing each saved event. It refreshes Markdown once under the run lock after unloading the last model, including on orderly interruption. A Markdown write failure should surface a warning while leaving the inference result intact. For persistence changes, test interrupted runs, cache hits, stale summaries and an unwritable `by_question` path.

Run `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path NativeApp` for the core suite. Command Line Tools alone may lack SwiftData macros. Run `python3 script/test_scorer.py` for isolated scoring helper tests. The Xcode scheme also includes hosted and UI tests. The test command in the README ad hoc signs the UI test runner. Unlock the desktop and grant macOS automation access when requested. The UI suite uses isolated test data and a fixture runtime; it does not replace testing against an actual LM Studio or Unsloth server. For runtime changes, verify model discovery, a small run and saved-set replay with a locally configured server.

`./script/build_and_run.sh` builds and launches the Debug app. It accepts `--verify`, `--debug`, `--logs` and `--telemetry`. Use `DEVELOPER_DIR` when the desired Xcode is not `/Applications/Xcode.app`. Build products are written under the temporary directory.

## Report design

[HELM](https://arxiv.org/abs/2211.09110) compares models across scenarios and metrics and makes prompts and completions inspectable. [NIST’s evaluation guidance](https://www.nist.gov/news-events/news/2026/02/new-report-expanding-ai-evaluation-toolbox-statistical-models) discusses uncertainty and assumptions behind benchmark results. Bakeoff pairs scores with sample sizes, skips and timing, and links each comparison to the underlying answers. Rankings describe the selected run. The report makes no statistical significance claims.

A completed native report needs a matching run fingerprint, \`report.json\` and the \`complete\` marker. Older reports recover missing question groups by ID from the run snapshot. Each question appears once per comparison mode. Overlapping ranking buckets remain separate from these browsing groups. Only the on-demand executive PDF is meant for sharing. Keep the run and scoring evidence private.

## Scoring and interpretation

Text scoring is a manual handoff. Prompt version 4 adds `grading/` and `score.py` to schema 2. The app compares the returned inputs with its issued copy, validates the original five result bindings and scores, then publishes the report and audit copy. Version 3 prompts retain the earlier import path. Keep the original folder intact. Only the returned result files belong in it.

The optional helper uses the Python standard library in the scoring environment. It reads machine bindings separately from what the judge sees. A SHA-256 over each rubric and question pair detects accidental changes to the shared scoring inputs. Use UTF-8 JSON for results. Run these commands from a trusted, fresh copy of the scoring package.

- `python3 -I score.py status` checks existing results, fills all-skipped cases and lists pending batches. A successful exit can still list pending work. Check the ready count.
- `python3 -I score.py show 1` prints a rubric and the remaining questions in the first batch. Batches use the bundled tokenizer and include the rubric cost. The budget excludes prompt, output and research overhead.
- `python3 -I score.py write 0001` takes eligible scores on standard input, validates them and publishes the fully bound JSON without overwriting any existing file. Use a local filesystem supporting hard links or the manual fallback in PROMPT.md.
- `python3 -I score.py references 0001 0002` prints references from validated results without scores. Omit the numbers to see all. Resume with status. If a file needs correction, keep a backup outside results, move that file aside and regrade it.

The optional `reference` result field contains `criteria`, `sources`, UTC `verified` (YYYY-MM-DD) and `freshness` (stable or recheck). Receipt of a reference does not establish its accuracy. The cache uses a versioned SHA-256 of the issued grader question, rubric text, dimensions and maximum. It excludes export identity, scores and contestants. Current guidance expires 30 days after the verification date at midnight UTC. Medical and factual rubrics always force rechecking. Missing, corrupt or inaccessible cache entries are misses. Storage is best effort after publication.

Run `python3 script/build_medical_sources.py` after changing the source tables in MEDICAL.md or the bundled medical questions. The generated `LLMBakeoff/medical-sources.json` matches IDs and exact prompt hashes. Linked material is suggested for verification. No page contents are fetched by the app.

Vision scoring is exact-answer based, with a 30-point match or zero. Public dataset annotations and Bakeoff-derived prompts are distinct; consult `vision/README.md` for methodology, sample attribution and limits. Compare models on identical snapshots and inspect category-level outcomes rather than treating the combined score as a universal measure.
