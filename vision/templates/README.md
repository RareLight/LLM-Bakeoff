# My Photos

Use your own photographs as a separate Vision benchmark. The sample about lemons is fictional. Replace it with facts about your final exported image before marking it verified.

## Add your first photo

1. In **New Test → Vision**, click **My Photos Folder…**. This opens My Photos in the selected app data folder. The examples use the default location. If you changed **Settings → App data**, substitute that folder in both commands. The app creates an `images` folder, this guide and `metadata.json` if missing. It preserves existing files.
2. Export a copy of a photo as a single JPEG or PNG. Use a neutral filename such as `001.jpg` and place it directly in `images`. Bake in the correct orientation. Remove location, EXIF, captions, watermarks and other unintended clues before verifying. Review the actual exported file. Keep your original elsewhere.
3. In Terminal run the following command. Change the filename if needed. Copy just the first 64 characters of the output, the lowercase SHA-256 hash, into `sha256`.

   ```sh
   shasum -a 256 "$HOME/Library/Application Support/LLM Bakeoff/My Photos/images/001.jpg"
   ```

   For a batch, list the hashes and names of all exported files with this command.

   ```sh
   shasum -a 256 "$HOME/Library/Application Support/LLM Bakeoff/My Photos/images/"*
   ```

4. Open the local `metadata.json` in a plain-text editor. Keep the `format` value. Replace the example item using the field guide below. Use straight double quotes and no trailing comma. To add questions, duplicate the whole object inside `items`, separating objects with commas. Each item is one scored question. Multiple items may reference the same photograph.
5. Check the answer and every fact against the exported image, record the review and set `human_verified` to `true`. Save the file. Keep drafts outside the active file. One incomplete entry prevents loading the collection.
6. Choose **Use My Photos** in Vision. After changing a previously loaded collection, quit and reopen LLM Bakeoff. The app checks the files and opens your categories with up to 20 questions selected. Use **Customize…** for a subset or **Use All** for the full set. **Use Public Benchmark** returns to the original 200.
7. Confirm the runtime address in Settings, refresh models, choose a vision model and start. Use **View Report** to inspect the expected answer and response. For a fair comparison, choose **Run → Run This Question Set Again** or import the saved run’s `questions.json` via **Use Saved Question Set…**. The authoring file `metadata.json` belongs in My Photos and cannot be imported as a saved run.

## Field guide

| Field | What to supply |
| --- | --- |
| `id` | Unique, stable question ID starting with `photo-`, followed by lowercase letters, digits, underscores or hyphens. Use a new ID when revising an item. |
| `image`, `sha256` | Filename only and the exact file hash. No directories, URLs or symbolic links. Recompute after any export or edit and verify the answer again. |
| `category_slug` | One of `recognition`, `counting`, `spatial`, `ocr`, `charts`, `documents`, `interface`, `quality`, `reasoning`, `presence`, `comparison`. |
| `text` | A question answerable from the pixels. Specify the exact response format, viewpoint, unit or counting boundary as needed. Only this text, the image(s) and a formatting instruction reach the model. |
| `answer` | One short string, including quotes around numbers. Use `"3"`, `"left"` or `"blue"`. Do not use a list of alternatives. |
| `evidence.human_verified` | Required boolean. Set to `true` only after a person has checked the final image, question and answer. This is your attestation. The app cannot verify visual truth. |
| `evidence.facts` | Required nonempty array of visible observations. State what establishes the answer and resolve distractors. Keep inferences separate from observations. |
| Other evidence fields | Optional. Use initials or a reviewer alias, review date as YYYY-MM-DD, grading rationale, source, sharing history and a scene ID. Add structured details such as transcriptions or bounding boxes here if useful. These notes stay in the source file and do not change grading. |

Each answer earns **30 or 0 points**. The scorer ignores case and whitespace differences and compares decimal answers numerically to decimal references. Punctuation and units matter. For example, `3 lemons` will miss a reference of `3`. Avoid open-ended captions, ambiguous colors and synonyms unless the prompt gives a closed set of answer choices.

## Two ways to use two photos

**Presence** tests whether a model invents an object. Create two items, each with its own ID, image, hash and verified evidence. Give both items the same top-level `"pair": "mug-01"`, `"category_slug": "presence"` and identical question, such as “Is a mug visible on the desk? Reply only yes or no.” Use `"answer": "yes"` for one and `"answer": "no"` for the other. Inspect the entire negative photo for reflections, partial objects and incidental examples. The app samples both questions together and sends them separately. Use an even question count for Presence alone.

**Comparison** sends two different photos in one request. Use a single item with `"category_slug": "comparison"`. Alongside `image` and `sha256`, add `"second_image": "002.jpg"` and `"second_sha256"` with its hash. Do not add `pair`. An example prompt is “Which image shows more whole lemons inside the bowl? Reply only first or second.” Record both counts in the facts and use one answer, such as `"first"`. Ensure the runtime supports two images.

## Keep the evaluation private and repeatable

- Use previously unpublished photos and record any prior sharing. This reduces training overlap without proving what a model has seen. Keep near-duplicates and shots of the same scene together. Reserve fresh scenes for a final evaluation after prompt tuning.
- Prefer similar positive and negative scenes. Vary object counts, response positions, lighting and camera angles. For difficult items, have another person answer without seeing your key. Resolve disagreements before testing.
- The app sends the original image bytes to the configured runtime. Use a trusted local endpoint. Saved snapshots include photos, prompts and answers. Older HTML reports embed photos. Summary PDFs omit them. Keep these files private, including backups. Leave response caching off if you do not want additional cached model answers.
- Keep previous images and item definitions in place for replay. The app checks saved sets against the current collection on relaunch. Archive the complete My Photos folder before changing or removing items. Restore the matching version if an older run fails validation. Keep private files outside the project’s bundled `vision` folder.
