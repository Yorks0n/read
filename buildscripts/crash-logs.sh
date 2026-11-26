#!/bin/sh

for filename in ~/Library/Logs/DiagnosticReports/Rillink*.crash ~/Library/Logs/DiagnosticReports/Rillink*.ips; do
    if [ -f "$filename" ]; then
        cat "$filename"
    fi
done
