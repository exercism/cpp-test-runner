#!/usr/bin/env sh

# Synopsis:
# Run the test runner on a solution.

# Arguments:
# $1: exercise slug
# $2: absolute path to solution folder
# $3: absolute path to output directory

# Output:
# Writes the test results to a results.json file in the passed-in output directory.
# The test results are formatted according to the specifications at https://github.com/exercism/docs/blob/main/building/tooling/test-runners/interface.md

# Example:
# ./bin/run.sh two-fer /absolute/path/to/two-fer/solution/folder/ /absolute/path/to/output/directory/

# If any required arguments is missing, print the usage and exit
if [ -z "$1" ] || [ -z "$2" ] || [ -z "$3" ]; then
    echo "usage: ./bin/run.sh exercise-slug /absolute/path/to/two-fer/solution/folder/ /absolute/path/to/output/directory/"
    exit 1
fi

slug="$1"
input_dir="${2%/}"
output_dir="${3%/}"
build_dir="/tmp/${slug}"
compilation_errors_file_name="compilation-errors"
test_output_file_name="test-output.xml"
results_file="${output_dir}/results.json"
binary_file="${build_dir}/${slug}"
test_file_path="${build_dir}/$(echo "${slug}" | tr - _)_test.cpp"

# Create the output directory if it doesn't exist
mkdir -p "${output_dir}"

echo "${slug}: testing..."

# Copy the solution to a directory which names matches the slug as
# the makefile uses the directory name to determine the files
cp -R "${input_dir}/" "${build_dir}" && cd "${build_dir}"

# Replace the old Catch2 v2 include line with Catch2 v3
sed -i -e 's/#include <catch2\/catch.hpp>/#include <catch2\/catch_all.hpp>/g' "${test_file_path}"

cmake_options="-DEXERCISM_TEST_SUITE=1 -DEXERCISM_RUN_ALL_TESTS=1"

# Use ninja and mold for performance when available (not present in browser runner).
if command -v ninja > /dev/null; then
    cmake_options="${cmake_options} -G Ninja"
fi
if command -v mold > /dev/null; then
    cmake_options="${cmake_options} -DCMAKE_LINKER_TYPE=MOLD"
fi

cmake ${cmake_options} .

# Build only the test executable. The default target also runs the tests, so
# building it ran every test twice: once in the build and once below to write
# the XML. The browser runner's cmake has no --build, so this calls the build
# tool directly. Ninja prints the compiler's messages on stdout, so both
# outputs go to the file.
if [ -f build.ninja ]; then
    ninja "${slug}"
else
    make -j"$(nproc)" "${slug}"
fi > "${compilation_errors_file_name}" 2>&1

# In case of compilation errors the executable will not be created
[ -f "./${slug}" ] && chmod +x "./${slug}" && "./${slug}" -r xml -o "${test_output_file_name}"
/opt/test-runner/bin/exercism_parser "${build_dir}/${test_output_file_name}" "${results_file}" "${build_dir}/${compilation_errors_file_name}" "${test_file_path}"

cd -

echo "${slug}: done"
