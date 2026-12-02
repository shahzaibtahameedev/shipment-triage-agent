#!/bin/bash
# Runs the API and the MCP tool server side by side in one container, for
# single-service hosts such as Railway: the MCP server only accepts localhost
# callers. When either process exits, the other is stopped too, so the
# container exits and the platform restarts both.
set -u

node app/mcp-server/index.ts &
node app/main.ts &

trap 'kill -TERM $(jobs -p) 2>/dev/null' TERM INT

wait -n
status=$?

kill -TERM $(jobs -p) 2>/dev/null
wait

exit "$status"
