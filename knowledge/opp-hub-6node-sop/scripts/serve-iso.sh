#!/usr/bin/env bash
# Serve ISO_HTTP_DIR over HTTP so the iLOs can mount ISOs as virtual media.
# Run it in its own tmux window and leave it running; Ctrl-C stops it.
source "$(dirname "${BASH_SOURCE[0]}")/sop-lib.sh"
require_vars ISO_HTTP_DIR ISO_HTTP_PORT ISO_HTTP_BASE
mkdir -p "$ISO_HTTP_DIR"
echo "Serving $ISO_HTTP_DIR on port $ISO_HTTP_PORT; the iLOs will fetch $ISO_HTTP_BASE/<file>"
echo "If firewalld is active, open the port once: sudo firewall-cmd --add-port=${ISO_HTTP_PORT}/tcp"
exec python3 -m http.server "$ISO_HTTP_PORT" --directory "$ISO_HTTP_DIR"
