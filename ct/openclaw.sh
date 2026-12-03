#!/usr/bin/env bash
_cs_boot="${COMMUNITY_SCRIPTS_CORE_DIR:-$(dirname "${BASH_SOURCE[0]}")/../../core}/core/build.func"
source "$_cs_boot" 2>/dev/null || source <(curl -fsSL "${COMMUNITY_SCRIPTS_CORE_URL:-https://raw.githubusercontent.com/community-scripts/core/main}/core/build.func")
# Copyright (c) 2021-2026 community-scripts ORG
# Author: sagattiger (qsync networks)
# License: MIT | https://github.com/community-scripts/ProxmoxVE/raw/main/LICENSE
# Source: https://openclaw.ai/

APP="OpenClaw"
var_tags="${var_tags:-ai;automation;agent}"
var_cpu="${var_cpu:-2}"
var_ram="${var_ram:-4096}"
var_disk="${var_disk:-20}"
var_os="${var_os:-debian}"
var_version="${var_version:-13}"
var_arm64="${var_arm64:-yes}"
var_unprivileged="${var_unprivileged:-1}"

header_info "$APP"
variables
color
catch_errors

function update_script() {
  header_info
  check_container_storage
  check_container_resources

  if [[ ! -f /etc/systemd/system/openclaw-gateway.service ]]; then
    msg_error "No OpenClaw Installation Found!"
    exit
  fi

  msg_info "Stopping Service"
  systemctl stop openclaw-gateway
  msg_ok "Stopped Service"

  msg_info "Updating OpenClaw"
  if ! $STD npm install -g openclaw@latest --allow-scripts=openclaw; then
    $STD npm install -g openclaw@latest
  fi
  msg_ok "Updated OpenClaw to $(/usr/bin/openclaw --version 2>/dev/null | awk '{print $2}')"

  msg_info "Starting Service"
  systemctl start openclaw-gateway
  msg_ok "Started Service"
  msg_ok "Updated successfully!"
  exit
}

start
build_container
description

msg_ok "Completed successfully!\n"
echo -e "${CREATING}${GN}${APP} setup has been successfully initialized!${CL}"
echo -e "${INFO}${YW} Access it using the following URL:${CL}"
echo -e "${TAB}${GATEWAY}${BGN}http://${IP}:18789${CL}"
echo -e "${INFO}${YW} Gateway password and browser pairing (inside the container):${CL}"
echo -e "${TAB}${BGN}qsync-openclaw${CL}"
