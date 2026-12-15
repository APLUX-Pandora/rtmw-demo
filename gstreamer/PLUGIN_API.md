# GStreamer plugin API

`gstreamer/plugins/libgstpandorartmw.so` · elements `pandorartmwpreproc`, `pandorartmwinfer`, `pandorartmwpost` · Three-stage pipelined two-stage person detection (RTMDet) and 133-keypoint whole-body pose estimation (RTMW (Cocktail14 WholeBody)) across 1–32 video streams on Qualcomm NPU.

Back to the [GStreamer guide](README.md).

## Load the element

```bash
source gstreamer/setup_env.sh
gst-inspect-1.0 pandorartmwpreproc
gst-inspect-1.0 pandorartmwinfer
gst-inspect-1.0 pandorartmwpost
gst-inspect-1.0 pandoraoverlay
```

`pandorartmwinfer` loads the pose model and optional companion person detector during the `NULL -> READY` state transition. Without a valid device license (`sudo lms check`), the state change fails and posts an authorization error on the GStreamer bus.

## Pads and caps

| Element | Pad | Direction | Caps |
| --- | --- | --- | --- |
| `pandorartmwpreproc` | `sink_%u` (Request) / `src` (Always) | sink / src | `video/x-raw(memory:GBM), format=NV12`; `video/x-raw, format={NV12, RGB, BGR}` → `application/x-pandora-rtmw-batch` |
| `pandorartmwinfer` | `sink` (Always) / `src` (Always) | sink / src | `application/x-pandora-rtmw-batch` → `application/x-pandora-rtmw-infer` |
| `pandorartmwpost` | `sink` (Always) / `src_%u` (Request) | sink / src | `application/x-pandora-rtmw-infer` → same video caps as paired `preproc.sink_%u` |

Requesting `preproc.sink_N` and `post.src_N` pairs stream `N` (`N` need not be contiguous; 1 to 32 streams per chain; requesting beyond `max-batch` is refused). `pandorartmwpreproc` queries `pandorartmwinfer` downstream caps to auto-negotiate the detector input dimensions, data type, quantization, and normalization—no algorithm parameters are configured on `pandorartmwpreproc`.

`pandorartmwpreproc` defaults to unified **EGL 1.5 + GLES 3.2 Compute Shader** zero-copy DMA-BUF preprocessing for hardware-decoded `video/x-raw(memory:GBM), format=NV12` frames, using `GL_EXT_buffer_storage` persistent output mapping and isolated runtime `dlopen` loading (without OpenCL or global library preloading). For system-memory `NV12`, `RGB`, `BGR`, or when Adreno EGL is unavailable, it automatically falls back to `pandora-vision` fused CPU NEON. **Do not** insert `videoconvert ! video/x-raw,format=RGB` before `pandorartmwpreproc`.

```text
pandorartmwpreproc name=pre backend=auto ! queue ! pandorartmwinfer name=inf model=models/rtmw_s detector=models/rtmdet_nano_person precision=w8a16 ! queue ! pandorartmwpost name=post
  stream0 ! queue ! pre.sink_0   post.src_0 ! queue ! pandoraoverlay draw-boxes=false ! sink0
  stream1 ! queue ! pre.sink_1   post.src_1 ! queue ! pandoraoverlay draw-boxes=false ! sink1
```

## Choose the model and precision

- `model` points to a downloaded RTMW (Cocktail14 WholeBody) folder (for example `models/rtmw_s`).
- `detector` points to a downloaded companion RTMDet person detector folder (for example `models/rtmdet_nano_person`). Omit or leave empty to run pose-only inference on upstream `GstVideoRegionOfInterestMeta` person boxes.
- `precision` selects the pose model precision (`w8a16`, `w8a8`, `fp16`, or empty to use `default_precision`). `detector-precision` overrides the detector precision (empty follows `precision`). Each folder's `model.json` resolves the `.bin.aidem` file for the current device SoC.
- Missing folders, missing `.bin.aidem` files, invalid `device-id`, or unsupported SoC/precision combinations fail during `NULL -> READY` with a descriptive bus error.
- To switch models, precision, or `device-id`, change properties while `pandorartmwinfer` is in `NULL` state.

## Choose the streams

Connect only the streams you want to analyze to `pandorartmwpreproc.sink_%u` and `pandorartmwpost.src_%u`; unanalyzed streams bypass the chain directly into downstream elements such as `qtivcomposer`. To run a second model or different thresholds on another group of streams, add a second `preproc -> infer -> post` chain.

## Properties

### `pandorartmwpreproc`

| Property | Type | Default | Range | Applies | Meaning |
| --- | --- | --- | --- | --- | --- |
| `backend` | `string` | `"auto"` | `"auto"`, `"egl"`, `"cpu"` | at start | Preprocessing backend (`auto`: EGL/GLES compute on DMA-BUF NV12 with CPU NEON fallback) |
| `batch-timeout-ms` | `uint` | `40` | `1..1000` | at start | Maximum wait in milliseconds to gather frames from multiple streams into one batch |
| `max-batch` | `uint` | `32` | `1..32` | at start | Maximum streams / frames per batch |
| `interval` | `uint` | `0` | `0..1000` | live | Skip N frames per stream between NPU runs (`0` = infer every frame; skipped frames reuse last poses) |
| `batches` | `uint64` | `0` | `>= 0` | read-only | Total batches pushed downstream |
| `egl-active` | `boolean` | `false` | `true` / `false` | read-only | Whether EGL/GLES compute preprocessing is active |

### `pandorartmwinfer`

| Property | Type | Default | Range | Applies | Meaning |
| --- | --- | --- | --- | --- | --- |
| `model` | `string` | `NULL` (required) | directory path | at start | Path to the RTMW (Cocktail14 WholeBody) model folder |
| `detector` | `string` | `NULL` (optional) | directory path or empty | at start | Path to companion RTMDet person detector folder (empty = consume upstream `GstVideoRegionOfInterestMeta`) |
| `precision` | `string` | `"w8a16"` | `"w8a8"`, `"w8a16"`, `"fp16"`, or `""` | at start | Pose model precision (empty = `default_precision`) |
| `detector-precision` | `string` | `""` | `"w8a8"`, `"w8a16"`, `"fp16"`, or `""` | at start | Detector precision (empty = follow `precision`) |
| `performance-mode` | `string` | `"burst"` | `"burst"`, `"sustained-high"`, `"high"`, `"balanced"`, `"power-saver"` | at start | QNN HTP power profile |
| `priority` | `string` | `"normal"` | `"low"`, `"normal"`, `"normal-high"`, `"high"` | at start | QNN context priority |
| `device-id` | `uint` | `0` | `>= 0` | at start | NPU device index (`0` on single-NPU SoCs; `0` or `1` on dual-NPU SoCs); invalid IDs fail at start |
| `batches` | `uint64` | `0` | `>= 0` | read-only | Total batches executed on NPU |
| `last-inference-ms` | `double` | `0.0` | `>= 0.0` | read-only | NPU execution time (detector + pose, ms) of the last batch |

### `pandorartmwpost`

| Property | Type | Default | Range | Applies | Meaning |
| --- | --- | --- | --- | --- | --- |
| `score-threshold` | `float` | `0.5` | `(0, 1]` (`1e-6..1.0`) | live | Minimum person detection confidence |
| `iou-threshold` | `float` | `0.5` | `[0.0, 1.0]` | live | NMS IoU threshold for person detection |
| `max-detections` | `uint` | `32` | `1..300` | live | Maximum persons per frame sent to RTMW (highest confidence first) |
| `attach-meta` | `boolean` | `true` | `true` / `false` | live | Attach `ObjectDetection`, `PoseEstimation`, and `PandoraDrawing` metas onto output frames |
| `post-messages` | `boolean` | `true` | `true` / `false` | live | Post `pandora-poses` element messages on the GStreamer bus |
| `frames` | `uint64` | `0` | `>= 0` | read-only | Total frames pushed downstream |

"at start" properties take effect on `NULL -> READY`; "live" properties take effect immediately while `PLAYING` with thread-safe synchronization; "read-only" properties report live counters and status.

## Set properties

Pipeline description:

```text
pandorartmwpreproc backend=auto interval=0 ! queue \
  ! pandorartmwinfer model=models/rtmw_s detector=models/rtmdet_nano_person precision=w8a16 device-id=0 ! queue \
  ! pandorartmwpost score-threshold=0.5 max-detections=32
```

C (`g_object_set`):

```c
g_object_set(preproc, "interval", 1u, NULL);
g_object_set(post, "score-threshold", 0.6f, "max-detections", 16u, NULL);
```

Python (`set_property`):

```python
preproc.set_property("interval", 1)
post.set_property("score-threshold", 0.6)
post.set_property("max-detections", 16)
```

## Keypoints

Keypoints are defined by the pose model folder's `model.json` (`keypoint_names`, where list index is the keypoint id). There is no `class-id` property; the companion detector outputs single-class `person` regions.

List the keypoints of a downloaded pose model:

```bash
python3 -c "import json; print('\n'.join(f'{i}: {n}' for i, n in enumerate(json.load(open('models/rtmw_s/model.json'))['keypoint_names'])))"
```

Keypoint scores are raw SimCC peak values rather than probabilities and may be `<= 0` or `> 1`. `pandorartmwpost` never truncates or masks keypoints; downstream consumers and `pandoraoverlay` filter with `keypoint-threshold`.

## Outputs

### Buffer metadata (`attach-meta=true`)

Each output buffer from `pandorartmwpost.src_%u` carries one `GstVideoRegionOfInterestMeta` per detected person (original frame pixels, `id = 0..N-1`), with three attached `GstStructure` parameters:

1. **`ObjectDetection`**: `label` (`"person"`), `confidence` (`double`, percentage `0..100`), `class-id` (`int`, `0`), `color` (`uint`, `0x00E676FF`).
2. **`PoseEstimation`** (read by `examples/04_read_results`):
   - `num-keypoints` (`uint`, `133`)
   - `det-score` (`double`, person confidence in `(0, 1]`)
   - `keypoints` (`GBytes`, `float32[2 * num_keypoints]`, `(x, y)` in frame pixels)
   - `scores` (`GBytes`, `float32[num_keypoints]`, raw SimCC peak scores)
3. **`PandoraDrawing`** (version `1`, read by `pandoraoverlay` >= 1.3.0): carries `version`, `frame-width`, `frame-height`, `points`, `scores`, `lines`, `line-colors`, `line-widths`, `point-colors`, and `point-sizes` for the 133-keypoint whole-body skeleton.

### Bus messages (`post-messages=true`)

For each frame pushed by `pandorartmwpost`, it posts an element message named `pandora-poses` containing:
- `stream` (`uint`): pad index `N`
- `pts` (`uint64`): buffer PTS
- `count` (`uint`): number of detected persons
- `max-detections` (`uint`): active `max-detections` limit
- `det-ms` (`double`): NPU person-detection batch time in milliseconds
- `pose-ms` (`double`): NPU pose-estimation batch time in milliseconds

## How it works

- **Three-stage pipelined serial execution**: `pandorartmwpreproc` (EGL/GLES compute or CPU NEON batching with `GstBufferPool`) → `queue` → `pandorartmwinfer` (batched RTMDet NPU + affine crop + batched RTMW NPU writing raw SimCC tensors to a `GstBufferPool`) → `queue` → `pandorartmwpost` (stateless SimCC decode, metadata attachment, and per-stream demux).
- **100% frame-to-pose synchronization**: original frame buffers travel straight through the three stages with zero `tee`/`metamux` branches and zero frame-box drift.
- **Live stream throttling**: place `queue max-size-buffers=1 leaky=downstream` before `preproc` for real-time RTSP/camera feeds, and adjust `interval` live to trade NPU load for high stream counts.

## pandoraoverlay

`gstreamer/plugins/libgstpandoraoverlay.so` · element `pandoraoverlay` (from `pandora-gstreamer` 1.3.0) draws bounding boxes from `ObjectDetection` and skeletons (lines and points) from `PandoraDrawing` in-place on NV12 frames (`memory:GBM` or system memory).

| Property | Type | Default | Range | Meaning |
| --- | --- | --- | --- | --- |
| `draw-boxes` | `boolean` | `true` | `true` / `false` | Draw person bounding boxes (pose examples set `draw-boxes=false`) |
| `draw-lines` | `boolean` | `true` | `true` / `false` | Draw skeleton limbs from `PandoraDrawing` |
| `draw-points` | `boolean` | `true` | `true` / `false` | Draw keypoints from `PandoraDrawing` |
| `keypoint-threshold` | `float` | `0.3` | `0.0..100.0` | Minimum raw keypoint score to draw (scores `<= 0` are never drawn) |
| `line-thickness` | `uint` | `2` | `1..32` | Width of a 100% line in pixels |
| `point-radius` | `uint` | `3` | `1..32` | Radius of a 100% point in pixels |
| `thickness` | `uint` | `4` | `1..32` | Bounding box line width in pixels |
| `color` | `uint` | `0x00FF00FF` | `uint32` | Fallback `0xRRGGBBAA` color |

Place `pandoraoverlay` **before** scaling, cropping, or composition (`qtivcomposer`): if a frame's aspect ratio changes after `pandorartmwpost`, `pandoraoverlay` skips drawing points and lines.

## Errors and limits

| Situation | What happens |
| --- | --- |
| No valid device license | `pandorartmwinfer` fails `NULL -> READY` and posts an authorization error on the bus |
| Invalid `device-id` (NPU core not present on this SoC) | `pandorartmwinfer` fails `NULL -> READY` and posts a runtime error on the bus |
| Missing `model` or `detector` folder or missing `.bin.aidem` | `pandorartmwinfer` fails `NULL -> READY` and posts a descriptive error on the bus |
| Requesting more than `max-batch` (up to 32) `sink_%u` pads | Pad request is refused (`NULL`) |
| Out-of-range property value (e.g., `score-threshold=0`) | Rejected by GObject property validation |

Shared hardware codec and board pipeline notes live in [basics/README.md](basics/README.md).
