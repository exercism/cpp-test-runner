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

# The Docker image has Ninja and mold. The browser runner has neither, so it
# builds with make and links with the default linker as before.
# Ninja compiles the solution and the test file in parallel, where make
# compiles them one after the other.
if command -v ninja > /dev/null; then
    cmake_options="${cmake_options} -G Ninja"
fi
# mold links the test executable faster than GNU ld, because it uses all cores.
if command -v mold > /dev/null; then
    cmake_options="${cmake_options} -DCMAKE_LINKER_TYPE=MOLD"
fi

cmake ${cmake_options} .

# Build only the test executable. The default target also runs the tests, so
# building it ran every test twice: once in the build and once below to write
# the XML.
if [ -f build.ninja ]; then
    # Ninja prints the compiler's output on stdout. Before each failed step it
    # prints a "FAILED:" line and the step's command line, and at the end it
    # prints "ninja: build stopped". The sed script removes those lines and
    # stops at a second failed step, because make stopped at the first one.
    ninja --quiet "${slug}" 2>&1 | sed -n \
        -e '/^FAILED: /{x;/^seen$/q;s/.*/seen/;x;n;d;}' \
        -e '/^ninja: build stopped: /d' \
        -e p > "${compilation_errors_file_name}"
else
    make "${slug}" 2> "${compilation_errors_file_name}"
fi

parse_results() {
    /opt/test-runner/bin/exercism_parser "${build_dir}/${test_output_file_name}" "${results_file}" "${build_dir}/${compilation_errors_file_name}" "${test_file_path}"
}

# In case of compilation errors the executable will not be created
[ -f "./${slug}" ] && chmod +x "./${slug}" && "./${slug}" -r xml -o "${test_output_file_name}"
parse_results

# If the tests crashed or exited early, the parser reports an error and shows
# the compilation errors file as the message. While Catch2 writes the XML, it
# holds back the tests' own output. So this runs the tests again with the
# console reporter, which adds their error output to that file, as the test
# run in the build did before. Then it adds a note of how the tests ended.
# The subshell keeps the shell's own crash note out of the file, because
# busybox sh would write it there and bash would not.
if [ -f "./${slug}" ]; then
    case "$(cat "${results_file}")" in
        *'"status": "error"'*)
            (exec "./${slug}" > /dev/null 2>> "${compilation_errors_file_name}")
            exit_status=$?
            if [ "${exit_status}" -ge 128 ]; then
                echo "The tests crashed with signal SIG$(kill -l "${exit_status}")." >> "${compilation_errors_file_name}"
            else
                echo "The tests exited early with status ${exit_status}." >> "${compilation_errors_file_name}"
            fi
            parse_results
            ;;
    esac
fi

cd -

echo "${slug}: done"
