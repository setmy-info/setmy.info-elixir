#!/bin/sh
# Ignores SIGTERM and keeps running: only SIGKILL stops it.
trap '' TERM
echo "Ignoring TERM"
while :; do :; done
