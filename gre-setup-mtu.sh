
#!/bin/bash

# ==============================
# GRE-IPv6Local Tunnel Manager
# Forked by majidyakooza
# MTU Support Added
# ==============================

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
PURPLE='\033[0;35m'
NC='\033[0m'
BOLD='\033[1m'

# Check root
if [[ $EUID -ne 0 ]]; then
    echo -e "${RED}Error: This script must be run as root${NC}"
    exit 1
fi

clear

echo -e "${CYAN}"
echo "╔════════════════════════════════════════════╗"
echo "║       GRE-IPv6Local - Forked by            ║"
echo "║              majidyakooza                  ║"
echo "║     Persistent • Key-based • Easy Setup    ║"
echo "║              MTU Support                   ║"
echo "╚════════════════════════════════════════════╝"
echo -e "${NC}"

echo -e "${BOLD}Please select an option:${NC}"
echo
echo -e "  ${GREEN}1)${NC}  Setup GRE Tunnel  ${YELLOW}→ Iran Server${NC}"
echo -e "  ${GREEN}2)${NC}  Setup GRE Tunnel  ${YELLOW}→ Outside Server (with Key)${NC}"
echo -e "  ${RED}3)${NC}  Complete Remove   ${YELLOW}→ Delete everything${NC}"
echo
echo -n -e "${BOLD}Enter your choice [1-3]: ${NC}"
read -r choice

# Validate IPv4
validate_ip() {
    local ip=$1
    local IFS='.'
    local -a octets

    [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1

    read -r -a octets <<< "$ip"

    [[ ${#octets[@]} -eq 4 ]] || return 1

    for octet in "${octets[@]}"; do
        (( 10#$octet >= 0 && 10#$octet <= 255 )) || return 1
    done

    return 0
}

# Validate MTU
validate_mtu() {
    local mtu=$1

    [[ "$mtu" =~ ^[0-9]+$ ]] || return 1
    (( mtu >= 1280 && mtu <= 9000 )) || return 1

    return 0
}

# Get MTU from user
get_mtu() {
    echo
    echo -e "${CYAN}══════════════════════════════════════${NC}"
    echo -e "${BOLD}       GRE Tunnel MTU Configuration${NC}"
    echo -e "${CYAN}══════════════════════════════════════${NC}"
    echo
    echo -e "Default MTU: ${GREEN}1476${NC}"
    echo -e "Allowed MTU: ${YELLOW}1280 - 9000${NC}"
    echo

    while true; do
        echo -n -e "Enter MTU [1476]: "
        read -r MTU

        MTU=${MTU:-1476}

        if validate_mtu "$MTU"; then
            break
        fi

        echo -e "${RED}Invalid MTU! Please enter a value between 1280 and 9000.${NC}"
    done

    echo -e "${GREEN}Selected MTU: ${MTU}${NC}"
}

# Generate Connection Key
generate_key() {
    local local_ip=$1
    local remote_ip=$2
    local mtu=$3

    printf '%s' "${local_ip}|${remote_ip}|GRE2025|${mtu}" |
        base64 | sed 's/+/-/g; s/\//_/g' | rev
}

# Decode Connection Key
decode_key() {
    local key=$1
    local decoded
    local local_ip
    local remote_ip
    local salt
    local mtu

    decoded=$(printf '%s' "$key" |
        rev |
        sed 's/-/+/g; s/_/\//g' |
        base64 -d 2>/dev/null)

    if [[ $? -ne 0 || -z "$decoded" ]]; then
        return 1
    fi

    IFS='|' read -r local_ip remote_ip salt mtu <<< "$decoded"

    # Validate key format
    if [[ "$salt" != "GRE2025" ]]; then
        return 1
    fi

    # Backward compatibility with old keys
    if [[ -z "$mtu" ]]; then
        mtu=1476
    fi

    if ! validate_ip "$local_ip" ||
       ! validate_ip "$remote_ip" ||
       ! validate_mtu "$mtu"; then
        return 1
    fi

    echo "$local_ip $remote_ip $mtu"
}

# Create systemd service
create_service() {
    local local_ip=$1
    local remote_ip=$2
    local ipv6_addr=$3
    local mtu=$4

    if ! validate_mtu "$mtu"; then
        echo -e "${RED}Invalid MTU configuration!${NC}"
        return 1
    fi

    cat > /etc/systemd/system/gre1.service << EOF
[Unit]
Description=GRE Tunnel gre1
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/sbin/ip tunnel add gre1 mode gre local ${local_ip} remote ${remote_ip} ttl 255
ExecStart=/sbin/ip -6 addr add ${ipv6_addr}/64 dev gre1
ExecStart=/sbin/ip link set dev gre1 mtu ${mtu}
ExecStart=/sbin/ip link set gre1 up
ExecStop=/sbin/ip link set gre1 down
ExecStop=/sbin/ip tunnel del gre1

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable gre1.service > /dev/null 2>&1

    if ! systemctl restart gre1.service; then
        echo -e "${RED}Failed to start GRE service!${NC}"
        systemctl status gre1.service --no-pager
        return 1
    fi

    return 0
}

case $choice in

    # ==============================
    # OPTION 1 - IRAN SERVER
    # ==============================
    1)

        echo
        echo -e "${CYAN}══════════════════════════════════════${NC}"
        echo -e "${BOLD}  Setting up GRE on ${YELLOW}Iran Server${NC}"
        echo -e "${CYAN}══════════════════════════════════════${NC}"
        echo

        echo -n -e "Enter ${BOLD}Iran (Local)${NC} IP: "
        read -r LOCAL_IP

        if ! validate_ip "$LOCAL_IP"; then
            echo -e "${RED}Invalid IP address!${NC}"
            exit 1
        fi

        echo -n -e "Enter ${BOLD}Outside (Remote)${NC} IP: "
        read -r REMOTE_IP

        if ! validate_ip "$REMOTE_IP"; then
            echo -e "${RED}Invalid IP address!${NC}"
            exit 1
        fi

        # Get MTU
        get_mtu

        echo
        echo -e "${YELLOW}Creating tunnel...${NC}"
        echo -e "  Local  : ${GREEN}${LOCAL_IP}${NC}"
        echo -e "  Remote : ${GREEN}${REMOTE_IP}${NC}"
        echo -e "  IPv6   : ${GREEN}fd00:1::1/64${NC}"
        echo -e "  MTU    : ${GREEN}${MTU}${NC}"

        ip link set gre1 down 2>/dev/null
        ip tunnel del gre1 2>/dev/null

        if ! create_service "$LOCAL_IP" "$REMOTE_IP" "fd00:1::1" "$MTU"; then
            exit 1
        fi

        KEY=$(generate_key "$LOCAL_IP" "$REMOTE_IP" "$MTU")

        echo
        echo -e "${GREEN}✓ GRE Tunnel successfully created and enabled!${NC}"
        echo -e "${GREEN}✓ It will persist after reboot.${NC}"
        echo
        echo -e "${PURPLE}════════════════════════════════════════${NC}"
        echo -e "${BOLD}${YELLOW}  Your Connection Key (copy this):${NC}"
        echo -e "${PURPLE}════════════════════════════════════════${NC}"
        echo
        echo -e "  ${CYAN}${KEY}${NC}"
        echo
        echo -e "${PURPLE}════════════════════════════════════════${NC}"
        echo -e "Use this key on the Outside server (Option 2)"
        echo
        echo -e "${GREEN}Destination IPv6 (Outside side): ${CYAN}fd00:1::2${NC}"
        echo -e "${GREEN}Tunnel MTU: ${CYAN}${MTU}${NC}"
        echo
        ;;

    # ==============================
    # OPTION 2 - OUTSIDE SERVER
    # ==============================
    2)

        echo
        echo -e "${CYAN}══════════════════════════════════════${NC}"
        echo -e "${BOLD}  Setting up GRE on ${YELLOW}Outside Server${NC}"
        echo -e "${CYAN}══════════════════════════════════════${NC}"
        echo

        echo -n -e "Enter the ${BOLD}Connection Key${NC}: "
        read -r KEY

        DECODED=$(decode_key "$KEY")

        if [[ $? -ne 0 || -z "$DECODED" ]]; then
            echo -e "${RED}Invalid or corrupted key!${NC}"
            exit 1
        fi

        IRAN_IP=$(echo "$DECODED" | awk '{print $1}')
        OUTSIDE_IP=$(echo "$DECODED" | awk '{print $2}')
        MTU=$(echo "$DECODED" | awk '{print $3}')

        LOCAL_IP=$OUTSIDE_IP
        REMOTE_IP=$IRAN_IP

        echo
        echo -e "${GREEN}Key successfully decoded!${NC}"
        echo -e "  Local  (Outside) : ${GREEN}${LOCAL_IP}${NC}"
        echo -e "  Remote (Iran)    : ${GREEN}${REMOTE_IP}${NC}"
        echo -e "  IPv6             : ${GREEN}fd00:1::2/64${NC}"
        echo -e "  MTU              : ${GREEN}${MTU}${NC}"
        echo

        echo -e "${YELLOW}Creating tunnel...${NC}"

        ip link set gre1 down 2>/dev/null
        ip tunnel del gre1 2>/dev/null

        if ! create_service "$LOCAL_IP" "$REMOTE_IP" "fd00:1::2" "$MTU"; then
            exit 1
        fi

        echo
        echo -e "${GREEN}✓ GRE Tunnel successfully created and enabled!${NC}"
        echo -e "${GREEN}✓ It will persist after reboot.${NC}"
        echo -e "${GREEN}✓ MTU ${MTU} successfully applied.${NC}"
        echo

        echo -e "${YELLOW}Testing connection (4 packets)...${NC}"
        ping6 -c 4 fd00:1::1

        ;;

    # ==============================
    # OPTION 3 - COMPLETE REMOVE
    # ==============================
    3)

        echo
        echo -e "${RED}══════════════════════════════════════${NC}"
        echo -e "${BOLD}  Complete Removal of GRE Tunnel${NC}"
        echo -e "${RED}══════════════════════════════════════${NC}"
        echo

        echo -e "${YELLOW}Stopping and disabling service...${NC}"

        systemctl stop gre1.service 2>/dev/null
        systemctl disable gre1.service 2>/dev/null

        echo -e "${YELLOW}Removing service file...${NC}"

        rm -f /etc/systemd/system/gre1.service

        systemctl daemon-reload

        echo -e "${YELLOW}Deleting tunnel interface...${NC}"

        ip link set gre1 down 2>/dev/null
        ip tunnel del gre1 2>/dev/null
        ip link delete gre1 2>/dev/null

        echo
        echo -e "${GREEN}✓ GRE Tunnel completely removed.${NC}"
        echo -e "${GREEN}✓ No residual files or interfaces left.${NC}"

        ;;

    *)
        echo -e "${RED}Invalid option!${NC}"
        exit 1
        ;;

esac

echo
echo -e "${CYAN}Done.${NC}"
