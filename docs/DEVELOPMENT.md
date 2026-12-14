# Development

The app target and shared scheme are in `NativeApp/LLMBakeoff.xcodeproj`. `NativeApp/Package.swift` builds the non-UI benchmark core and its tests with Swift Package Manager. Xcode builds the app and runs hosted core and UI tests. The project targets macOS 27 on arm64 and does not require Python, Conda, or a cloud scoring API.

## Resources

- `NativeApp/Resources/catalog.json` is the text catalog actually bundled with the app. The markdown files in `questions/` are reference sources; there is no native corpus compiler in this repository. Keep the catalog and its tests consistent when editing questions.
- `NativeApp/Resources/generation-defaults.json` supplies prompts and generation defaults. `scoring-rubrics.json` supplies text scoring rubrics included in handoffs. The app validates imported scoring results before creating reports.
- `vision/` is a folder resource included by the Xcode project. Manifests, answer keys, images and hashes are required for the public vision corpus and saved-set validation. Preserve the accompanying credits and licenses. The personal photo templates are copied into My Photos in the selected app data folder when a user opens My Photos.
- Runs are independent snapshots in the selected app data folder. The default is Application Support. Do not add user data, personal images, local tokens or exported reports to the repository.

## Checks

Run `swift test --package-path NativeApp` for the core suite. The Xcode scheme also includes hosted and UI tests. The test command in the README ad hoc signs the UI test runner. Unlock the desktop and grant macOS automation access when requested. The UI suite uses isolated test data and a fixture runtime; it does not replace testing against an actual LM Studio or Unsloth server. For runtime changes, verify model discovery, a small run and saved-set replay with a locally configured server.

`./script/build_and_run.sh` builds and launches the Debug app. It accepts `--verify`, `--debug`, `--logs` and `--telemetry`. Use `DEVELOPER_DIR` when the desired Xcode is not `/Applications/Xcode.app`. Build products are written under the temporary directory.

## Scoring and interpretation

Text scoring is a manual handoff. Each exported question contains the applicable rubric and binding information; preserve those fields in imported results. Vision scoring is exact-answer based, with a 30-point match or zero. Public dataset annotations and Bakeoff-derived prompts are distinct; consult `vision/README.md` for methodology, sample attribution and limits. Compare models on identical snapshots and inspect category-level outcomes rather than treating the combined score as a universal measure.
