#!/bin/sh
# Sleeps past any test timeout (SIGTERM stops it). Writes its pid to $1.
echo $$ > "$1.$$" && mv "$1.$$" "$1" # whole, or not there at all
sleep 30
