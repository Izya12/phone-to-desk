#!/bin/sh
# Owner-run tracefs capture for the GM1901 M2 rotation investigation.
set -eu

events='drm_msm_atomic:msm_atomic_commit_tail_start
drm_msm_atomic:msm_atomic_flush_commit
drm_msm_atomic:msm_atomic_wait_flush_start
drm_msm_atomic:msm_atomic_wait_flush_finish
drm_msm_atomic:msm_atomic_commit_tail_finish
dpu:dpu_plane_set_scanout
dpu:dpu_plane_disable
dpu:dpu_enc_irq_wait_success
dpu:dpu_enc_wait_event_timeout
iommu:map
iommu:unmap'

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

mode=${1:-}
case "$mode" in
    events)
        [ "$#" -eq 1 ] || fail 'Usage: capture-rotation-trace.sh events'
        printf '%s\n' "$events"
        exit 0
        ;;
    check) [ "$#" -eq 1 ] || fail 'Usage: capture-rotation-trace.sh check' ;;
    capture) [ "$#" -le 2 ] || fail 'Usage: capture-rotation-trace.sh capture [30|45|60|90]' ;;
    *) fail 'Usage: capture-rotation-trace.sh events | check | capture [30|45|60|90]' ;;
esac

seconds=${2:-45}
case "$seconds" in
    30|45|60|90) ;;
    *) fail 'Unsupported duration, use 30, 45, 60 or 90 seconds' ;;
esac

cmdline=$(cat /proc/cmdline)
case " $cmdline " in
    *" androidboot.serialno=37d5a1f7 "*) ;;
    *) fail 'GM1901 serial check failed' ;;
esac
case " $cmdline " in
    *" androidboot.slot_suffix=_a "*) ;;
    *) fail 'Slot A check failed' ;;
esac
[ "$(uname -r)" = 7.0.0-sm8150-panel ] || fail 'Unexpected kernel release'
[ "$(id -u)" -eq 0 ] || fail 'Use the owner root terminal for tracefs access'

root=/sys/kernel/tracing
available=$root/available_events
[ -d "$root/instances" ] && [ -r "$available" ] ||
    fail 'Tracefs instance interface unavailable'

for event in $events; do
    grep -Fxq "$event" "$available" || fail "Missing tracepoint: $event"
done

capacity=$(cat /sys/class/power_supply/qcom-battery/capacity)
case "$capacity" in
    ''|*[!0-9]*) fail 'Invalid battery reading' ;;
esac
[ "$capacity" -ge 60 ] || fail 'Battery is below 60%'
printf 'TRACE_PREFLIGHT_OK boot_id=%s capacity=%s\n' \
    "$(cat /proc/sys/kernel/random/boot_id)" "$capacity" >&2
[ "$mode" = capture ] || exit 0

command -v timeout >/dev/null || fail 'timeout is required'
instance=$root/instances/gm1901-rotation-$$
mkdir "$instance" || fail 'Cannot create isolated trace instance'

cleanup() {
    rc=$?
    trap - EXIT
    printf '0\n' > "$instance/tracing_on" 2>/dev/null || :
    rmdir "$instance" || printf 'TRACE_CLEANUP_FAILED %s\n' "$instance" >&2
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

printf '0\n' > "$instance/tracing_on"
printf '128\n' > "$instance/buffer_size_kb"
printf 'mono\n' > "$instance/trace_clock"
for event in $events; do
    printf '1\n' > "$instance/events/${event%:*}/${event#*:}/enable"
done
printf '1\n' > "$instance/tracing_on"
printf 'gm1901_rotation_trace_ready uptime=%s\n' "$(cut -d' ' -f1 /proc/uptime)" \
    > "$instance/trace_marker"
printf 'TRACE_READY seconds=%s instance=%s\n' "$seconds" "$instance" >&2

rc=0
timeout -k 2 "$seconds" cat "$instance/trace_pipe" || rc=$?
printf 'TRACE_END reader_exit=%s\n' "$rc" >&2
case "$rc" in
    0|124|143) exit 0 ;;
    *) exit "$rc" ;;
esac
