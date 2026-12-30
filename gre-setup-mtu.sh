#!/bin/bash

# ==========================================
# GRE-IPv6Local Tunnel Manager
# Forked by majidyakooza
# Fixed Decode & Systemd Version
# ==========================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
PURPLE='\033[0;35m'
NC='\033[0m'
BOLD='\033[1m'

SERVICE="gre1.service"
SERVICE_FILE="/etc/systemd/system/${SERVICE}"
DEFAULT_MTU=1476

# ==========================================
# Check Root
# ==========================================

if [[ $EUID -ne 0 ]]; then
    echo -e "${RED}Error: Run as root${NC}"
    exit 1
fi

# ==========================================
# Check Dependencies
# ==========================================

for cmd in ip systemctl base64 tr rev; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo -e "${RED}Missing command: $cmd${NC}"
        exit 1
    fi
done

IP_BIN=$(command -v ip)

# ==========================================
# Banner
# ==========================================

clear

echo -e "${CYAN}"
echo "╔════════════════════════════════════════════╗"
echo "║          GRE-IPv6Local Manager             ║"
echo "║           Forked by majidyakooza            ║"
echo "║                                            ║"
echo "║     Persistent • Key-based • MTU Support    ║"
echo "║            Fixed Decode Version            ║"
echo "╚════════════════════════════════════════════╝"
echo -e "${NC}"

echo -e "${BOLD}Please select an option:${NC}"
echo

echo -e "  ${GREEN}1)${NC} Setup GRE Tunnel → Iran Server"
echo -e "  ${GREEN}2)${NC} Setup GRE Tunnel → Outside Server"
echo -e "  ${RED}3)${NC} Complete Remove"

echo
read -r -p "Enter your choice [1-3]: " choice

# ==========================================
# Validate IPv4
# ==========================================

validate_ip() {
    local ip=$1
    local octet
    local -a octets

    [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
        return 1

    IFS='.' read -r -a octets <<< "$ip"

    [[ ${#octets[@]} -eq 4 ]] || return 1

    for octet in "${octets[@]}"; do
        [[ ${#octet} -le 3 ]] || return 1
        (( 10#$octet <= 255 )) || return 1
    done

    return 0
}

# ==========================================
# Validate MTU
# ==========================================

validate_mtu() {
    local mtu=$1

    [[ "$mtu" =~ ^[0-9]+$ ]] || return 1
    (( ${#mtu} <= 4 )) || return 1

    (( 10#$mtu >= 1280 && 10#$mtu <= 9000 )) ||
        return 1

    return 0
}

# ==========================================
# Get MTU
# ==========================================

get_mtu() {
    echo
    echo -e "${CYAN}══════════════════════════════════════${NC}"
    echo -e "${BOLD}       GRE Tunnel MTU Configuration${NC}"
    echo -e "${CYAN}══════════════════════════════════════${NC}"

    echo
    echo -e "Default MTU: ${GREEN}${DEFAULT_MTU}${NC}"
    echo -e "Allowed MTU: ${YELLOW}1280 - 9000${NC}"
    echo

    while true; do
        read -r -p "Enter MTU [${DEFAULT_MTU}]: " MTU ||
            return 1

        MTU=${MTU:-$DEFAULT_MTU}

        if validate_mtu "$MTU"; then
            MTU=$((10#$MTU))
            break
        fi

        echo -e "${RED}Invalid MTU!${NC}"
    done

    echo -e "${GREEN}Selected MTU: ${MTU}${NC}"
}

# ==========================================
# Generate Connection Key
# New URL-safe Base64 Format
# ==========================================

generate_key() {
    local local_ip=$1
    local remote_ip=$2
    local mtu=$3

    printf '%s' "${local_ip}|${remote_ip}|GRE2025|${mtu}" |
        base64 |
        tr -d '\r\n' |
        tr '+/' '-_'
}

# ==========================================
# Decode Connection Key
# Supports Old and New Keys
# ==========================================

decode_key() {
    local key=$1
    local candidate decoded
    local local_ip remote_ip salt mtu extra

    # Remove whitespace from copied key
    key=$(printf '%s' "$key" | tr -d '[:space:]')

    [[ -n "$key" ]] || return 1

    # Try new format and old reversed format
    for candidate in "$key" "$(printf '%s' "$key" | rev)"; do

        # Restore standard Base64 characters
        candidate=$(printf '%s' "$candidate" |
            tr '_-' '/+')

        # Validate Base64 characters
        [[ "$candidate" =~ ^[A-Za-z0-9+/]+={0,2}$ ]] ||
            continue

        # Restore Base64 padding
        case $((${#candidate} % 4)) in
            0) ;;
            2) candidate="${candidate}==" ;;
            3) candidate="${candidate}=" ;;
            *) continue ;;
        esac

        # Decode
        decoded=$(printf '%s' "$candidate" |
            base64 -d 2>/dev/null) || continue

        [[ -n "$decoded" ]] || continue

        # Parse configuration
        IFS='|' read -r local_ip remote_ip salt mtu extra \
            <<< "$decoded"

        [[ "$salt" == "GRE2025" ]] || continue
        [[ -z "$extra" ]] || continue

        mtu=${mtu:-$DEFAULT_MTU}

        validate_ip "$local_ip" || continue
        validate_ip "$remote_ip" || continue
        validate_mtu "$mtu" || continue

        printf '%s %s %s\n' \
            "$local_ip" \
            "$remote_ip" \
            "$((10#$mtu))"

        return 0
    done

    return 1
}

# ==========================================
# Remove Existing Tunnel
# ==========================================

remove_existing_tunnel() {
    echo -e "${YELLOW}Stopping existing GRE service...${NC}"

    systemctl stop "$SERVICE" 2>/dev/null || true

    echo -e "${YELLOW}Removing existing GRE interface...${NC}"

    "$IP_BIN" link set gre1 down 2>/dev/null || true
    "$IP_BIN" tunnel del gre1 2>/dev/null || true

    systemctl reset-failed "$SERVICE" 2>/dev/null || true
}

# ==========================================
# Create Systemd Service
# ==========================================

create_service() {
    local local_ip=$1
    local remote_ip=$2
    local ipv6_addr=$3
    local mtu=$4

    if ! validate_ip "$local_ip" ||
       ! validate_ip "$remote_ip" ||
       ! validate_mtu "$mtu"; then

        echo -e "${RED}Invalid tunnel configuration!${NC}"
        return 1
    fi

    if [[ "$local_ip" == "$remote_ip" ]]; then
        echo -e "${RED}Local and Remote IP cannot be identical!${NC}"
        return 1
    fi

    remove_existing_tunnel

    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=GRE Tunnel gre1
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes

ExecStart=${IP_BIN} tunnel add gre1 mode gre local ${local_ip} remote ${remote_ip} ttl 255
ExecStart=${IP_BIN} link set dev gre1 mtu ${mtu}
ExecStart=${IP_BIN} -6 addr add ${ipv6_addr}/64 dev gre1
ExecStart=${IP_BIN} link set dev gre1 up

ExecStop=-${IP_BIN} link set dev gre1 down
ExecStop=-${IP_BIN} tunnel del gre1

ExecStopPost=-${IP_BIN} tunnel del gre1

[Install]
WantedBy=multi-user.target
EOF

    if [[ $? -ne 0 ]]; then
        echo -e "${RED}Failed to write systemd service!${NC}"
        return 1
    fi

    chmod 644 "$SERVICE_FILE"

    systemctl daemon-reload || return 1

    if ! systemctl enable "$SERVICE" >/dev/null 2>&1; then
        echo -e "${RED}Failed to enable GRE service!${NC}"
        return 1
    fi

    if ! systemctl start "$SERVICE"; then
        echo -e "${RED}Failed to start GRE service!${NC}"
        systemctl status "$SERVICE" --no-pager
        return 1
    fi

    return 0
}

# ==========================================
# Show Tunnel Status
# ==========================================

show_status() {
    echo
    echo -e "${CYAN}══════════════════════════════════════${NC}"
    echo -e "${BOLD}             Tunnel Status${NC}"
    echo -e "${CYAN}══════════════════════════════════════${NC}"

    "$IP_BIN" tunnel show gre1
    "$IP_BIN" -6 addr show dev gre1

    echo
    systemctl is-active "$SERVICE"
}

# ==========================================
# Main Menu
# ==========================================

case "$choice" in

# ==========================================
# OPTION 1 - IRAN SERVER
# ==========================================

1)
    echo
    echo -e "${CYAN}══════════════════════════════════════${NC}"
    echo -e "${BOLD}       GRE Setup - Iran Server${NC}"
    echo -e "${CYAN}══════════════════════════════════════${NC}"
    echo

    read -r -p "Enter Iran (Local) IP: " LOCAL_IP

    if ! validate_ip "$LOCAL_IP"; then
        echo -e "${RED}Invalid Iran IP address!${NC}"
        exit 1
    fi

    read -r -p "Enter Outside (Remote) IP: " REMOTE_IP

    if ! validate_ip "$REMOTE_IP"; then
        echo -e "${RED}Invalid Outside IP address!${NC}"
        exit 1
    fi

    get_mtu || exit 1

    echo
    echo -e "${YELLOW}Tunnel Configuration:${NC}"
    echo -e "Local IP  : ${GREEN}${LOCAL_IP}${NC}"
    echo -e "Remote IP : ${GREEN}${REMOTE_IP}${NC}"
    echo -e "IPv6      : ${GREEN}fd00:1::1/64${NC}"
    echo -e "MTU       : ${GREEN}${MTU}${NC}"
    echo

    read -r -p "Continue? [Y/n]: " confirm

    if [[ "$confirm" =~ ^[Nn]$ ]]; then
        echo "Installation cancelled."
        exit 0
    fi

    echo -e "${YELLOW}Creating GRE tunnel...${NC}"

    if ! create_service "$LOCAL_IP" "$REMOTE_IP" \
        "fd00:1::1" "$MTU"; then
        exit 1
    fi

    KEY=$(generate_key "$LOCAL_IP" "$REMOTE_IP" "$MTU")

    echo
    echo -e "${GREEN}✓ GRE Tunnel successfully created!${NC}"
    echo -e "${GREEN}✓ Systemd service enabled.${NC}"
    echo -e "${GREEN}✓ MTU ${MTU} applied.${NC}"

    echo
    echo -e "${PURPLE}══════════════════════════════════════${NC}"
    echo -e "${BOLD}${YELLOW}Your Connection Key:${NC}"
    echo -e "${PURPLE}══════════════════════════════════════${NC}"
    echo

    echo -e "${CYAN}${KEY}${NC}"

    echo
    echo -e "${PURPLE}══════════════════════════════════════${NC}"
    echo
    echo -e "Use this key on Outside Server (Option 2)."
    echo -e "Outside IPv6: ${GREEN}fd00:1::2/64${NC}"
    echo -e "Tunnel MTU: ${GREEN}${MTU}${NC}"

    show_status
    ;;

# ==========================================
# OPTION 2 - OUTSIDE SERVER
# ==========================================

2)
    echo
    echo -e "${CYAN}══════════════════════════════════════${NC}"
    echo -e "${BOLD}       GRE Setup - Outside Server${NC}"
    echo -e "${CYAN}══════════════════════════════════════${NC}"
    echo

    read -r -p "Enter Connection Key: " KEY

    DECODED=$(decode_key "$KEY") || {
        echo -e "${RED}Invalid or corrupted Connection Key!${NC}"
        echo -e "${YELLOW}Copy the complete key again.${NC}"
        exit 1
    }

    read -r IRAN_IP OUTSIDE_IP MTU <<< "$DECODED"

    LOCAL_IP=$OUTSIDE_IP
    REMOTE_IP=$IRAN_IP

    echo
    echo -e "${GREEN}Connection Key decoded successfully!${NC}"
    echo

    echo -e "Local (Outside) IP : ${GREEN}${LOCAL_IP}${NC}"
    echo -e "Remote (Iran) IP   : ${GREEN}${REMOTE_IP}${NC}"
    echo -e "IPv6               : ${GREEN}fd00:1::2/64${NC}"
    echo -e "MTU                : ${GREEN}${MTU}${NC}"
    echo

    read -r -p "Continue? [Y/n]: " confirm

    if [[ "$confirm" =~ ^[Nn]$ ]]; then
        echo "Installation cancelled."
        exit 0
    fi

    echo -e "${YELLOW}Creating GRE tunnel...${NC}"

    if ! create_service "$LOCAL_IP" "$REMOTE_IP" \
        "fd00:1::2" "$MTU"; then
        exit 1
    fi

    echo
    echo -e "${GREEN}✓ GRE Tunnel successfully created!${NC}"
    echo -e "${GREEN}✓ Systemd service enabled.${NC}"
    echo -e "${GREEN}✓ MTU ${MTU} applied.${NC}"

    show_status

    echo
    echo -e "${YELLOW}Testing connection to Iran server...${NC}"

    if command -v ping >/dev/null 2>&1; then

        if ping -6 -c 4 -W 3 fd00:1::1; then
            echo -e "${GREEN}✓ Tunnel connectivity successful!${NC}"
        else
            echo -e "${RED}Tunnel connectivity test failed.${NC}"
            echo -e "${YELLOW}Check firewall and GRE protocol 47.${NC}"
        fi

    else
        echo -e "${YELLOW}Ping is not installed.${NC}"
    fi
    ;;

# ==========================================
# OPTION 3 - COMPLETE REMOVE
# ==========================================

3)
    echo
    echo -e "${RED}══════════════════════════════════════${NC}"
    echo -e "${BOLD}       Complete GRE Removal${NC}"
    echo -e "${RED}══════════════════════════════════════${NC}"
    echo

    read -r -p "Remove GRE tunnel? [y/N]: " confirm

    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        echo "Removal cancelled."
        exit 0
    fi

    echo -e "${YELLOW}Stopping GRE service...${NC}"

    systemctl stop "$SERVICE" 2>/dev/null || true
    systemctl disable "$SERVICE" 2>/dev/null || true

    echo -e "${YELLOW}Removing service file...${NC}"

    rm -f "$SERVICE_FILE"

    systemctl daemon-reload
    systemctl reset-failed "$SERVICE" 2>/dev/null || true

    echo -e "${YELLOW}Removing GRE interface...${NC}"

    "$IP_BIN" link set gre1 down 2>/dev/null || true
    "$IP_BIN" tunnel del gre1 2>/dev/null || true

    echo
    echo -e "${GREEN}✓ GRE Tunnel removed successfully.${NC}"
    echo -e "${GREEN}✓ Systemd service removed.${NC}"
    echo -e "${GREEN}✓ GRE interface removed.${NC}"
    ;;

*)
    echo -e "${RED}Invalid option! Choose 1, 2 or 3.${NC}"
    exit 1
    ;;

esac

echo
echo -e "${CYAN}Done.${NC}"