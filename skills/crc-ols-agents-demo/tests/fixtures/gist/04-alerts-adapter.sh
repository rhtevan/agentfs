#!/bin/bash
if [[ "$1" == --dry-run ]]; then echo "  WOULD APPLY stub-04-alerts-adapter.sh"; echo DRY_RUN_RESULT=PENDING; else echo MUTATION; fi
