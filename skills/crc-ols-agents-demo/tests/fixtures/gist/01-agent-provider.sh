#!/bin/bash
if [[ "$1" == --dry-run ]]; then echo "  WOULD APPLY stub-01-agent-provider.sh"; echo DRY_RUN_RESULT=PENDING; else echo MUTATION; fi
