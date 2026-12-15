#!/bin/bash
# 01 Quick start: estimate 133-keypoint whole-body poses in a video file on the board and watch via RTSP.
# Straight-line three-stage serial pipeline (v2), served as an RTSP stream by the board:
#   video file (looped) -> hardware decoder (NV12 GBM)
#     -> pandorartmwpreproc (Adreno EGL/GLES zero-copy NV12, CPU NEON fallback)
#     -> pandorartmwinfer (RTMDet + RTMW NPU)
#     -> pandorartmwpost (stateless SimCC decode + ROI/Pose/PandoraDrawing meta)
#     -> pandoraoverlay -> hardware encoder -> RTSP
#   Note: feed hardware-decoded NV12 directly into pandorartmwpreproc; do not insert videoconvert to RGB.
#   usage:  gstreamer/examples/01_quick_start.sh [INPUT.mp4=samples/videos/duo_workout.mp4]
#           without INPUT, uses the bundled samples/videos/duo_workout.mp4
#   watch:  open rtsp://<board-ip>:8554/pose in VLC (Media > Open Network Stream) or with
#           ffplay -rtsp_transport tcp rtsp://<board-ip>:8554/pose; open in one player at a time. Ctrl-C stops.
#   env:    MODEL (default: models/rtmw_s), DETECTOR (default: models/rtmdet_nano_person),
#           PRECISION (default: w8a16), BACKEND (default: auto), INTERVAL (default: 0),
#           DEVICE_ID (default: 0), SCORE_THRESHOLD (default: 0.5), MAX_DETECTIONS (default: 32),
#           OVERLAY (default: pandoraoverlay), DRAW_BOXES (default: false), PORT (default: 8554)
set -eu
. "$(dirname "$0")/_common.sh"
IN=${1:-$DEFAULT_VIDEO}; PORT=${PORT:-8554}
require_input_video "$IN"
loop_source "$IN"
PIPELINE="$SRC ! $H264_DEC ! $HW_CAPS \
  ! queue ! pandorartmwpreproc backend=$BACKEND interval=$INTERVAL \
  ! queue ! pandorartmwinfer model=$MODEL detector=$DETECTOR precision=$PRECISION device-id=$DEVICE_ID \
  ! queue ! pandorartmwpost score-threshold=$SCORE_THRESHOLD max-detections=$MAX_DETECTIONS \
  ! $OVERLAY draw-boxes=$DRAW_BOXES \
  ! $H264_ENC $(h264_enc_opts 4000000) ! h264parse ! rtph264pay name=pay0 pt=96 config-interval=1"

PREFLIGHT_LOG=$(mktemp)
if ! gst-launch-1.0 -q videotestsrc num-buffers=1 ! video/x-raw,format=NV12,width=640,height=480 \
    ! queue ! pandorartmwpreproc backend="$BACKEND" interval="$INTERVAL" \
    ! queue ! pandorartmwinfer model="$MODEL" detector="$DETECTOR" precision="$PRECISION" device-id="$DEVICE_ID" \
    ! queue ! pandorartmwpost score-threshold="$SCORE_THRESHOLD" max-detections="$MAX_DETECTIONS" \
    ! fakesink > "$PREFLIGHT_LOG" 2>&1; then
  echo "Model preflight failed (MODEL=$MODEL DETECTOR=$DETECTOR PRECISION=$PRECISION DEVICE_ID=$DEVICE_ID):" >&2
  show_errors "$PREFLIGHT_LOG"
  grep -qE "ERROR|error:|refused|not licensed" "$PREFLIGHT_LOG" || cat "$PREFLIGHT_LOG" >&2
  rm -f "$PREFLIGHT_LOG"
  exit 1
fi
rm -f "$PREFLIGHT_LOG"
echo "Serving rtsp://$(board_ip):$PORT/pose (on the board itself: rtsp://127.0.0.1:$PORT/pose); Ctrl-C stops"
gst-rtsp-server -a 0.0.0.0 -p "$PORT" -m /pose "( $PIPELINE )"
