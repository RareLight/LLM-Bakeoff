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

## Text size and windows

The main window opens sized for the New Test form, within the usable area of your display. Drag a window edge or corner to choose a different size. Bakeoff remembers the main window size and text zoom across launches. If you choose a smaller window or the content exceeds the available space, you can scroll to reach the remaining controls.

Use **View → Zoom In** (⌘+ or ⌘=), **Zoom Out** (⌘−) or **Actual Size** (⌘0). Text zoom changes in 10% steps from 80% to 200% and persists across launches. It applies to the app and in-app reports. Exported files keep their original formatting.

Reports open in separate, resizable windows so you can keep results visible while working on another run. The initial size fits the report to the available display area. Rankings switch from a table to labeled values when the window narrows or the text grows. Long reports scroll vertically. Use **Done** or ⌘W to close a report.

## Response limits and context

In **Settings → New tests → Response limit**, choose 512–131,072 visible answer tokens per question. The default is 8,192. Bakeoff ignores separate reasoning fields and strips recognized thinking blocks before counting. It uses the same offline `cl100k_base` tokenizer for every model, so visible counts can differ from the provider’s native counts. When the answer reaches the limit, Bakeoff cancels the stream and marks the answer as truncated. **Runtime default** removes Bakeoff’s answer ceiling.

**Time limit (seconds)** defaults to 600 per question. Enter a positive number of seconds. The timer covers the request, thinking and visible answer, including time spent waiting for the first token. Model loading and the separate one-token warmup happen before this timer starts.

Bakeoff saves both limits in the run manifest. **Retry Failed Responses** keeps the saved timeout and applies the saved token limit to visible answers, including in older runs. To change the limits for the same questions, choose **Run → Run This Question Set Again**.

**Settings → New tests → Model context** defaults to **Runtime default**, which lets the provider choose the context size. Choose 1,024–262,144 tokens to request a specific window.

**Bakeoff runs one model at a time.** Before each fresh load, including retries, it unloads all models on the selected server, even ones loaded by another app. This can interrupt other work. Bakeoff checks that the server is empty, loads the requested model and unloads it after use. A model with only completed or reusable cached responses requires no runtime changes. If Bakeoff cannot clear the server, it stops and preserves completed answers. Once the server is available, use **Retry Failed Responses** or **Resume Test**.

Both context modes need the provider’s model management API. Bakeoff uses LM Studio’s [list](https://lmstudio.ai/docs/developer/rest/list), [unload](https://lmstudio.ai/docs/developer/rest/unload) and [load](https://lmstudio.ai/docs/developer/rest/load) endpoints or Unsloth Studio’s `/api/inference/status`, `/api/inference/unload` and `/api/inference/load`. Unsloth’s idle check stays enabled during loading.

For text tests, Bakeoff asks Unsloth to skip the vision components (`disable_vision`) to save memory. Vision tests keep the normal load settings. If Unsloth says no context fits, close memory-intensive apps or choose a smaller model or quantization. Expand the error for the original diagnostic.

If the provider refuses an explicit context for lack of memory, Bakeoff retries with 75% and then 50% of the original request. For example, 32,768 becomes 24,576 and then 16,384. This leaves the answer limit unchanged. The run manifest records the request, attempts and reported context. A failed load skips requests for that model and leaves them available for retry. Authentication and other unrelated errors bypass the reductions. **Resume Test** uses the saved request.

After each model warms up, Bakeoff checks the loaded context before sending benchmark questions. It reads the loaded model’s context in Unsloth or the [loaded instance configuration](https://lmstudio.ai/docs/developer/rest/list) in LM Studio. The prompt, thinking and visible answer share that window. The provider can still stop generation at its own limits before any answer appears. If the runtime reports fewer than 1,024 tokens or the response limit would fill the entire window, the progress view warns you. **Unavailable** means the runtime did not provide a usable reading for that model. Check the displayed size, since a provider can adjust a request.

Three consecutive fresh answers ending with a length cutoff trigger a persistent warning even without context metadata. Similar prompt-plus-completion totals suggest a shared ceiling but cannot establish the actual loaded context. Warnings are advisory. If answers are being cut short, use **Stop Test**. With **Runtime default**, adjust the provider settings before resuming. For a different explicit context, change Settings and repeat the question set. Bakeoff retries truncated responses. If the original model cannot be verified, start a new run with the saved question set.

## Run a text benchmark

Choose **Text**, select models and start the test. **Customize** controls which sets contribute questions. The text pool has 1,190 runnable questions in 51 categories. Questions requiring tool execution are excluded.

The app draws one random question without replacement from each category per round. It shuffles the category order, so each category has the same chance of a slot in a partial round. Exhausted categories drop out. For example, a 30-question run across categories of 100, 200 and 50 questions gives each category 10 slots. A set containing several categories can contribute more questions than a single-category set. With the default 20 questions and all sets selected, some categories will be absent.

To focus on medicine, select only **medical** in **Customize**. The default 20 gives you five cases each in knowledge, differential diagnosis, decision making and patient education. Enter 100 for the entire [medical benchmark](docs/MEDICAL.md).

**Use Saved Question Set…** replays a run’s `questions.json` in its original order without sampling. Unsupported exact sets are rejected before starting. Sampling determines which questions appear. The report applies its own ranking weights to the answers.

Each run saves its exact questions, settings, model responses and metrics. For a fair model comparison, reuse the same question set. The app records first visible output latency when measurable, elapsed time and visible answer tokens. Throughput uses the provider’s total completion count, which can include reasoning. A cancelled stream may end before usage totals arrive. Performance summaries use fresh responses that finished normally. Response cache reuse is optional and limited to supported verified model identities.

### Score text responses and generate a report

1. Open a finished or interrupted run and choose **Scoring → Export ChatGPT Work Handoff…**. Select a destination folder.
2. For new exports, share just `PROMPT.md`, `score.py` and the `grading` folder together. Leave the original export in place, including `model-mapping.json`, `questions` and `questions-snapshot.json`. The scorer sees anonymous labels, but answers can identify their authors. Treat all shared files as sensitive.
3. Ask the scorer to follow `PROMPT.md`. The optional helper uses Python 3 on the scoring side to assemble and check results. The prompt also describes manual JSON output. If you shared a copy, copy only the returned JSON files into the original export’s `results` folder. Never run a returned script.
4. In the same run, choose **Scoring → Import Scored Handoff and Generate Report…** and select the handoff folder. The app checks the results against the original export and run, then saves the native report and audit copy in the run folder.

Older exports still work with their original prompt and files. For new exports, each batch shares an exact rubric, with up to four questions and an estimated 16,000 input tokens. Larger single questions are kept whole. The scorer establishes common criteria and verifies shared facts once, then grades each answer independently. The app retains complete audit files. Only the compact scoring inputs need to enter the judge’s context.

**Settings → App data → Save and reuse scoring references** is off by default. When enabled, a successful import can save the scorer’s optional criteria, URLs and verification dates under `Scoring References` in the selected app data folder. Later exports include matching research. Treat this as unverified guidance. Medical, factual and other changing references require rechecking and expire from reuse after 30 days. Stable criteria remain eligible until the question or scoring contract changes. Scorers must verify high-stakes claims and reassess all answers. Turn the setting off to stop reading and writing the cache. To clear it, remove the `Scoring References` folder while the app is closed. Copies already included in exports, results and reports remain there.

Scores are normalized to 30 points per question for reporting. Failed, filtered and unscored responses remain in the denominator. Review scoring results for errors; an external scorer is not guaranteed to be correct.

## Read and share results

Choose **View Report** to open a resizable window. Use **⌘+**, **⌘−** and **⌘0** to enlarge, reduce or reset text.

- **Overview** shows the combined ranking, scored and skipped responses, timing and speed. Sort by score, points, model name, wall rate or first output.
- **Categories** compares models side by side. Switch **Compare by** to **Question group** for a broader comparison. Select **Agentic coding** to see coding tasks marked agentic across categories. If the models exceed the window width, use the arrows to page through them.
- **Answers** groups questions and lets you filter or search by prompt, ID or category. Expand a question to compare scores, grader notes and responses. Vision questions include image previews.
- **Scoring** explains the ranking weights. The comparison table shows points earned as a percentage of available points in each row. A combined ranking may differ because questions can contribute to multiple ranking buckets.

Choose **Export Summary PDF…** to save a shareable summary of the whole run, including model names, group results, timing and scoring context. It omits prompts, answers, grader notes and images. The app no longer generates HTML. Existing reports stay in place.

## Run a vision benchmark

Choose **Vision**, refresh the model list and select a model marked Vision. The bundled public benchmark has 200 questions across 11 categories. Start with the default 20, choose **Use All 200**, or restrict categories with **Customize**. Presence questions are sampled in pairs. Comparison questions require a provider and model that accept two images in one request; the Vision badge alone does not establish that capability.

Vision answers are scored locally using the supplied references. **View Report** shows the results saved with the run. Repeat the exact set using **Run → Run This Question Set Again** or a saved `questions.json`. The snapshot embeds images and references. [Vision methodology, limitations and dataset credits](vision/README.md).

To use your own human-verified photos, open **My Photos Folder…** in the Vision screen and follow the [photo setup guide](vision/templates/README.md) and [metadata template](vision/templates/metadata.json). Personal photos and the public benchmark are sampled separately. Previously unpublished photos reduce possible training overlap but do not prove a model has never seen similar material.

## Your data and privacy

Bakeoff saves each response immediately in the run’s `responses` folder. It refreshes the human-readable Markdown files in `by_question` when the run finishes, when you stop it, or when it handles an interruption. During a run or after a crash, those summaries can be out of date. Resuming the run rebuilds them at the next stop or completion. Scoring reads the saved JSON directly.

To repair missing or outdated summaries, open the saved run and choose **Run → Rebuild Markdown Summaries**. Bakeoff regenerates the files from saved responses without starting a model. Keep personal notes in separate files because this replaces generated summaries.

From **New Test**, open **Settings → App data → Choose Folder…** to select the folder for `Runs`, `My Photos` and the optional `Responses.store` cache. **Use Default** returns to `~/Library/Application Support/LLM Bakeoff`. Switching folders leaves existing files in place. Choose the previous folder to see its interrupted runs and verified photo collection again. **Open Saved Run…** can also open an older run directly. Reports and scoring audit copies stay inside their original run. You choose the destination for each exported handoff.

New run folders use UTC timestamps such as `2026-12-14T15-57-34.123Z`. In **Open Saved Run…**, select the folder containing `manifest.json`. Older timestamp and UUID folders remain readable. In **Interrupted tests**, **Clear** asks before moving the listed unfinished run folders to Trash. This includes any partial reports inside those folders. Completed runs and separately exported handoffs stay in place.

The app uses macOS preferences for settings and Keychain for tokens. The UI test runner has its own macOS container. The app no longer writes to SwiftData’s generic `default.store` or reuses its cached responses. Existing stores are left untouched.

Saved vision sets and older HTML reports embed image bytes. Handoffs contain questions and model responses. Protect these files and any backups or copies you share. If response caching is enabled, eligible responses can also be stored locally. The token is saved in Keychain, not in this repository. Do not commit tokens, personal photos, exports or run data.

## Test and develop

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path NativeApp
xcodebuild -project NativeApp/LLMBakeoff.xcodeproj -scheme 'LLM Bakeoff' -destination 'platform=macOS,arch=arm64' CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO test
```

The Xcode scheme includes core and macOS UI tests. UI tests need an unlocked desktop and may require automation permission. See [development notes](docs/DEVELOPMENT.md) for resource layout and test details.

## Repository contents and licenses

- `NativeApp/` contains the Xcode project, Swift app, bundled text catalog and tests.
- `vision/` contains the public vision benchmark, image files, source credits, licenses and private photo template.
- `questions/` contains reference text question sources. The app loads the bundled `NativeApp/Resources/catalog.json`; editing the reference files alone does not update it.
- `script/` contains build, scoring test and source index utilities.

The project license is in [LICENSE](LICENSE). Bundled datasets and images have their own terms and attribution requirements; see [vision credits](vision/CREDITS.md), [vision methodology](vision/README.md) and [dataset licenses](vision/licenses/).
