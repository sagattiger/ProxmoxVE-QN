#!/usr/bin/env bash

# Copyright (c) 2021-2026 community-scripts ORG
# Author: sagattiger (qsync networks)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://openclaw.ai/

source /dev/stdin <<<"$FUNCTIONS_FILE_PATH"
color
verb_ip6
catch_errors
setting_up_container
network_check
update_os

msg_info "Installing Dependencies"
$STD apt install -y git jq openssl
msg_ok "Installed Dependencies"

NODE_VERSION="24" setup_nodejs

msg_info "Creating OpenClaw User"
useradd -m -s /bin/bash openclaw
chmod 750 /home/openclaw
msg_ok "Created OpenClaw User"

msg_info "Installing OpenClaw"
# npm 11.16+ / 12 only runs install scripts that are allowed by name
if ! $STD npm install -g openclaw@latest --allow-scripts=openclaw; then
  $STD npm install -g openclaw@latest
fi
OPENCLAW_BIN="$(command -v openclaw)"
[[ -x "$OPENCLAW_BIN" ]] || {
  msg_error "OpenClaw was not installed correctly"
  exit 1
}
msg_ok "Installed OpenClaw $("$OPENCLAW_BIN" --version 2>/dev/null | awk '{print $2}')"

msg_info "Configuring Service Environment"
GATEWAY_PASSWORD="$(openssl rand -base64 24 | tr -d '\n=+/' | cut -c1-24)"
cat <<EOF >/etc/default/openclaw
HOME=/home/openclaw
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
OPENCLAW_GATEWAY_PASSWORD=${GATEWAY_PASSWORD}
OPENCLAW_SERVICE_REPAIR_POLICY=external
EOF
chown root:openclaw /etc/default/openclaw
chmod 640 /etc/default/openclaw
msg_ok "Configured Service Environment"

msg_info "Creating OpenClaw Configuration"
$STD runuser -u openclaw -- env HOME=/home/openclaw "$OPENCLAW_BIN" setup --baseline
CONFIG=/home/openclaw/.openclaw/openclaw.json
# Gateway on the LAN (all addresses) over plain HTTP, password from /etc/default/openclaw.
# Behind a reverse proxy, add its IP to gateway.trustedProxies and the public HTTPS
# address to gateway.publicOrigin / gateway.controlUi.allowedOrigins.
jq '.gateway = ((.gateway // {}) + {mode: "local", port: 18789, bind: "lan", auth: {mode: "password"}})' "$CONFIG" >"$CONFIG.tmp"
install -o openclaw -g openclaw -m 600 "$CONFIG.tmp" "$CONFIG"
rm -f "$CONFIG.tmp"
$STD runuser -u openclaw -- env HOME=/home/openclaw OPENCLAW_GATEWAY_PASSWORD="$GATEWAY_PASSWORD" "$OPENCLAW_BIN" config validate
msg_ok "Created OpenClaw Configuration"

msg_info "Creating Service"
cat <<EOF >/etc/systemd/system/openclaw-gateway.service
[Unit]
Description=OpenClaw Gateway
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=openclaw
Group=openclaw
WorkingDirectory=/home/openclaw
EnvironmentFile=/etc/default/openclaw
ExecStart=${OPENCLAW_BIN} gateway --port 18789
Restart=always
RestartSec=5
RestartPreventExitStatus=78
TimeoutStopSec=330

[Install]
WantedBy=multi-user.target
EOF
systemctl enable -q --now openclaw-gateway
for _ in $(seq 1 90); do
  curl -fsS -o /dev/null --max-time 3 http://127.0.0.1:18789/health && break
  sleep 2
done
curl -fsS -o /dev/null --max-time 3 http://127.0.0.1:18789/health || {
  msg_error "OpenClaw Gateway did not start (journalctl -u openclaw-gateway -n 100)"
  exit 1
}
msg_ok "Created Service"

msg_info "Creating Helpers"
# As root, "openclaw ..." runs as the openclaw user with the gateway's settings, so
# "openclaw pair CODE", "openclaw devices list", "openclaw configure" just work.
cat <<WRAP >/usr/local/bin/openclaw
#!/usr/bin/env bash
if [[ "\$(id -u)" -eq 0 ]]; then
  exec runuser -u openclaw -- env -i HOME=/home/openclaw TERM="\${TERM:-xterm}" LANG="\${LANG:-C.UTF-8}" \\
    bash -c 'set -a; . /etc/default/openclaw; set +a; exec ${OPENCLAW_BIN} "\$@"' openclaw "\$@"
fi
exec ${OPENCLAW_BIN} "\$@"
WRAP
chmod 755 /usr/local/bin/openclaw

cat <<'MENU' >/usr/local/bin/qsync-openclaw
#!/usr/bin/env bash
SERVICE=openclaw-gateway
pause() { read -r -p "Press Enter..." _; }
while true; do
  clear
  echo "OpenClaw manager"
  echo "1) Status and health check"
  echo "2) Restart gateway"
  echo "3) Follow logs"
  echo "4) Show gateway password"
  echo "5) Pair this browser (code shown on the page)"
  echo "6) List / approve devices"
  echo "7) Configure models and channels"
  echo "8) Update OpenClaw"
  echo "0) Exit"
  read -r -p "Choose an option: " option
  case "$option" in
    1) systemctl --no-pager status "$SERVICE"; echo; curl -sS --max-time 3 http://127.0.0.1:18789/health; echo; pause ;;
    2) systemctl restart "$SERVICE" && echo "Gateway restarted."; sleep 2 ;;
    3) journalctl -u "$SERVICE" -f ;;
    4) sed -n 's/^OPENCLAW_GATEWAY_PASSWORD=//p' /etc/default/openclaw; pause ;;
    5) read -r -p "Code from the page (e.g. ABCD-EFGH): " code; [[ -n "$code" ]] && openclaw pair "$code"; pause ;;
    6) openclaw devices list; read -r -p "Request ID to approve (empty = none): " rid; [[ -n "$rid" ]] && openclaw devices approve "$rid"; pause ;;
    7) openclaw configure --section model --section channels; systemctl restart "$SERVICE"; pause ;;
    8) update; pause ;;
    0) exit 0 ;;
  esac
done
MENU
chmod 755 /usr/local/bin/qsync-openclaw
msg_ok "Created Helpers"

msg_info "Configuring Login Hints"
cat <<'HINT' >/etc/profile.d/openclaw-hint.sh
if [[ "$(id -u)" -eq 0 ]]; then
  echo "  OpenClaw: run 'qsync-openclaw' (status, password, pair a browser, models, update)."
  echo "  First browser: sign in with the gateway password, choose 'Pair this browser',"
  echo "  then run 'openclaw pair <CODE>' here."
fi
HINT
msg_ok "Configured Login Hints"

motd_ssh
customize
cleanup_lxc
