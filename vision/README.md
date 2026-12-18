# Vision benchmark

For an independent benchmark with your own images, use **Vision → My Photos Folder…**. See the [private photo guide](templates/README.md) and [starter metadata](templates/metadata.json). The public set and My Photos are sampled separately.

Select **Vision** in New Test, refresh models and select a model marked Vision. The default 20 questions cover all 11 categories with one or two questions each, including one complete presence pair. Choose **Use All 200** for the full benchmark. **Customize** limits the categories and updates the available count. For Presence alone, choose an even number. The app samples within categories and shuffles the presentation order.

The app verifies the bundled image hashes and sends a fresh request for each question. The model receives the image or ordered images, the question and a short instruction. Reference answers stay local. **Comparison** needs a model and runtime that handle two images in a single message. The Vision badge alone cannot confirm this. Deselect Comparison for a single-image model. When the run finishes, **View Report** shows local scores, images, expected answers and responses. **Export Summary PDF…** saves scores and timing without images, questions or responses.

For exact replay, use **Run This Question Set Again** or import the saved run’s `questions.json`. The version 2 snapshot includes the image bytes and hashes in order, prompt and reference. The importer checks the contents against the bundled corpus and rejects incomplete presence pairs. Earlier pilot snapshots remain valid. Import a run snapshot, not a source manifest. The snapshot embeds images, so full runs use substantially more disk space than text runs.

The app detects LM Studio vision models by their advertised type. For Unsloth it also checks the cached task and looks for a multimodal projector in the model snapshot. Cache reuse and pending-response recovery for Unsloth vision runs require a verified model fingerprint that includes one unambiguous projector. Image hashes participate in the response cache key. LM Studio runs can resume with the original model ID and endpoint, with the file identity warning shown in the app.

[Original prompts](pilot.json) · [Original key](answer-key.json) · [Additional prompts](expansion.json) · [Additional key and evidence](expansion-key.json) · [Image files](images/) · [Additional image credits](CREDITS.md)

## What the 200 questions measure

The benchmark uses 207 distinct source images. A few appear in multiple tasks. Comparison adds a second image to each of 15 questions. Presence uses two separate requests per pair.

| Category | Questions | IDs | Task |
| --- | ---: | --- | --- |
| Presence | 20 | v001–008, v025–036 | Ten matched positive and verified negative prompts |
| Recognition | 20 | v037–056 | Select the depicted object from four options |
| Counting | 10 | v009–012, v057–062 | Count instances or repeated views as directed |
| Spatial | 10 | v013–016, v063–068 | Compare position or apparent size |
| OCR | 25 | v017–020, v069–089 | Read signs, brands, numbers, times and labels |
| Charts | 20 | v021–024, v090–105 | Read bars, line series, labels and values |
| Documents | 20 | v106–125 | Locate figures, headings, formulas, lists and tables |
| Interface | 20 | v126–145 | Locate the center of a desktop control in the full screenshot |
| Quality | 20 | v146–165 | Recognize a dominant photographic flaw or its absence |
| Reasoning | 20 | v166–185 | Compute relationships in charts, reason about diagrams and apply counting rules |
| Comparison | 15 | v186–200 | Compare subjects, properties and quantities across two ordered images |

### Original pilot examples

| IDs | Task | How to check the answer |
| --- | --- | --- |
| v001–v008 | Object presence and false positives | Each of four prompts appears with two different photos. The target is present in one and explicitly marked absent in the other. Check both responses together as well as individually. |
| v009–v012 | Counting | Count the annotated instances. The hat collage counts appearances across panels, so the same hat can appear multiple times. |
| v013–v016 | Spatial reasoning | Compare horizontal centers, apparent box area or vertical ordering from the viewer’s perspective. |
| v017–v020 | Reading text in photographs | Read a jersey number, an author’s name, a food stall sign and a calculator key. Ten people agreed on each answer. |
| v021–v024 | Chart reading and arithmetic | Subtract index values, locate a peak year, find a range and read a leading category. |

The prompts were written for these specific images. Human verification applies to the cited source annotations. Bakeoff derived new questions and some answers from them. The sources do not certify the rewritten prompts. Public examples can appear in model training data. Results are specific to these items, and different categories have different chances of a correct guess. Compare models on the same saved set and inspect category scores.

## Evidence and reuse

- **Open Images** — Google’s [validation labels](https://storage.googleapis.com/openimages/v5/validation-annotations-human-imagelabels-boxable.csv) contain explicit human verification. A zero indicates an annotator confirmed absence. Missing labels give no evidence of absence. Counts and relationships use [human-drawn boxes](https://storage.googleapis.com/openimages/v5/validation-annotations-bbox.csv) from extreme clicking, with group, truncation, occlusion, depiction and inside flags clear. The key stores normalized coordinates in left, top, right, bottom order. Google LLC licenses the annotations under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). See [Kuznetsova et al., The Open Images Dataset V4](https://arxiv.org/abs/1811.00982), [V7 documentation](https://storage.googleapis.com/openimages/web/download_v7.html) and [licenses](https://storage.googleapis.com/openimages/web/factsfigures_v7.html#licenses).
- **TextVQA** — Singh et al., [Towards VQA Models That Can Read](https://arxiv.org/abs/1904.08920). The 25 [validation records](https://dl.fbaipublicfiles.com/textvqa/data/TextVQA_0.5.1_val.json) each have ten identical answers. The images come from Open Images train, while the questions come from TextVQA validation. Preserve the split names when reporting overlap. The [Hugging Face card](https://huggingface.co/datasets/facebook/textvqa) lists [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- **ChartQA-H** — Masry et al. describe workers checking other workers’ questions in [Appendix A.1](https://aclanthology.org/2022.findings-acl.177.pdf). The key references zero-based rows of the [human test file at the pinned revision](https://github.com/vis-nlp/ChartQA/blob/044eabfc306abfe9340c5741f0093aefc5973d06/ChartQA%20Dataset/test/test_human.json). Each answer was checked against the plotted values. The [Hugging Face card](https://huggingface.co/datasets/HuggingFaceM4/ChartQA) lists GPL-3.0 and distinguishes human and machine questions. The 30 charts bear the Our World in Data logo and CC BY notice. [Chart reuse terms](https://ourworldindata.org/teaching)

- **DocLayNet** — Pfitzmann et al., [dataset and layout classes](https://huggingface.co/datasets/docling-project/DocLayNet). The [core archive](https://codait-cos-dax.s3.us.cloud-object-storage.appdomain.cloud/dax-doclaynet/1.0.0/DocLayNet_core.zip) supplies test pages and primary human boxes (precedence 0). The key records relevant boxes in pixel x, y, width, height order, with document and page identifiers. [CDLA Permissive 1.0](licenses/CDLA-Permissive-1.0.txt)
- **ScreenSpot-v2** — [OS-Copilot desktop annotations and images](https://huggingface.co/datasets/OS-Copilot/ScreenSpot-v2/tree/5efbb1f1b5463a575f2eb7bc30fe29e49c15f93c). The key uses zero-based rows of `screenspot_desktop_v2.json`. Take the center of the target box in pixels (x + width/2, y + height/2), then compare to the screenshot midlines. The origin is top left. The dataset lists [Apache 2.0](licenses/Apache-2.0.txt). Screenshot contents can include third-party trademarks and software interfaces.
- **VizWiz** — [VQA validation photos](https://vizwiz.org/tasks-and-datasets/vqa/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) and [Chiu et al. quality annotations](https://github.com/chiutaiyin/VizWiz-QualityIssues/tree/master/annotations/quality_annotations) ([repository notice](licenses/VizWiz-QualityIssues.txt)). The selected photos have at least four votes for one quality label and at most two for any competing label. BLR means blur, DRK underexposure, BRT overexposure, ROT rotation, FRM framing, OBS obstruction and NON no flaw. Ratings are subjective. See [Image Quality Assessment](https://vizwiz.org/tasks-and-datasets/image-quality-issues/).

## Evaluation protocol

1. Resolve each image relative to this directory and verify its SHA-256 before use. Give the model only the image content and the item’s text, in a fresh conversation per item. Keep filenames, credits, source metadata and the answer key out of the prompt.
2. Save the exact image bytes, prompt, ID and hashes. Include both hashes in order in the response cache key for comparisons. Keep both halves of a presence pair together when sampling and shuffle presentation order.
3. Accept short answers, including a single digit. Trim surrounding whitespace, collapse internal whitespace and compare case-insensitively. Preserve punctuation such as the slash in a key label. Compare decimal responses numerically with decimal references. Award 30 for a match and 0 otherwise, for up to 6,000 points. Track failed requests separately and keep their points in the denominator.
4. Report category scores, paired successes and false positives out of the sampled pairs (ten in a full run). An unanswered negative is a missing response. Record it separately from a false positive. This is a Bakeoff scoring rule. The original benchmarks have their own metrics.

## Other datasets considered

| Dataset | Potential use | Selection decision |
| --- | --- | --- |
| [Ai2 PixMo-Count](https://huggingface.co/datasets/allenai/pixmo-count) | Counting with explicitly verified validation and test counts | The database is ODC-BY. Photo terms vary. Of 12 validation URLs tried, 11 returned files and only one matched the published SHA-256. Use only matching files with verified rights. The pilot uses local Open Images files. |
| [VQA v2](https://visualqa.org/) | Open-ended recognition and visually similar contrast pairs | Ten human answers per question. Select by agreement and check each COCO photo’s terms. |

## Pilot credits

The first 20 pilot files are [CVDF’s size-limited copies](https://github.com/cvdfoundation/open-images-dataset) of photographs whose individual Flickr pages listed [CC BY 2.0](https://creativecommons.org/licenses/by/2.0/). The last four pilot files are Our World in Data charts from ChartQA. The local files preserve the downloaded bytes. Links in the first column open the samples. Source titles may reveal answers.

| Sample | Source | Credit |
| --- | --- | --- |
| [v001](images/c3c0082f9ab37f4b.jpg) | [Germany Shepherd](https://www.flickr.com/photos/91807507@N03/17163355678) | GPS 56 |
| [v002](images/0b5b9dc7c5f88bff.jpg) | [Coffee-Pot_33377-480x360](https://www.flickr.com/photos/free-stock/5000424336) | Emilian Robert Vicol |
| [v003](images/42498a88ba8df18e.jpg) | [福島の白桃](https://www.flickr.com/photos/93256705@N05/20076638515) | pika1935 |
| [v004](images/53397678dd980397.jpg) | [63/365](https://www.flickr.com/photos/stuartwebster/5484862949) | Stuart Webster |
| [v005](images/03a860a903b04a3b.jpg) | [Red Fox](https://www.flickr.com/photos/wildreturn/15674437813) | Andy Reago & Chrissy McClarren |
| [v006](images/5314058b185908c6.jpg) | [neon fork](https://www.flickr.com/photos/qxphoto/4561704000) | paul quinn |
| [v007](images/c2c19be58ed7280b.jpg) | [two-oh-eight/three-sixty-five](https://www.flickr.com/photos/wolfsavard/5391427542) | Laura LaRose |
| [v008](images/6e5d0aa967cd01b9.jpg) | [Amitiés Franco-Américaines](https://www.flickr.com/photos/globalx/203268672) | Global X |
| [v009](images/b63ab07c3423d7f9.jpg) | [christina aguilera fragrance](https://www.flickr.com/photos/sxyaya/14509690232) | YayA Lee |
| [v010](images/890eb20e6fa1825c.jpg) | [Segways On Tour](https://www.flickr.com/photos/hansthijs/1848240267) | Piano Piano! |
| [v011](images/57737956bab3e499.jpg) | [sea st@rs](https://www.flickr.com/photos/92429365@N05/14170964806) | andreweb77 |
| [v012](images/17fee497301f61c2.jpg) | [Funky Weaved-in Crochet Hat](https://www.flickr.com/photos/46858275@N07/4327477983) | singlestitches |
| [v013](images/a831720572dcb49f.jpg) | [Post surf lunch :)](https://www.flickr.com/photos/maxkiesler/7817862428) | Max Kiesler |
| [v014](images/76dc2394748a20de.jpg) | [Tibetan Terrier flying through a hoop](https://www.flickr.com/photos/ian_wilson_49/8562928523) | Ian McFegan |
| [v015](images/87f38458a5b231d0.jpg) | [121108-N-KF309-094](https://www.flickr.com/photos/carat-clwp/8169493109) | Cooperation Afloat Readiness and Training (CARAT) Commander, Logistics Group Western Pacific |
| [v016](images/c5d2a96b6e845a4b.jpg) | [E](https://www.flickr.com/photos/fifikins/4239411590) | Fiona Henderson |
| [v017](images/94ad4aad01e27a32.jpg) | [_MG_3403](https://www.flickr.com/photos/bootbearwdc/17925009343) | David |
| [v018](images/c8616652f54577f4.jpg) | [IMG_8553paismujeres](https://www.flickr.com/photos/mejiaperalta/5108161570) | Jorge Mejía peralta |
| [v019](images/de1abfcce50ab798.jpg) | [IFSA](https://www.flickr.com/photos/babywalrus/628522250) | Fatboo |
| [v020](images/3e3d48572cd5d62f.jpg) | [Red post-it label, calculator and ballpen](https://www.flickr.com/photos/42931449@N07/6812497415) | photosteve101 |
| [v021](images/41699051005347.png) | [World commodity price index, 1934](https://raw.githubusercontent.com/vis-nlp/ChartQA/044eabfc306abfe9340c5741f0093aefc5973d06/ChartQA%20Dataset/test/png/41699051005347.png) | Our World in Data, Jacks (2016) |
| [v022](images/08524901006324.png) | [Unsheltered homelessness in England](https://raw.githubusercontent.com/vis-nlp/ChartQA/044eabfc306abfe9340c5741f0093aefc5973d06/ChartQA%20Dataset/test/png/08524901006324.png) | Our World in Data, UK National Statistics (2018) |
| [v023](images/87105639008514.png) | [Human Development Index, 1993](https://raw.githubusercontent.com/vis-nlp/ChartQA/044eabfc306abfe9340c5741f0093aefc5973d06/ChartQA%20Dataset/test/png/87105639008514.png) | Our World in Data, UNDP (2018) |
| [v024](images/94253381006515.png) | [Primary plastic production by polymer type, 2015](https://raw.githubusercontent.com/vis-nlp/ChartQA/044eabfc306abfe9340c5741f0093aefc5973d06/ChartQA%20Dataset/test/png/94253381006515.png) | Our World in Data, Geyer et al. (2017) |
