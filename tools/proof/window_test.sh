#!/bin/bash
# Use the same Node installation as the project's other headless tests.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
exec node --test "$1"
