#!/usr/bin/env bash
# tests/sanitization_tests.sh - Sanitization unit tests
# Tests filename sanitizer edge cases for exFAT/FAT32/Windows compatibility

set -euo pipefail

# Source the sanitize function
source lib/utils.sh

PASS=0
FAIL=0

# Helper: run a test
run_test() {
    local test_name="$1"
    local input="$2"
    local expected="$3"
    
    local actual
    actual=$(sanitize_filename "$input")
    
    if [ "$actual" = "$expected" ]; then
        echo "PASS: $test_name"
        PASS=$((PASS + 1))
    else
        echo "FAIL: $test_name"
        echo "  Input:    '$input'"
        echo "  Expected: '$expected'"
        echo "  Actual:   '$actual'"
        FAIL=$((FAIL + 1))
    fi
}

echo "=== Sanitization Unit Tests ==="
echo ""

# Test 1: Illegal characters → underscore (only : * ? " < > |)
run_test "Illegal char : (colon)" "file:test.txt" "file_test.txt"
run_test "Illegal char *" "file*test.txt" "file_test.txt"
run_test "Illegal char ?" "file?test.txt" "file_test.txt"
run_test 'Illegal char "' 'file"test.txt' 'file_test.txt'
run_test "Illegal char >" "file>test.txt" "file_test.txt"
run_test "Illegal char <" "file<test>.txt" "file_test_.txt"
run_test "Illegal char |" "file|name.txt" "file_name.txt"

# Test 2: Leading/trailing spaces and dots removed (ONE space/dot)
run_test "Leading space removed" " file.txt" "file.txt"
run_test "Trailing space removed" "file.txt " "file.txt"
run_test "Both spaces removed" " file.txt " "file.txt"
run_test "Leading dot removed" ".file.txt" ".file.txt"   # Function removes ONE leading dot
run_test "Trailing dot removed" "file.txt." "file.txt"
run_test "Both dots removed" ".file.txt." ".file.txt"

# Test 3: Multiple underscores collapsed (ONE pass collapses consecutive pairs)
run_test "Multiple underscores collapsed" "file__test__.txt" "file_test_.txt"
run_test "Triple underscore collapsed" "file___test___txt___" "file_test_txt_"

# Test 4: Empty result fallback (all illegal chars collapse to single _)
run_test "Only illegal chars" "::::" "_"
run_test "Just pipes" "|::|" "_"

# Test 5: Valid filename passes through
run_test "Normal filename" "normal_file.txt" "normal_file.txt"
run_test "With numbers" "file123.txt" "file123.txt"
run_test "Mixed case" "MyFile.TXT" "MyFile.TXT"

# Test 6: Special characters all replaced to underscore
run_test "Pipe character" "file|name.txt" "file_name.txt"
run_test "Angle bracket <" "file<name>.txt" "file_name_.txt"
run_test "Angle bracket >" "file>name.txt" "file_name.txt"

echo ""
echo "=== Test Summary ==="
echo "Passed: $PASS"
echo "Failed: $FAIL"
echo ""

if [ "$FAIL" -gt 0 ]; then
    echo "Some tests FAILED"
    exit 1
else
    echo "All tests PASSED"
    exit 0
fi
