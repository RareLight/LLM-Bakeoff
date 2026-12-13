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
4. In **New Test**, select the runtime, refresh the model list and choose models. If a model is missing, check the server, address and cache configuration.

The app sends questions, responses and any images to the configured endpoint. Verify that it is a trusted local server before running private material.

## Run a text benchmark

Choose **Text**, select models and start the test. The default is 20 questions sampled across the selected categories. **Customize** changes the sampling pool. Questions requiring tool execution are excluded from text-only sampling. Use **Use Saved Question Set…** to repeat a previous run from its `questions.json`; unsupported exact sets are rejected before starting.

Each run saves its exact questions, settings, model responses and metrics. For a fair model comparison, reuse the same question set. The app displays first visible output latency when measurable, elapsed time, output tokens and throughput. Performance summaries use fresh responses that finished normally. Response cache reuse is optional and limited to supported verified model identities.

### Score text responses and generate a report

1. Open a finished or interrupted run and choose **Export ChatGPT Work Handoff…**. Select a destination folder.
2. Give the exported `PROMPT.md` and folder contents to your scoring workflow. The folder includes anonymized question and response files, a question snapshot and a separate model mapping. Treat the export as sensitive.
3. Save the scorer's output in the handoff's `results` folder as instructed in the prompt. Each result must retain its binding fields and meet the supplied rubric.
4. In the same run, choose **Import Scored Handoff and Generate Report…** and select the handoff folder. The app checks the results against the original export and run, then creates a native report, self-contained HTML report and audit copy.

Scores are normalized to 30 points per question for reporting. Failed, filtered and unscored responses remain in the denominator. Review scoring results for errors; an external scorer is not guaranteed to be correct.

## Run a vision benchmark

Choose **Vision**, refresh the model list and select a model marked Vision. The bundled public benchmark has 200 questions across 11 categories. Start with the default 20, choose **Use All 200**, or restrict categories with **Customize**. Presence questions are sampled in pairs. Comparison questions require a provider and model that accept two images in one request; the Vision badge alone does not establish that capability.

Vision answers are scored locally using the supplied references. **View Report** shows the results; an HTML report is saved with the run. Repeat the exact set using **Run This Question Set Again** or a saved `questions.json`. The snapshot embeds images and references. [Vision methodology, limitations and dataset credits](vision/README.md).

To use your own human-verified photos, open **My Photos Folder…** in the Vision screen and follow the [photo setup guide](vision/templates/README.md) and [metadata template](vision/templates/metadata.json). Personal photos and the public benchmark are sampled separately. Previously unpublished photos reduce possible training overlap but do not prove a model has never seen similar material.

## Your data and privacy

Runs are stored under `~/Library/Application Support/LLM Bakeoff/Runs`. Personal photo sources live in `~/Library/Application Support/LLM Bakeoff/My Photos`, outside this repository. Saved vision sets and HTML reports embed image bytes; handoffs contain questions and model responses. Protect these files and any backups or copies you share. If response caching is enabled, eligible responses can also be stored locally. The token is saved in Keychain, not in this repository. Do not commit tokens, personal photos, exports or run data.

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
