#!/usr/bin/env bash
# Runs headless test suites with the flags they need.
# Usage: tools/run_tests.sh [group|suite ...] [-- args for the suites]
#   no names = everything (about 3 min); names are suites (file names in
#   tests/ without .gd) or groups:
#     quick  unit-level suites, about 20 s: run after any small change
#     car    the car, its drivetrain, tyres and presets
#     level  level system, rules, and every level played through (slow)
#     world  the two maps driven end to end (slow)
#     audio  engine and tyre sound (real time)
#   e.g. tools/run_tests.sh level_play_tests -- only=traffic_overtake
set -u
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"

QUICK="engine_air_tests steering_tests wheel_test_tests transmission_tests vehicle_preset_tests head_camera_tests tire_skid_tests level_system_tests"
CAR="vehicle_tests engine_air_tests steering_tests wheel_test_tests tire_skid_tests transmission_tests vehicle_preset_tests head_camera_tests"
LEVEL="level_system_tests level_play_tests"
WORLD="driving_park_tests marina_bay_tests road_edge_tests"
# Audio suites measure played sound, so they run in real time; the rest run on
# a fixed 60 Hz clock.
AUDIO="engine_audio_tests engine_audio_effects_tests engine_audio_integration_tests"
ALL="$CAR $LEVEL $WORLD $AUDIO"

selected=()
suite_args=()
while [ $# -gt 0 ]; do
	case "$1" in
		--) shift; suite_args=("$@"); break ;;
		quick) selected+=($QUICK) ;;
		car) selected+=($CAR) ;;
		level) selected+=($LEVEL) ;;
		world) selected+=($WORLD) ;;
		audio) selected+=($AUDIO) ;;
		*)
			if [[ " $ALL " != *" $1 "* ]]; then
				echo "Unknown suite or group: $1" >&2
				exit 2
			fi
			selected+=("$1") ;;
	esac
	shift
done
[ ${#selected[@]} -gt 0 ] || selected=($ALL)

# Registers new scripts and imports new assets.
timeout 600 "$GODOT" --headless --import >/dev/null 2>&1
failed=()
for name in "${selected[@]}"; do
	flags=(--fixed-fps 60)
	[[ " $AUDIO " == *" $name "* ]] && flags=()
	echo "== $name"
	start=$SECONDS
	# A script that fails to compile never quits: cap every suite.
	out=$(timeout "${SUITE_TIMEOUT:-900}" "$GODOT" --headless "${flags[@]}" -s "res://tests/$name.gd" -- "${suite_args[@]}" 2>&1)
	status=$?
	grep -E "FAIL|passed|RESULT|off road" <<<"$out"
	echo "   ($((SECONDS - start)) s)"
	# A suite fails on a non-zero exit or on any FAIL line it printed.
	if [ $status -ne 0 ] || grep -q "FAIL:" <<<"$out"; then failed+=("$name"); fi
done
if [ ${#failed[@]} -gt 0 ]; then
	echo "FAILED: ${failed[*]}"
	exit 1
fi
echo "All selected suites passed"
