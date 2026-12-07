#!/bin/bash
cd /workspace/focus-app
LOG=/workspace/focus-app/overnight.log
claude -p "Read BRIEF.md in this directory and build the app as described. Work autonomously for as long as needed." --dangerously-skip-permissions --max-turns 400 >> "$LOG" 2>&1
for i in 1 2 3 4 5 6 7; do
  if head -1 STATUS.md 2>/dev/null | grep -q "BUILD COMPLETE"; then break; fi
  if [ "$(date +%H%M)" -ge 0730 ] && [ "$(date +%H)" -lt 12 ]; then break; fi
  echo "=== continuation $i $(date) ===" >> "$LOG"
  claude -c -p "Continue the build per BRIEF.md and STATUS.md. Pick up the next unfinished priority, then do a careful compile-error review pass. Keep going until BUILD COMPLETE." --dangerously-skip-permissions --max-turns 400 >> "$LOG" 2>&1
done
echo "=== runner finished $(date) ===" >> "$LOG"
