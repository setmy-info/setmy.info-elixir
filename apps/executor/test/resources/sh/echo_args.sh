#!/bin/sh
# Prints every argument on its own line, then the working directory and SMI_EXECUTOR_TEST.
# With SMI_EXECUTOR_TEST_STDERR set it also writes one line to stderr.
for argument in "$@"; do echo "$argument"; done
pwd
echo "${SMI_EXECUTOR_TEST:-unset}"
if [ -n "$SMI_EXECUTOR_TEST_STDERR" ]; then echo "to stderr" 1>&2; fi
