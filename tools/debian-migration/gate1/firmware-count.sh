#!/bin/sh
set -u
echo "total_entries=$(find /lib/firmware | wc -l)"
echo "regular_files=$(find /lib/firmware -type f | wc -l)"
echo "symlinks=$(find /lib/firmware -type l | wc -l)"
echo "dirs=$(find /lib/firmware -type d | wc -l)"
echo "regular_bytes=$(find /lib/firmware -type f -exec stat -c %s {} + | busybox awk '{s+=$1} END {print s}')"
echo "--- symlinks"
find /lib/firmware -type l -exec ls -l {} +
echo "--- top-level"
ls -la /lib/firmware