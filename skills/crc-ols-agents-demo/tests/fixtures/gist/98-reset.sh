#!/bin/bash
# stub: DRY_RUN_RESULT / CONFIRM gate like the real 98; CONFIRM=yes removes the fixture's run + workload
if [[ "${1:-}" != --dry-run && "${CONFIRM:-}" == yes ]]; then
  echo "MUTATION reset" >> "$STUB_DIR/calls.log"; rm -f "$STUB_DIR"/{run.json,runs.json,approval.json,workload}; echo "  deleted       stub"; exit 0; fi
echo "  WOULD DELETE  stub-namespace/web-app"; echo "DRY_RUN_RESULT=PENDING"; echo "(nothing changed — re-run with CONFIRM=yes to delete)"
