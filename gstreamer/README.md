# GStreamer

Run real-time 133-keypoint whole-body pose estimation (body, feet, face and both hands) in hardware video pipelines on Qualcomm NPUs. `pandorartmwpreproc`, `pandorartmwinfer`, and `pandorartmwpost` form a three-stage pipelined GStreamer chain: put them straight after the board's hardware decoder, and they detect people and estimate 133-keypoint skeletons with frame-accurate synchronization. `pandoraoverlay` draws the skeletons in-place on NV12 frames.

![Whole-body pose skeleton drawn by pandoraoverlay](assets/quick_start.jpg)

## Quick start

Decode a video file, detect people and estimate 133-keypoint whole-body poses, draw skeletons, encode the result and serve it as an RTSP stream from the board. Then watch it on your computer.

```text
video file ─► hardware decoder ─► pandorartmwpreproc ─► pandorartmwinfer ─► pandorartmwpost ─► pandoraoverlay ─► hardware encoder ─► RTSP stream
              NV12 (GBM)          EGL/CPU batch         RTMDet + RTMW NPU   SimCC & meta       draw skeletons
```

On the board, from the Demo root, after [Install](../README.md#1-install) and [Get the model](../README.md#2-get-the-model):

```bash
source gstreamer/setup_env.sh          # makes the elements loadable
gstreamer/examples/01_quick_start.sh   # serves the result as an RTSP stream
```

It prints the stream's address:

```text
Serving rtsp://<board-ip>:8554/pose (on the board itself: rtsp://127.0.0.1:8554/pose); Ctrl-C stops
```

On your computer, open that address in VLC (**Media › Open Network Stream**) or with ffplay:

```bash
ffplay -rtsp_transport tcp rtsp://<board-ip>:8554/pose
```

You should see the bundled `samples/videos/duo_workout.mp4` video playing in a loop with 133-keypoint whole-body skeletons drawn on both people. Open the stream in one player at a time. Pass your own H.264 MP4 file as the first argument (`gstreamer/examples/01_quick_start.sh /path/to/video.mp4`). Press `Ctrl-C` on the board to stop it.

### The pipeline

This is the pipeline in `01_quick_start.sh`. `gst-rtsp-server` runs it when a player connects:

```text
multifilesrc ! h264parse ! identity sync=true                      # read looped H.264 stream at native frame rate
  ! qtic2vdec ! video/x-raw(memory:GBM),format=NV12                # hardware decode to NV12 (do not convert to RGB)
  ! queue ! pandorartmwpreproc backend=auto interval=0             # Adreno EGL/GLES zero-copy NV12 batching (CPU fallback)
  ! queue ! pandorartmwinfer model=models/rtmw_s                   # RTMDet person detection + RTMW pose on Qualcomm NPU
      detector=models/rtmdet_nano_person precision=w8a16
  ! queue ! pandorartmwpost score-threshold=0.5 max-detections=32  # stateless SimCC decode + ROI/Pose/PandoraDrawing meta
  ! pandoraoverlay draw-boxes=false                                # draw 133-keypoint skeletons in-place on NV12
  ! qtic2venc ! h264parse ! rtph264pay name=pay0                   # hardware encode and serve over RTSP
```

To add whole-body pose estimation to a pipeline of your own, insert `queue ! pandorartmwpreproc ! queue ! pandorartmwinfer model=models/rtmw_s detector=models/rtmdet_nano_person precision=w8a16 ! queue ! pandorartmwpost` right after the hardware decoder, and `pandoraoverlay draw-boxes=false` after it.

### Change the settings

| Property | Element | Default | Meaning |
| --- | --- | --- | --- |
| `backend` | `pandorartmwpreproc` | `"auto"` | `auto` (Adreno EGL/GLES on GBM NV12 with CPU NEON fallback), `egl`, or `cpu` |
| `interval` | `pandorartmwpreproc` | `0` | Skip N frames between NPU runs (`0` = every frame; live) |
| `model` / `detector` | `pandorartmwinfer` | — | Pose model and companion person detector folders |
| `device-id` | `pandorartmwinfer` | `0` | NPU device index (`0` on single-NPU SoCs; `0` or `1` on dual-NPU SoCs) |
| `score-threshold` | `pandorartmwpost` | `0.5` | Minimum person confidence in `(0, 1]` (live) |
| `max-detections` | `pandorartmwpost` | `32` | Maximum people per frame in `1..300` (live; see [Keypoints](PLUGIN_API.md#keypoints)) |

All examples accept `MODEL`, `DETECTOR`, `PRECISION`, `BACKEND`, `INTERVAL`, `DEVICE_ID`, `SCORE_THRESHOLD`, and `MAX_DETECTIONS` as environment variables. `interval`, `score-threshold`, `iou-threshold`, and `max-detections` can also be changed while the pipeline is running. See [PLUGIN_API.md](PLUGIN_API.md) for every property, keypoint list command, and metadata layout.

## GStreamer basics

New to GStreamer or to the board's video elements? Start with the [GStreamer basics](basics/README.md): ten short steps without AI, each runnable in a minute. They cover hardware decoding and encoding, serving, pulling and pushing RTSP streams, combining streams into one view, snapshots, and running a pipeline from a C program. They are the same in every Pandora GStreamer Demo, and the examples below build on them.

## Examples

Advanced uses. Run them on the board from the Demo root, after `source gstreamer/setup_env.sh`.

| Example | What it does |
| --- | --- |
| [02 Many streams](#02-many-streams) | Decodes N videos (1–32), batches analyzed streams through one three-element chain, composes one grid and serves RTSP (`demo/gstreamer/` Web Demo runs the same architecture) |
| [03 Live RTSP streams](#03-live-rtsp-streams) | Pulls 1–4 live RTSP streams with leaky input queues, runs pose estimation and pushes a 2×2 view to an RTSP server |
| [04 Read the results](#04-read-the-results) | Reads `ObjectDetection` and 133-keypoint `PoseEstimation` buffer metadata in Python or C |
| [05 Input formats](#05-input-formats) | Compares `GBM NV12 EGL`, `GBM NV12 CPU`, and system-memory `RGB` preprocessing paths on the same video |
| [06 External detector](#06-external-detector) | Feeds external person boxes (`GstVideoRegionOfInterestMeta`, e.g. from YOLOv5s) into pose-only `pandorartmwpreproc -> pandorartmwinfer -> pandorartmwpost` |

### 02 Many streams

```bash
gstreamer/examples/02_many_streams.sh 4
DETECT="0 2" INTERVAL=1 gstreamer/examples/02_many_streams.sh 4
```

Open `rtsp://<board-ip>:8554/overview` in VLC or ffplay. The terminal prints CPU and memory usage every 5 seconds. Unanalyzed streams bypass the three-element chain directly into the composer.

### 03 Live RTSP streams

To try it on one board, start an RTSP source and a recording server in two other terminals:

```bash
gstreamer/basics/05_rtsp_serve.sh samples/videos/duo_workout.mp4
gstreamer/basics/05_rtsp_serve.sh --record
```

Then run:

```bash
gstreamer/examples/03_pose_rtsp.sh
```

Each camera branch uses `queue max-size-buffers=1 leaky=downstream` before `pandorartmwpreproc` to keep live latency bounded with 100% frame-to-pose synchronization.

### 04 Read the results

Python (use `/usr/bin/python3` for `python3-gi`):

```bash
/usr/bin/python3 gstreamer/examples/04_read_results/read_results.py
```

C:

```bash
gstreamer/examples/04_read_results/build.sh
gstreamer/examples/04_read_results/read_results
```

You should see per-person boxes, confidence, and 133-keypoint nose coordinates printed every 30 frames:

```text
frame 30: 2 persons
  person[0] 91% box=(372,138 175x486) kpts=130/133 nose=(463.2,202.4 s=0.91)
  person[1] 89% box=(752,175 204x474) kpts=128/133 nose=(844.5,241.8 s=0.88)
end of stream after 276 frames
```

Put your own application logic inside the `on_frame` pad probe callback.

### 05 Input formats

Compare Adreno EGL/GLES NV12 zero-copy (`egl`), CPU NEON NV12 fallback (`cpu`), and system-memory `RGB` (`rgb`) on the same video:

```bash
gstreamer/examples/05_input_formats.sh             # runs all three (FORMAT=all)
FORMAT=egl gstreamer/examples/05_input_formats.sh  # recommended hardware NV12 path
```

Feed hardware-decoded `NV12` directly into `pandorartmwpreproc`; avoid inserting `videoconvert ! video/x-raw,format=RGB` after a hardware decoder.

### 06 External detector

Run pose-only inference without loading RTMDet by supplying upstream `GstVideoRegionOfInterestMeta` boxes:

```bash
gstreamer/examples/06_with_yolov5.sh
```

## Requirements

Linux aarch64 with GStreamer 1.20+ (`gstreamer1.0-tools`, `gstreamer1.0-plugins-base`, `gstreamer1.0-plugins-good`, `python3-gi`). You also need a device license: without a valid one (`sudo lms check`), `pandorartmwinfer` refuses to start and reports the authorization error. [basics/profile.sh](basics/profile.sh) auto-detects the available hardware decoder, encoder and composer (`qtic2vdec`/`qtic2venc`/`qtivcomposer` vs `v4l2h264dec`/`v4l2h264enc`/`compositor`).

## Documentation

- [PLUGIN_API.md](PLUGIN_API.md): pads, properties, keypoints, outputs, errors and limits
- [basics/README.md](basics/README.md): the GStreamer basics, with links to the official GStreamer and Qualcomm documentation and notes from our boards
- `plugins/`: `libgstpandorartmw.so` (`pandorartmwpreproc`, `pandorartmwinfer`, `pandorartmwpost`) and `libgstpandoraoverlay.so` (`pandoraoverlay`); `setup_env.sh` makes them loadable with the Pandora Runtime installed in the Demo's environment
