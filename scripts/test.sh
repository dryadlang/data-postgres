#!/usr/bin/env bash
# Runs the package's .dryad tests: every `function test_*` must return true.
#
#   DRYAD=/path/to/dryad scripts/test.sh               unit tests only
#   PGTEST_URL=postgres://user@127.0.0.1:5432/db \
#   PGPASSWORD=... DRYAD=... scripts/test.sh            unit + server tests
#   PGTEST_SSL_URL=postgres://user@localhost:5433/db \
#   PGTEST_SSL_ROOTCERT=/path/ca.crt ...                 + sslmode tests
#
# The Dryad binary must come from a build whose stdlib has @std/data.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
dryad="${DRYAD:-dryad}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

files=("$root/tests/unit_test.dryad")
if [[ -n "${PGTEST_URL:-}" ]]; then
    files+=("$root/tests/server_test.dryad")
else
    echo "PGTEST_URL is not set: skipping tests/server_test.dryad"
fi
if [[ -n "${PGTEST_SSL_URL:-}" && -n "${PGTEST_SSL_ROOTCERT:-}" ]]; then
    files+=("$root/tests/ssl_test.dryad")
else
    echo "PGTEST_SSL_URL/PGTEST_SSL_ROOTCERT are not set: skipping tests/ssl_test.dryad"
fi

failures=0
total=0
for file in "${files[@]}"; do
    # A copy next to the original (relative imports resolve from there) that
    # calls each test and prints its result.
    runner="$(dirname "$file")/.run_$(basename "$file")"
    cp "$file" "$runner"
    grep -o '^function test_[A-Za-z0-9_]*' "$file" | sed 's/^function //' | while read -r name; do
        echo "print(\"$name => \" + show($name()));" >> "$runner"
    done
    if ! "$dryad" --allow-net "$runner" > "$work/out.txt" 2>&1; then
        echo "FAILED to run $file:"
        cat "$work/out.txt"
        rm -f "$runner"
        exit 1
    fi
    rm -f "$runner"
    while read -r line; do
        case "$line" in
            *" => true") total=$((total + 1)); echo "ok   ${line% => true}" ;;
            *" => "*) total=$((total + 1)); failures=$((failures + 1)); echo "FAIL $line" ;;
            *) echo "     $line" ;;
        esac
    done < "$work/out.txt"
done

echo "$((total - failures))/$total tests passed"
[[ $failures -eq 0 ]]
