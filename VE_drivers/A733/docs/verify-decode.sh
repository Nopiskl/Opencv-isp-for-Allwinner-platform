#!/bin/sh
set -eu
export LC_ALL=C
pm=/sys/bus/platform/devices/1c0e000.ve/power
await_idle() {
    for idle_poll in $(seq 1 100); do
        [ "$(cat "$pm/runtime_status")" = suspended ] && return 0
        sleep 0.02
    done
    echo 'VE did not return to runtime suspend' >&2
    return 1
}
run_decode() {
    input=$1 output=$2 log=$3
    ./ffmpeg-request -nostdin -hide_banner -loglevel verbose -xerror -threads 1 \
        -hwaccel v4l2request -hwaccel_output_format drm_prime -i "$input" \
        -vf hwdownload,format=nv12 -fps_mode passthrough -pix_fmt nv12 \
        -f rawvideo -y "$output" >"$log" 2>&1 || { tail -18 "$log"; return 1; }
    grep -q 'Using V4L2 media driver cedrus ' "$log"
    if grep -q 'driver decode error' "$log"; then return 1; fi
}
uname -a
printf 'VE driver: '; readlink -f /sys/bus/platform/devices/1c0e000.ve/driver
printf 'Power policy: '; cat "$pm/control"
test "$(cat "$pm/control")" = auto
for n in /sys/class/video4linux/video*/name; do grep -H '^cedrus$' "$n" || :; done
for n in /sys/class/media/media*/model; do [ ! -f "$n" ] || grep -H . "$n"; done
printf 'Decoder node compatible: '; tr '\000' ' ' < /sys/bus/platform/devices/1c0e000.ve/of_node/compatible; echo
grep 'Level.*1c0e000.ve' /proc/interrupts
for i in $(seq 1 10); do
    for input in sample.h264 samples/h264-1080p.h264 samples/hevc-main.hevc samples/vp8.ivf samples/mpeg2.m2v; do
        await_idle
        name=${input##*/}
        ref="$input.ref"
        if [ "$input" = sample.h264 ]; then ref=reference.nv12; fi
        if [ "$input" = samples/mpeg2.m2v ]; then ref=samples/mpeg2-repeat-baseline.nv12; fi
        run_decode "$input" "samples/$name.final.nv12" "samples/$name.final.log"
        if [ "$i" -eq 1 ] && [ "$input" = samples/mpeg2.m2v ]; then cp "samples/$name.final.nv12" "$ref"; fi
        cmp "$ref" "samples/$name.final.nv12"
    done
    echo "Round $i: H264 Baseline, H264 High, HEVC Main and VP8 match software; MPEG-2 matches first hardware run"
done
for input in sample.h264 samples/h264-1080p.h264 samples/hevc-main.hevc samples/vp8.ivf samples/mpeg2.m2v; do
    name=${input##*/}
    grep -E 'Using V4L2 media driver|Using CAPTURE buffer format|frames decoded' "samples/$name.final.log"
    sha256sum "samples/$name.final.nv12"
done
python3 - <<'PY'
from collections import Counter
from pathlib import Path
from math import log10
hw=Path('samples/mpeg2.m2v.final.nv12').read_bytes()
ref=Path('samples/mpeg2.m2v.ref').read_bytes()
assert len(hw) == len(ref) == 320*240*3//2*24
counts=Counter(a-b for a,b in zip(hw,ref))
mse=sum(k*k*n for k,n in counts.items())/len(ref)
print('MPEG-2 software comparison: samples=%d, different=%d, max_abs=%d, PSNR=%.2f dB' %
      (len(ref),len(ref)-counts[0],max(map(abs,counts)),10*log10(255**2/mse) if mse else float('inf')))
PY
await_idle
run_decode samples/h264-720p-4slices.h264 long.nv12 long.final.log
expected=$(cut -d ' ' -f1 samples/h264-720p-4slices.ref.sha)
printf '%s  %s\n' "$expected" long.nv12 | sha256sum -c -
wc -c long.nv12
grep -E 'Using V4L2 media driver|frames decoded' long.final.log
grep 'Level.*1c0e000.ve' /proc/interrupts
await_idle
strace -f -yy -s 72 -e trace=openat,ioctl -o final-request.strace ./ffmpeg-request \
    -nostdin -hide_banner -loglevel verbose -xerror -threads 1 -hwaccel v4l2request \
    -hwaccel_output_format drm_prime -i sample.h264 -vf hwdownload,format=nv12 \
    -fps_mode passthrough -pix_fmt nv12 -f rawvideo -y traced.nv12 >trace.final.log 2>&1
cmp reference.nv12 traced.nv12
grep 'Level.*1c0e000.ve' /proc/interrupts
grep 'openat.*"/dev/' final-request.strace
for name in MEDIA_IOC_REQUEST_ALLOC VIDIOC_S_EXT_CTRLS MEDIA_REQUEST_IOC_QUEUE VIDIOC_EXPBUF VIDIOC_QBUF; do
    printf '%s ' "$name"; grep -c "$name" final-request.strace
done
if grep -q 'V4L2_BUF_FLAG_ERROR' final-request.strace; then exit 1; fi
printf 'Final runtime state: '; await_idle; cat "$pm/runtime_status"
