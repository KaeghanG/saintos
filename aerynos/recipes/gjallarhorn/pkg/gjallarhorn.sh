#!/bin/sh
# Gjallarhorn, native Wayland when there is a Wayland session.
exec /usr/lib/gjallarhorn/gjallarhorn --ozone-platform-hint=auto "$@"
