#!/usr/bin/env sh

# Run the test runner against every concept and practice exercise in exercism/cpp.

set -eu

cpp_repo="${1:-/opt/cpp}"
results_dir=$(mktemp -d)
trap 'rm -rf "$results_dir"' EXIT

cmake -S "$cpp_repo" -B "$results_dir/cmake-build"

exercise_count=0
failed_count=0

for exercise_dir in "$cpp_repo"/build_exercises/*/*; do
    [ -d "$exercise_dir" ] || continue

    exercise_count=$((exercise_count + 1))
    slug=$(basename "$exercise_dir")
    exercise_results_dir="${results_dir}/${slug}"
    mkdir -p "$exercise_results_dir"

    if ! /opt/test-runner/bin/run.sh "$slug" "$exercise_dir" "$exercise_results_dir"; then
        echo "${slug}: runner exited unsuccessfully"
        failed_count=$((failed_count + 1))
        continue
    fi

    results_file="${exercise_results_dir}/results.json"
    if ! grep -q '^{"version": 3, "status": "pass"' "$results_file"; then
        echo "${slug}: expected all tests to pass"
        failed_count=$((failed_count + 1))
    fi
done

if [ "$exercise_count" -eq 0 ]; then
    echo "No exercises found in ${cpp_repo}/exercises"
    exit 1
fi

echo "Tested ${exercise_count} exercises; ${failed_count} failed."
if [ "$failed_count" -ne 0 ]; then
    exit 1
fi
