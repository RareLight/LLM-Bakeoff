# LLM Bakeoff

LLM Bakeoff is a native macOS app for comparing local language and vision models. It sends the same saved question set to models served by LM Studio or Unsloth Studio, records responses and performance, and produces reports. Text responses are scored through a manual ChatGPT Work handoff; vision answers are scored locally. Python is not required.

## Requirements

- Apple Silicon Mac running macOS 27 or later.
- Xcode 27 or later with its macOS SDK and command-line tools selected.
- LM Studio or Unsloth Studio running its local API, with models already installed. Unsloth models must be present in the configured Hugging Face cache. A vision-capable model is needed for image tests.
- For text scoring, access to ChatGPT Work or another workflow capable of following the exported scoring contract.

The app does not download or install models. Configure and start the provider separately.

## Build and launch

Open `NativeApp/LLMBakeoff.xcodeproj` in Xcode, select the shared **LLM Bakeoff** scheme and run it on My Mac. Alternatively, from the repository root:

```sh
./script/build_and_run.sh
```

The script uses `/Applications/Xcode.app` by default. If Xcode is installed elsewhere, set `DEVELOPER_DIR` to its `Contents/Developer` directory before running it. The local build is unsigned and is intended for use on your Mac.

## Configure a runtime

1. Start the local server in LM Studio or Unsloth Studio.
2. Open **LLM Bakeoff → Settings**. The defaults are `http://localhost:12042` for LM Studio and `http://127.0.0.1:8888` for Unsloth. Change these to match your server and set the Hugging Face cache path for Unsloth.
3. If Unsloth requires a token, enter it in Settings and click **Save**. The app stores it in Keychain bound to the configured server origin. Alternatively, `UNSLOTH_TOKEN` applies to the default Unsloth origin; set `UNSLOTH_TOKEN_URL` as well for another origin.
4. In **Settings → New tests → Default API provider**, choose LM Studio or Unsloth Studio. Bakeoff uses LM Studio until you change this setting. The **Runtime** picker in the main window lets you switch temporarily without changing your preference for future launches.
5. In **New Test**, refresh the model list and choose models. If a model is missing, check the server, address and cache configuration.

The app sends questions, responses and any images to the configured endpoint. Verify that it is a trusted local server before running private material.

## Text size

Use **View → Zoom In** (⌘=), **Zoom Out** (⌘−) or **Actual Size** (⌘0). Text zoom changes in 10% steps from 80% to 200% and persists across launches. It applies to the app and in-app reports. Exported files keep their original formatting.

## Response limits and context

In **Settings → New tests → Response limit**, choose a per-answer ceiling from 512 to 131,072 tokens. The default is 8,192. **Runtime default** omits the output limit from benchmark requests and lets the provider decide. The one-token warmup is separate. The run records the limit in its manifest (zero means runtime default). Resuming or retrying uses the saved settings. To change the limit for the same questions, choose **Run → Run This Question Set Again**.

**Settings → New tests → Model context** defaults to **Runtime default**, which lets the provider choose the context size. Choose 1,024–262,144 tokens to request a specific window.

**Bakeoff runs one model at a time.** Before each fresh load, including retries, it unloads all models on the selected server, even ones loaded by another app. This can interrupt other work. Bakeoff checks that the server is empty, loads the requested model and unloads it after use. A model with only completed or reusable cached responses requires no runtime changes. If Bakeoff cannot clear the server, it stops and preserves completed answers. Once the server is available, use **Retry Failed Responses** or **Resume Test**.

Both context modes need the provider’s model management API. Bakeoff uses LM Studio’s [list](https://lmstudio.ai/docs/developer/rest/list), [unload](https://lmstudio.ai/docs/developer/rest/unload) and [load](https://lmstudio.ai/docs/developer/rest/load) endpoints or Unsloth Studio’s `/api/inference/status`, `/api/inference/unload` and `/api/inference/load`. Unsloth’s idle check stays enabled during loading.

If the provider refuses a load for lack of memory, Bakeoff retries with 75% and then 50% of the original request. For example, 32,768 becomes 24,576 and then 16,384. This leaves the answer limit unchanged. The run manifest records the request, attempts and reported context. A failed load skips requests for that model and leaves them available for retry. Authentication and other unrelated errors bypass the reductions. **Resume Test** uses the saved request.

After each model warms up, Bakeoff checks the loaded context before sending benchmark questions. It reads the loaded model’s context in Unsloth or the [loaded instance configuration](https://lmstudio.ai/docs/developer/rest/list) in LM Studio. The prompt and answer share that window. If the runtime reports fewer than 1,024 tokens or the response limit would fill the entire window, the progress view warns you. **Unavailable** means the runtime did not provide a usable reading for that model. Check the displayed size, since a provider can adjust a request.

Three consecutive fresh answers ending with a length cutoff trigger a persistent warning even without context metadata. Similar prompt-plus-completion totals suggest a shared ceiling but cannot establish the actual loaded context. Warnings are advisory. If answers are being cut short, use **Stop Test**. With **Runtime default**, adjust the provider settings before resuming. For a different explicit context, change Settings and repeat the question set. Bakeoff retries truncated responses. If the original model cannot be verified, start a new run with the saved question set.

## Run a text benchmark

Choose **Text**, select models and start the test. **Customize** controls which sets contribute questions. The text pool has 1,190 runnable questions in 51 categories. Questions requiring tool execution are excluded.

The app draws one random question without replacement from each category per round. It shuffles the category order, so each category has the same chance of a slot in a partial round. Exhausted categories drop out. For example, a 30-question run across categories of 100, 200 and 50 questions gives each category 10 slots. A set containing several categories can contribute more questions than a single-category set. With the default 20 questions and all sets selected, some categories will be absent.

To focus on medicine, select only **medical** in **Customize**. The default 20 gives you five cases each in knowledge, differential diagnosis, decision making and patient education. Enter 100 for the entire [medical benchmark](docs/MEDICAL.md).

**Use Saved Question Set…** replays a run’s `questions.json` in its original order without sampling. Unsupported exact sets are rejected before starting. Sampling determines which questions appear. The report applies its own ranking weights to the answers.

Each run saves its exact questions, settings, model responses and metrics. For a fair model comparison, reuse the same question set. The app displays first visible output latency when measurable, elapsed time, output tokens and throughput. Performance summaries use fresh responses that finished normally. Response cache reuse is optional and limited to supported verified model identities.

### Score text responses and generate a report

1. Open a finished or interrupted run and choose **Scoring → Export ChatGPT Work Handoff…**. Select a destination folder.
2. Give the exported `PROMPT.md` and folder contents to your scoring workflow. The folder includes anonymized question and response files, a question snapshot and a separate model mapping. Treat the export as sensitive.
3. Have the scorer write only the JSON files in the handoff’s `results` folder, check completeness and stop. Each result must retain its binding fields and meet the supplied rubric.
4. In the same run, choose **Scoring → Import Scored Handoff and Generate Report…** and select the handoff folder. The app checks the results against the original export and run, then creates a native report, self-contained HTML report and audit copy.

Scores are normalized to 30 points per question for reporting. Failed, filtered and unscored responses remain in the denominator. Review scoring results for errors; an external scorer is not guaranteed to be correct.

## Run a vision benchmark

Choose **Vision**, refresh the model list and select a model marked Vision. The bundled public benchmark has 200 questions across 11 categories. Start with the default 20, choose **Use All 200**, or restrict categories with **Customize**. Presence questions are sampled in pairs. Comparison questions require a provider and model that accept two images in one request; the Vision badge alone does not establish that capability.

Vision answers are scored locally using the supplied references. **View Report** shows the results; an HTML report is saved with the run. Repeat the exact set using **Run → Run This Question Set Again** or a saved `questions.json`. The snapshot embeds images and references. [Vision methodology, limitations and dataset credits](vision/README.md).

To use your own human-verified photos, open **My Photos Folder…** in the Vision screen and follow the [photo setup guide](vision/templates/README.md) and [metadata template](vision/templates/metadata.json). Personal photos and the public benchmark are sampled separately. Previously unpublished photos reduce possible training overlap but do not prove a model has never seen similar material.

## Your data and privacy

From **New Test**, open **Settings → App data → Choose Folder…** to select the folder for `Runs`, `My Photos` and the optional `Responses.store` cache. **Use Default** returns to `~/Library/Application Support/LLM Bakeoff`. Switching folders leaves existing files in place. Choose the previous folder to see its interrupted runs and verified photo collection again. **Open Saved Run…** can also open an older run directly. Reports and scoring audit copies stay inside their original run. You choose the destination for each exported handoff.

New run folders use UTC timestamps such as `2026-12-14T15-57-34.123Z`. In **Open Saved Run…**, select the folder containing `manifest.json`. Older timestamp and UUID folders remain readable. In **Interrupted tests**, **Clear** asks before moving the listed unfinished run folders to Trash. This includes any partial reports inside those folders. Completed runs and separately exported handoffs stay in place.

The app uses macOS preferences for settings and Keychain for tokens. The UI test runner has its own macOS container. The app no longer writes to SwiftData’s generic `default.store` or reuses its cached responses. Existing stores are left untouched.

Saved vision sets and HTML reports embed image bytes; handoffs contain questions and model responses. Protect these files and any backups or copies you share. If response caching is enabled, eligible responses can also be stored locally. The token is saved in Keychain, not in this repository. Do not commit tokens, personal photos, exports or run data.

## Test and develop

```sh
swift test --package-path NativeApp
xcodebuild -project NativeApp/LLMBakeoff.xcodeproj -scheme 'LLM Bakeoff' -destination 'platform=macOS,arch=arm64' CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO test
```

The Xcode scheme includes core and macOS UI tests. UI tests need an unlocked desktop and may require automation permission. See [development notes](docs/DEVELOPMENT.md) for resource layout and test details.

## Repository contents and licenses

- `NativeApp/` contains the Xcode project, Swift app, bundled text catalog and tests.
- `vision/` contains the public vision benchmark, image files, source credits, licenses and private photo template.
- `questions/` contains reference text question sources. The app loads the bundled `NativeApp/Resources/catalog.json`; editing the reference files alone does not update it.
- `script/` contains the local build and launch helper.

The project license is in [LICENSE](LICENSE). Bundled datasets and images have their own terms and attribution requirements; see [vision credits](vision/CREDITS.md), [vision methodology](vision/README.md) and [dataset licenses](vision/licenses/).
