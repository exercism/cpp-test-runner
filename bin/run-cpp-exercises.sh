#!/usr/bin/env sh

# Run the test runner against every concept and practice exercise in exercism/cpp.

set -eu

cpp_repo=$(realpath "${1:?usage: bin/run-cpp-exercises.sh /path/to/cpp}")
results_dir=$(mktemp -d)
trap 'rm -rf "$results_dir"' EXIT

docker run \
    --rm \
    --network none \
    --mount type=bind,src="$cpp_repo",dst=/opt/cpp \
    --tmpfs /tmp:exec \
    --workdir /opt/cpp \
    --entrypoint cmake \
    exercism/test-runner \
    -S /opt/cpp -B /tmp/cmake-build

exercise_count=0
failed_count=0

for exercise_dir in "$cpp_repo"/build_exercises/*/*; do
    [ -d "$exercise_dir" ] || continue

    exercise_count=$((exercise_count + 1))
    slug=$(basename "$exercise_dir")
    exercise_results_dir="${results_dir}/${slug}"
    mkdir -p "$exercise_results_dir"

    docker run \
        --rm \
        --network none \
        --read-only \
        --mount type=bind,src="$exercise_dir",dst=/opt/solution,readonly \
        --mount type=bind,src="$exercise_results_dir",dst=/opt/results \
        --tmpfs /tmp:exec \
        --workdir /opt/test-runner \
        --entrypoint /opt/test-runner/bin/run.sh \
        exercism/test-runner \
        "$slug" /opt/solution /opt/results

    if ! grep -q '^{"version": 3, "status": "pass"' "${exercise_results_dir}/results.json"; then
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
