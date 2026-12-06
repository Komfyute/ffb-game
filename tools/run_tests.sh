#!/usr/bin/env bash
# Runs every headless test suite with the flags it needs.
# Usage: tools/run_tests.sh [suite ...]   (suite = file name in tests/ without .gd)
set -u
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
# Simulation suites run on a fixed 60 Hz clock; audio suites must run in real time.
FIXED=(run_tests engine_air_tests passenger_setup_tests steering_tests tire_skid_tests
	transmission_tests vehicle_preset_tests head_camera_tests level_system_tests driving_park_tests marina_bay_tests road_edge_tests level_play_tests)
REALTIME=(engine_audio_tests engine_audio_effects_tests engine_audio_integration_tests)
selected=("$@")
want() { [ ${#selected[@]} -eq 0 ] || [[ " ${selected[*]} " == *" $1 "* ]]; }

timeout 600 "$GODOT" --headless --import >/dev/null 2>&1
failed=()
run() {
	local name=$1; shift
	want "$name" || return 0
	if [ ! -f "tests/$name.gd" ]; then return 0; fi
	echo "== $name"
	local out status
	# A script that fails to compile never quits: cap every suite.
	out=$(timeout "${SUITE_TIMEOUT:-600}" "$GODOT" --headless "$@" -s "res://tests/$name.gd" 2>&1)
	status=$?
	grep -E "FAIL|passed|RESULT|off road" <<<"$out"
	# A suite fails on a non-zero exit or on any FAIL line it printed.
	if [ $status -ne 0 ] || grep -q "FAIL:" <<<"$out"; then failed+=("$name"); fi
}
for t in "${FIXED[@]}"; do run "$t" --fixed-fps 60; done
for t in "${REALTIME[@]}"; do run "$t"; done
if [ ${#failed[@]} -gt 0 ]; then
	echo "FAILED: ${failed[*]}"
	exit 1
fi
echo "All test suites passed"
