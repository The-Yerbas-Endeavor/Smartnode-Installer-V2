#!/usr/bin/env bash
set -Eeuo pipefail

# Yerbas Multi-User Smartnode Installer v2
VERSION="2.0.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COIN_NAME="Yerbas"
DAEMON="yerbasd"
CLI="yerbas-cli"
TX="yerbas-tx"
CONF_DIR_NAME=".yerbascore"
CONF_FILE="yerbas.conf"
YERB_REPO="The-Yerbas-Endeavor/yerbas"
BOOTSTRAP_REPO="The-Yerbas-Endeavor/YERB-Bootstrap"
INSTALL_ROOT="/opt/yerbas"
RELEASES_DIR="$INSTALL_ROOT/releases"
CURRENT_LINK="$INSTALL_ROOT/current"
CACHE_DIR="/var/cache/yerbas"
STATE_DIR="/var/lib/yerbas-installer"
USERS_FILE="$STATE_DIR/users"
SERVICE_TEMPLATE="/etc/systemd/system/yerbasd@.service"
SYSTEMD_INSTANCE_DIR="/etc/systemd/system"
MANAGER="/usr/local/sbin/yerbas-node-manager"
LOG_FILE="/var/log/yerbas-installer-v2.log"
DEFAULT_P2P_PORT=15420
DEFAULT_RPC_PORT=9494

GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; CYAN='\033[0;36m'; RESET='\033[0m'
YG="$GREEN"; CN="$RESET"
ARCH=""; UBUNTU_VERSION=""; RELEASE_TAG=""; WALLET_URL=""; BOOTSTRAP_URL=""; BOOTSTRAP_SIZE=0; POWCACHE_URL=""
USE_BOOTSTRAP=0; USE_POWCACHE=0
EXISTING_INSTALL=0; ADDITIONAL_USERS=1; RELEASE_CHANGED=0; RUN_NETWORK_UPDATE=0; RUN_WALLET_UPDATE=0; INSTALLED_RELEASE=""
CREATED_USERS=()
CONFIGURED_USERS=()
EXISTING_USERS=()
NEW_NODE_USERS=()
NETWORK_RESUME_FLAG="$STATE_DIR/network-resume"
NETWORK_ADDRESS_FILE="$STATE_DIR/network-addresses"
NETWORK_NETPLAN_FILE="/etc/netplan/10-ens3.yaml"
LEGACY_IPV6_RESUME_FLAG="$STATE_DIR/ipv6-resume"

trap 'echo -e "${RED}Installer failed on line $LINENO. See $LOG_FILE${RESET}" >&2' ERR

log() { printf '[%s] %s\n' "$(date -Is)" "$*" >> "$LOG_FILE"; }
info() { echo -e "${CYAN}$*${RESET}"; log "INFO: $*"; }
warn() { echo -e "${YELLOW}$*${RESET}"; log "WARN: $*"; }
die() { echo -e "${RED}ERROR: $*${RESET}" >&2; log "ERROR: $*"; exit 1; }

require_root() {
    [[ $EUID -eq 0 ]] || die "Run with sudo: sudo bash install-v2.sh"
}

yerbas_title() {
    clear || true
    echo -e "${YG}YYYYYYY       YYYYYYYEEEEEEEEEEEEEEEEEEEEEERRRRRRRRRRRRRRRRR   BBBBBBBBBBBBBBBBB               AAA                 SSSSSSSSSSSSSSS   "
    echo "Y:::::Y       Y:::::YE::::::::::::::::::::ER::::::::::::::::R  B::::::::::::::::B             A:::A              SS:::::::::::::::S  "
    echo "Y:::::Y       Y:::::YE::::::::::::::::::::ER::::::RRRRRR:::::R B::::::BBBBBB:::::B           A:::::A            S:::::SSSSSS::::::S  "
    echo "Y::::::Y     Y::::::YEE::::::EEEEEEEEE::::ERR:::::R     R:::::RBB:::::B     B:::::B         A:::::::A           S:::::S     SSSSSSS  "
    echo "YYY:::::Y   Y:::::YYY  E:::::E       EEEEEE  R::::R     R:::::R  B::::B     B:::::B        A:::::::::A          S:::::S              "
    echo "   Y:::::Y Y:::::Y     E:::::E               R::::R     R:::::R  B::::B     B:::::B       A:::::A:::::A         S:::::S              "
    echo "    Y:::::Y:::::Y      E::::::EEEEEEEEEE     R::::RRRRRR:::::R   B::::BBBBBB:::::B       A:::::A A:::::A         S::::SSSS           "
    echo "     Y:::::::::Y       E:::::::::::::::E     R:::::::::::::RR    B:::::::::::::BB       A:::::A   A:::::A         SS::::::SSSSS      "
    echo "      Y:::::::Y        E:::::::::::::::E     R::::RRRRRR:::::R   B::::BBBBBB:::::B     A:::::A     A:::::A          SSS::::::::SS    "
    echo "       Y:::::Y         E::::::EEEEEEEEEE     R::::R     R:::::R  B::::B     B:::::B   A:::::AAAAAAAAA:::::A            SSSSSS::::S   "
    echo "       Y:::::Y         E:::::E               R::::R     R:::::R  B::::B     B:::::B  A:::::::::::::::::::::A                S:::::S  "
    echo "       Y:::::Y         E:::::E       EEEEEE  R::::R     R:::::R  B::::B     B:::::B A:::::AAAAAAAAAAAAA:::::A               S:::::S  "
    echo "       Y:::::Y       EE::::::EEEEEEEE:::::ERR:::::R     R:::::RBB:::::BBBBBB::::::BA:::::A             A:::::A  SSSSSSS     S:::::S  "
    echo "    YYYY:::::YYYY    E::::::::::::::::::::ER::::::R     R:::::RB:::::::::::::::::BA:::::A               A:::::A S::::::SSSSSS:::::S  "
    echo "    Y:::::::::::Y    E::::::::::::::::::::ER::::::R     R:::::RB::::::::::::::::BA:::::A                 A:::::AS:::::::::::::::SS   "
    echo -e "    YYYYYYYYYYYYY    EEEEEEEEEEEEEEEEEEEEEERRRRRRRR     RRRRRRRBBBBBBBBBBBBBBBBBAAAAAAA                   AAAAAAASSSSSSSSSSSSSSS     ${CN}"
    echo
    echo "     ${COIN_NAME} Multi-User Smartnode Installer v${VERSION}"
    echo "     Shared binaries • isolated users • systemd instances • safe updates"
    echo
}

banner() { yerbas_title; }

prompt_yes_no() {
    local prompt="$1" default="${2:-N}" answer
    local suffix="[y/N]"
    [[ "$default" == "Y" ]] && suffix="[Y/n]"
    while true; do
        read -r -p "$prompt $suffix: " answer
        answer="${answer:-$default}"
        case "${answer,,}" in y|yes) return 0 ;; n|no) return 1 ;; *) echo "Enter y or n." ;; esac
    done
}

valid_username() { [[ "$1" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; }
# Reject leading zeroes and oversized input before Bash arithmetic evaluation.
valid_port() { [[ "$1" =~ ^[1-9][0-9]{3,4}$ ]] && (( $1 >= 1024 && $1 <= 65535 )); }
port_is_configured() {
    local port="$1" home
    while IFS=: read -r _ _ _ _ _ home _; do
        [[ -n "$home" ]] || continue
        if grep -qsE "^(port|rpcport)=$port$" "$home/$CONF_DIR_NAME/$CONF_FILE"; then
            return 0
        fi
    done < <(getent passwd)
    return 1
}
port_is_available() {
    valid_port "$1" && [[ "$1" != "$DEFAULT_P2P_PORT" ]] &&
        ! port_in_use "$1" && ! port_is_configured "$1"
}
port_in_use() { ss -H -lntup 2>/dev/null | awk '{print $5}' | grep -Eq "(^|:)$1$"; }

initialize_paths() {
    install -d -m 0755 "$INSTALL_ROOT" "$RELEASES_DIR" "$CACHE_DIR" "$STATE_DIR"
    touch "$USERS_FILE" "$LOG_FILE"
    chmod 0600 "$USERS_FILE"
}

detect_platform() {
    [[ -r /etc/os-release ]] || die "Cannot detect operating system."
    . /etc/os-release
    UBUNTU_VERSION="${VERSION_ID:-}"
    ARCH="$(uname -m)"
    [[ "${ID:-}" == "ubuntu" ]] || die "Ubuntu is required."
    case "$UBUNTU_VERSION" in 22.04|24.04|26.04) ;; *) die "Supported Ubuntu versions: 22.04, 24.04, 26.04." ;; esac
    case "$ARCH" in x86_64|aarch64) ;; *) die "Unsupported architecture: $ARCH" ;; esac
    info "Detected Ubuntu $UBUNTU_VERSION on $ARCH."
}

install_dependencies() {
    info "Installing required packages and server protections..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y ca-certificates curl jq unzip wget openssl pwgen ufw fail2ban util-linux rsync
    systemctl enable --now fail2ban
    install -d -m 0755 /etc/fail2ban/jail.d
    cat >/etc/fail2ban/jail.d/yerbas-sshd.local <<'JAIL'
[sshd]
enabled = true
port = ssh
maxretry = 3
JAIL
    systemctl restart fail2ban
    ufw default deny incoming
    ufw default allow outgoing
    ufw allow OpenSSH
    ufw --force enable
}

create_swap() {
    local ram_kb ram_mb recommended_gb total_bytes total_gb
    local swapfile_bytes=0 swapfile_gb=0 free_bytes free_gb
    local choice size_gb required_bytes old_active=0 backup=""
    local swap_names swap_partitions zram_devices

    ram_kb="$(grep -m1 '^MemTotal:' /proc/meminfo | tr -s ' ' | cut -d' ' -f2)"
    ram_mb=$(( ram_kb / 1024 ))

    if (( ram_mb <= 2048 )); then
        recommended_gb=2
    elif (( ram_mb <= 8192 )); then
        recommended_gb=4
    else
        recommended_gb=2
    fi

    total_bytes="$(swapon --show=SIZE --bytes --noheadings 2>/dev/null | awk '{total += $1} END {print total + 0}')"
    total_gb=$(( (total_bytes + 1073741823) / 1073741824 ))
    free_bytes="$(df -B1 --output=avail / | tail -n1 | tr -d ' ')"
    free_gb=$(( free_bytes / 1073741824 ))
    swap_names="$(swapon --show=NAME --noheadings 2>/dev/null || true)"
    swap_partitions="$(printf '%s\n' "$swap_names" | grep '^/dev/' | grep -v '^/dev/zram' || true)"
    zram_devices="$(printf '%s\n' "$swap_names" | grep '^/dev/zram' || true)"

    if [[ -e /swapfile ]]; then
        swapfile_bytes="$(stat -c '%s' /swapfile 2>/dev/null || echo 0)"
        swapfile_gb=$(( (swapfile_bytes + 1073741823) / 1073741824 ))
    fi

    echo
    echo "=================================================="
    echo "                 Swap Configuration"
    echo "=================================================="
    printf '  RAM:                  %s MB\n' "$ram_mb"
    printf '  Recommended swap:     %s GB\n' "$recommended_gb"
    printf '  Total active swap:    %s GB\n' "$total_gb"
    printf '  Available disk:       %s GB\n' "$free_gb"
    if [[ -e /swapfile ]]; then
        printf '  Managed /swapfile:    %s GB%s\n' "$swapfile_gb" "$(printf '%s\n' "$swap_names" | grep -qx '/swapfile' && echo ' (active)' || echo ' (inactive)')"
    else
        echo "  Managed /swapfile:    not present"
    fi
    [[ -z "$swap_partitions" ]] || printf '  Swap partition(s):    %s\n' "$(echo "$swap_partitions" | paste -sd ', ' -)"
    [[ -z "$zram_devices" ]] || printf '  ZRAM device(s):       %s\n' "$(echo "$zram_devices" | paste -sd ', ' -)"
    echo "=================================================="

    if [[ -e /swapfile ]]; then
        echo "  1) Keep current swap configuration"
        echo "  2) Resize /swapfile"
        echo "  3) Remove /swapfile"
        echo "  4) Skip swap management"
        while true; do
            read -r -p "Selection [1]: " choice
            choice="${choice:-1}"
            [[ "$choice" =~ ^[1-4]$ ]] && break
            echo "Enter 1, 2, 3, or 4."
        done
    else
        echo "  1) Create /swapfile (${recommended_gb} GB recommended)"
        echo "  2) Keep current external swap configuration"
        echo "  3) Skip swap management"
        while true; do
            read -r -p "Selection [1]: " choice
            choice="${choice:-1}"
            [[ "$choice" =~ ^[1-3]$ ]] && break
            echo "Enter 1, 2, or 3."
        done
        case "$choice" in
            1) choice=2 ;;
            2|3) info "Keeping the current swap configuration."; return 0 ;;
        esac
    fi

    case "$choice" in
        1|4) info "Keeping the current swap configuration."; return 0 ;;
        3)
            if ! prompt_yes_no "Remove the managed /swapfile? External swap will not be changed." "N"; then
                info "Swap removal cancelled."
                return 0
            fi
            if printf '%s\n' "$swap_names" | grep -qx '/swapfile'; then swapoff /swapfile; fi
            rm -f /swapfile
            sed -i '\|^/swapfile[[:space:]]|d' /etc/fstab
            info "Managed /swapfile removed."
            log "INFO: Removed managed /swapfile"
            return 0
            ;;
    esac

    while true; do
        read -r -p "Desired /swapfile size in GB [$recommended_gb]: " size_gb
        size_gb="${size_gb:-$recommended_gb}"
        [[ "$size_gb" =~ ^[1-9][0-9]*$ ]] || { echo "Enter a whole number greater than zero."; continue; }
        required_bytes=$(( size_gb * 1073741824 ))
        if (( required_bytes > free_bytes + swapfile_bytes )); then warn "Not enough disk space for a ${size_gb} GB swapfile."; continue; fi
        break
    done

    echo
    echo "Current /swapfile: ${swapfile_gb} GB"
    echo "New /swapfile:     ${size_gb} GB"
    prompt_yes_no "Proceed with this swap change?" "Y" || { info "Swap change cancelled."; return 0; }

    if printf '%s\n' "$swap_names" | grep -qx '/swapfile'; then old_active=1; info "Disabling the existing /swapfile..."; swapoff /swapfile; fi
    if [[ -e /swapfile ]]; then backup="/swapfile.yerbas-backup.$$"; mv /swapfile "$backup"; fi

    if ! fallocate -l "${size_gb}G" /swapfile 2>/dev/null; then
        warn "fallocate is unavailable on this filesystem; using dd."
        if ! dd if=/dev/zero of=/swapfile bs=1M count=$(( size_gb * 1024 )) status=progress; then
            rm -f /swapfile
            [[ -z "$backup" ]] || mv "$backup" /swapfile
            (( old_active == 0 )) || swapon /swapfile || true
            die "Unable to allocate the new swapfile; the previous file was restored."
        fi
    fi

    chmod 600 /swapfile
    if ! mkswap /swapfile >/dev/null || ! swapon /swapfile; then
        swapoff /swapfile 2>/dev/null || true
        rm -f /swapfile
        [[ -z "$backup" ]] || mv "$backup" /swapfile
        (( old_active == 0 )) || swapon /swapfile || true
        die "Swap activation failed; the previous swapfile was restored."
    fi

    grep -q '^/swapfile[[:space:]]' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
    rm -f "$backup"
    if ! swapon --show=NAME --noheadings 2>/dev/null | grep -qx '/swapfile'; then die "Swap verification failed: /swapfile is not active."; fi
    [[ "$(stat -c '%a' /swapfile)" == "600" ]] || die "Swap verification failed: permissions are not 600."

    swapfile_bytes="$(swapon --show=NAME,SIZE --bytes --noheadings 2>/dev/null | awk '$1 == "/swapfile" {print $2; exit}')"
    swapfile_gb=$(( (swapfile_bytes + 1073741823) / 1073741824 ))
    info "Swap configuration complete: /swapfile is active at ${swapfile_gb} GB."
    log "INFO: Swap verified active size=${swapfile_gb}GB permissions=600 persistent=yes"
}

validate_ipv4_cidr() {
    local address="$1"
    python3 - "$address" <<'PY'
import ipaddress
import sys
try:
    interface = ipaddress.IPv4Interface(sys.argv[1])
except ValueError:
    raise SystemExit(1)
ip = interface.ip
if ip.is_unspecified or ip.is_loopback or ip.is_multicast or ip.is_link_local:
    raise SystemExit(1)
print(interface.with_prefixlen)
PY
}

normalize_ipv6_prefix64() {
    local address="$1"
    python3 - "$address" <<'PY'
import ipaddress
import sys
try:
    interface = ipaddress.IPv6Interface(sys.argv[1])
except ValueError:
    raise SystemExit(1)
print(interface.network.network_address.compressed)
PY
}

generate_ipv6_addresses() {
    local current_address="$1" count="$2"
    python3 - "$current_address" "$count" <<'PY'
import ipaddress
import sys
interface = ipaddress.IPv6Interface(sys.argv[1])
count = int(sys.argv[2])
base = int(interface.ip) & ~0xff
for suffix in range(1, count + 1):
    address = ipaddress.IPv6Address(base | suffix)
    if address == interface.ip:
        continue
    print(f"{address.compressed}/{interface.network.prefixlen}")
PY
}

network_address_is_active() {
    local family="$1" interface="$2" expected="$3"
    local command_family
    [[ "$family" == "4" ]] && command_family="-4" || command_family="-6"
    ip -j "$command_family" addr show dev "$interface" 2>/dev/null | python3 -c '
import ipaddress,json,sys
expected = ipaddress.ip_address(sys.argv[1].split("/", 1)[0])
try: links = json.load(sys.stdin)
except json.JSONDecodeError: raise SystemExit(1)
for link in links:
    for info in link.get("addr_info", []):
        local = info.get("local")
        if not local: continue
        try:
            if ipaddress.ip_address(local) == expected: raise SystemExit(0)
        except ValueError: continue
raise SystemExit(1)
' "$expected"
}

restore_network_configuration() {
    local backup_file="$1"
    if [[ -n "$backup_file" && -f "$backup_file" ]]; then cp -a "$backup_file" "$NETWORK_NETPLAN_FILE"; else rm -f "$NETWORK_NETPLAN_FILE"; fi
    netplan generate >>"$LOG_FILE" 2>&1 || true
    netplan apply >>"$LOG_FILE" 2>&1 || true
    rm -f "$NETWORK_ADDRESS_FILE"
}

network_provisioning() {
    local interface ipv4_gateway current_ipv6="" ipv6_prefix=""
    local dns_list dns_yaml backup_file address normalized family verified attempt
    local add_ipv4=0 add_ipv6=0 ipv4_count=0 ipv6_count=0 generated_ipv6=""
    local -a current_ipv4_addresses=() current_ipv6_addresses=() supplied_ipv4=()

    if [[ -f "$NETWORK_RESUME_FLAG" || -f "$LEGACY_IPV6_RESUME_FLAG" ]]; then
        rm -f "$NETWORK_RESUME_FLAG" "$LEGACY_IPV6_RESUME_FLAG"
        systemctl disable yerbas-installer-resume.service >/dev/null 2>&1 || true
        rm -f /etc/systemd/system/yerbas-installer-resume.service
        systemctl daemon-reload >/dev/null 2>&1 || true
        if [[ -s "$NETWORK_ADDRESS_FILE" ]]; then info "Network address provisioning was completed before the previous interruption."; sed 's/^/  - /' "$NETWORK_ADDRESS_FILE"; fi
        info "Continuing installation after completed network provisioning."
        return 0
    fi

    prompt_yes_no "Would you like to add additional IPv4 addresses supplied by your server host?" "N" && add_ipv4=1
    prompt_yes_no "Would you like to create additional IPv6 addresses?" "N" && add_ipv6=1
    if (( add_ipv4 == 0 && add_ipv6 == 0 )); then info "Skipping additional network address provisioning."; return 0; fi

    interface="$(ip -4 route show default 2>/dev/null | awk 'NR == 1 {print $5}')"
    [[ -n "$interface" ]] || die "Unable to detect the primary network interface."
    mapfile -t current_ipv4_addresses < <(ip -o -4 addr show dev "$interface" scope global | awk '{print $4}' | sort -u)
    ((${#current_ipv4_addresses[@]})) || die "Unable to detect the current IPv4 address and prefix on $interface."
    ipv4_gateway="$(ip -4 route show default dev "$interface" 2>/dev/null | awk 'NR == 1 {print $3}')"
    [[ -n "$ipv4_gateway" ]] || die "Unable to detect the IPv4 default gateway on $interface."
    mapfile -t current_ipv6_addresses < <(ip -o -6 addr show dev "$interface" scope global | awk '$4 !~ /^fe80:/ {print $4}' | sort -u)
    if ((${#current_ipv6_addresses[@]})); then current_ipv6="${current_ipv6_addresses[0]}"; fi

    if (( add_ipv4 == 1 )); then
        while true; do
            read -r -p "How many host-supplied IPv4 addresses should be added? [1]: " ipv4_count
            ipv4_count="${ipv4_count:-1}"
            [[ "$ipv4_count" =~ ^[1-9][0-9]*$ ]] && (( ipv4_count <= 64 )) && break
            echo "Enter a whole number from 1 through 64."
        done
        for ((attempt=1; attempt<=ipv4_count; attempt++)); do
            while true; do
                read -r -p "IPv4 address $attempt/$ipv4_count in CIDR format (example 203.0.113.25/24): " address
                normalized="$(validate_ipv4_cidr "$address" 2>/dev/null || true)"
                if [[ -z "$normalized" ]]; then echo "Enter a valid host-supplied IPv4 address with its CIDR prefix."; continue; fi
                if printf '%s\n' "${current_ipv4_addresses[@]}" "${supplied_ipv4[@]}" | grep -Fxq "$normalized"; then echo "That IPv4 address is already configured or already entered."; continue; fi
                supplied_ipv4+=("$normalized")
                break
            done
        done
    fi

    if (( add_ipv6 == 1 )); then
        [[ -n "$current_ipv6" ]] || die "No global IPv6 address was detected on $interface. Ask the hosting provider to assign an IPv6 /64 first."
        while true; do
            read -r -p "How many new IPv6 addresses should be created? [1]: " ipv6_count
            ipv6_count="${ipv6_count:-1}"
            [[ "$ipv6_count" =~ ^[1-9][0-9]*$ ]] && (( ipv6_count <= 256 )) && break
            echo "Enter a whole number from 1 through 256."
        done
        ipv6_prefix="$(normalize_ipv6_prefix64 "$current_ipv6")" || die "Unable to derive an IPv6 /64 from $current_ipv6."
        generated_ipv6="$(generate_ipv6_addresses "$current_ipv6" "$ipv6_count")" || die "Unable to generate IPv6 addresses."
        while read -r address; do
            [[ -n "$address" ]] || continue
            if ip -6 addr show dev "$interface" | grep -Fq "${address%/*}/"; then die "Generated address ${address%/*} is already assigned. Refusing to overwrite an existing IPv6 address."; fi
        done <<<"$generated_ipv6"
    fi

    dns_list="$(resolvectl dns "$interface" 2>/dev/null | sed -n 's/^[^:]*:[[:space:]]*//p' | tr ' ' '\n' | grep -E '^[0-9a-fA-F:.]+$' | head -n4 || true)"
    if [[ -z "$dns_list" ]]; then dns_list="$(grep -E '^nameserver[[:space:]]+' /etc/resolv.conf 2>/dev/null | awk '{print $2}' | grep -vE '^(127\.|::1$)' | head -n4 || true)"; fi
    [[ -n "$dns_list" ]] || dns_list="1.1.1.1"
    dns_yaml=""
    while read -r address; do [[ -n "$address" ]] || continue; [[ -z "$dns_yaml" ]] || dns_yaml+=", "; dns_yaml+="'$address'"; done <<<"$dns_list"

    install -d -m 0755 /etc/netplan "$STATE_DIR"
    backup_file=""
    if [[ -e "$NETWORK_NETPLAN_FILE" ]]; then backup_file="$NETWORK_NETPLAN_FILE.backup.$(date +%Y%m%d-%H%M%S)"; cp -a "$NETWORK_NETPLAN_FILE" "$backup_file"; fi

    {
        echo "network:"
        echo "  version: 2"
        echo "  renderer: networkd"
        echo "  ethernets:"
        echo "    $interface:"
        echo "      dhcp4: no"
        echo "      dhcp6: no"
        echo "      addresses:"
        for address in "${current_ipv4_addresses[@]}"; do echo "        - '$address'"; done
        for address in "${supplied_ipv4[@]}"; do echo "        - '$address'"; done
        for address in "${current_ipv6_addresses[@]}"; do echo "        - '$address'"; done
        while read -r address; do [[ -n "$address" ]] && echo "        - '$address'"; done <<<"$generated_ipv6"
        echo "      nameservers:"
        echo "        addresses: [$dns_yaml]"
        echo "      routes:"
        echo "        - to: default"
        echo "          via: '$ipv4_gateway'"
    } >"$NETWORK_NETPLAN_FILE"
    chmod 0600 "$NETWORK_NETPLAN_FILE"

    : >"$NETWORK_ADDRESS_FILE"
    for address in "${supplied_ipv4[@]}"; do printf 'IPv4 %s\n' "$address" >>"$NETWORK_ADDRESS_FILE"; done
    while read -r address; do [[ -n "$address" ]] && printf 'IPv6 %s\n' "$address" >>"$NETWORK_ADDRESS_FILE"; done <<<"$generated_ipv6"
    chmod 0600 "$NETWORK_ADDRESS_FILE"

    if ((${#supplied_ipv4[@]})); then info "Host-supplied IPv4 addresses to add:"; printf '  - %s\n' "${supplied_ipv4[@]}"; fi
    if [[ -n "$generated_ipv6" ]]; then info "Generated IPv6 addresses using the current server IPv6 address $current_ipv6:"; sed 's/^/  - /' <<<"$generated_ipv6"; fi
    info "Netplan configuration written to $NETWORK_NETPLAN_FILE."

    if ! netplan generate >>"$LOG_FILE" 2>&1; then restore_network_configuration "$backup_file"; die "Netplan validation failed; the previous network configuration was restored."; fi
    warn "Applying network changes can interrupt this SSH connection."
    if ! prompt_yes_no "Apply the new network configuration now?" "Y"; then restore_network_configuration "$backup_file"; info "Network address changes were not applied."; return 0; fi
    if ! netplan apply >>"$LOG_FILE" 2>&1; then restore_network_configuration "$backup_file"; die "Netplan apply failed; the previous network configuration was restored."; fi

    for address in "${supplied_ipv4[@]}"; do
        verified=0
        for attempt in {1..15}; do network_address_is_active 4 "$interface" "$address" && { verified=1; break; }; sleep 2; done
        if (( verified == 0 )); then warn "IPv4 verification failed for ${address%/*}. Restoring the previous network configuration."; ip -4 addr show dev "$interface" | tee -a "$LOG_FILE" >&2 || true; restore_network_configuration "$backup_file"; die "IPv4 verification failed for ${address%/*}; the previous network configuration was restored."; fi
    done
    while read -r address; do
        [[ -n "$address" ]] || continue
        verified=0
        for attempt in {1..15}; do network_address_is_active 6 "$interface" "$address" && { verified=1; break; }; sleep 2; done
        if (( verified == 0 )); then warn "IPv6 verification failed for ${address%/*}. Restoring the previous network configuration."; ip -6 addr show dev "$interface" | tee -a "$LOG_FILE" >&2 || true; restore_network_configuration "$backup_file"; die "IPv6 verification failed for ${address%/*}; the previous network configuration was restored."; fi
    done <<<"$generated_ipv6"

    info "All requested network addresses are active on $interface."
    log "INFO: Network provisioning interface=$interface ipv4_added=${#supplied_ipv4[@]} ipv6_added=$ipv6_count prefix=$ipv6_prefix"
    rm -f "$NETWORK_RESUME_FLAG" "$LEGACY_IPV6_RESUME_FLAG"
    info "Network provisioning is active and persistent. Continuing installation without reboot."
    return 0
}

# Show only strictly matched Core pruning-evidence warmup progress.
pruning_evidence_status() {
    local progress current total percent
    progress="$(printf '%s\n' "$1" | grep -Eom1 'Verifying pruning evidence: [0-9]+/[0-9]+' || true)"
    [[ -n "$progress" ]] || return 1
    current="${progress#Verifying pruning evidence: }"
    total="${current#*/}"
    current="${current%%/*}"
    [[ "$current" =~ ^[0-9]+$ && "$total" =~ ^[0-9]+$ ]] || return 1
    (( total > 0 )) || return 1
    percent="$(awk -v a="$current" -v b="$total" 'BEGIN {printf "%.1f", 100*a/b}')"
    printf '  Pruning evidence: verifying %s/%s (%s%%)\n' "$current" "$total" "$percent"
    echo '  WARNING: Do not stop/restart this Smartnode or delete block files during evidence verification.'
}

display_smartnode_statuses() {
    local user home service enabled rpc_output state configured_prune configured_label
    local -a users=("${@}")
    if (( $# == 0 )); then users=("${EXISTING_USERS[@]}"); fi
    echo
    echo "=================================================="
    echo "             Current Smartnode Status"
    echo "=================================================="
    if (( ${#users[@]} == 0 )); then
        echo "No configured Smartnodes were found."
        return 0
    fi

    for user in "${users[@]}"; do
        [[ -n "$user" ]] || continue
        service="$(systemctl is-active "yerbasd@$user" 2>/dev/null || true)"
        enabled="$(systemctl is-enabled "yerbasd@$user" 2>/dev/null || true)"
        printf '\nSmartnode: %s\n' "$user"
        printf '  Service: %s (enabled: %s)\n' "${service:-unknown}" "${enabled:-unknown}"

        home="$(getent passwd "$user" 2>/dev/null | cut -d: -f6 || true)"
        if [[ -z "$home" || ! -f "$home/$CONF_DIR_NAME/$CONF_FILE" ]]; then
            echo "  Smartnode: configuration unavailable"
            echo "  Pruning: unavailable (configuration missing)"
            continue
        fi
        # Show the file setting separately from the running daemon: edits may
        # not have taken effect yet, and CLI/network overrides can differ.
        configured_prune="$(awk '
            /^[[:space:]]*\[/ { exit }
            /^[[:space:]]*prune[[:space:]]*=/ {
                sub(/^[^=]*=[[:space:]]*/, ""); sub(/[[:space:]]*#.*/, "")
                sub(/[[:space:]]*$/, ""); print
            }' "$home/$CONF_DIR_NAME/$CONF_FILE")"
        configured_label="unavailable"
        case "$configured_prune" in
            "") configured_label="not set"; echo "  Configured prune (global): not set" ;;
            0) configured_label="disabled"; echo "  Configured prune (global): disabled" ;;
            1) configured_label="manual"; echo "  Configured prune (global): manual" ;;
            *)
                if [[ "$configured_prune" =~ ^[1-9][0-9]{0,7}$ ]]; then
                    configured_label="$configured_prune MiB target"
                    printf '  Configured prune target (global): %s MiB\n' "$configured_prune"
                else
                    configured_label="invalid or duplicated"
                    echo "  Configured prune (global): invalid or duplicated"
                fi
                ;;
        esac
        if [[ ! -x "$CURRENT_LINK/$CLI" && ! -x /usr/local/bin/$CLI ]]; then
            echo "  Smartnode: Yerbas CLI unavailable"
            printf '  Pruning: unavailable (configured: %s)\n' "$configured_label"
            continue
        fi
        # Read-only RPC calls; bounded so one unresponsive node cannot block the menu.
        if rpc_output="$(timeout 12 sudo -n -u "$user" "$CLI" -datadir="$home/$CONF_DIR_NAME" smartnode status 2>/dev/null)"; then
            state="$(jq -r 'if type == "object" then (.state // .status // .result.state // .result.status // "unknown") else "unknown" end | tostring' <<<"$rpc_output" 2>/dev/null || true)"
            printf '  Smartnode: %s\n' "${state:-RPC responding (status unavailable)}"
        else
            echo "  Smartnode: RPC unavailable (stopped, loading, or not responding)"
        fi

        # A single RPC supplies a consistent snapshot. `pruned` is Core's
        # pruning MODE, not proof that files have already been deleted.
        if rpc_output="$(timeout 12 sudo -n -u "$user" "$CLI" -datadir="$home/$CONF_DIR_NAME" getblockchaininfo 2>&1)" &&
            jq -e 'type == "object"' >/dev/null 2>&1 <<<"$rpc_output"; then
            jq -r --arg configured "$configured_label" '
                def height: if type == "number" and . >= 0 and floor == . then tostring else "unavailable" end;
                "  Block height: \(.blocks | height)",
                "  Pruning: \(if .pruned == true then "enabled" elif .pruned == false then "disabled" else "unavailable" end) (configured: \($configured)\(if .pruned == true then "; prune height: \(.pruneheight | height)" else "" end))",
                "  Pruned (RPC mode): \(if .pruned == true then "Yes" elif .pruned == false then "No" else "unavailable" end)",
                "  Prune height: \(if .pruned == true then (.pruneheight | height) elif .pruned == false then "not applicable" else "unavailable" end)",
                "  Initial block download: \(if .initialblockdownload == true then "Yes" elif .initialblockdownload == false then "No" else "unavailable" end)"
            ' <<<"$rpc_output"
        else
            echo "  Block height: unavailable"
            printf '  Pruning: unavailable (configured: %s; RPC unavailable)\n' "$configured_label"
            echo "  Blockchain: RPC unavailable or invalid response"
            if [[ "$service" == active ]]; then pruning_evidence_status "$rpc_output" || true; fi
        fi
    done
    echo
}

edit_smartnode_setting() {
    local user="$1" field="$2" value="$3" home conf tmp backup active old_port other other_home other_conf
    [[ " ${EXISTING_USERS[*]} " == *" $user "* ]] || { warn "Smartnode is not managed by this installer."; return 1; }
    home="$(getent passwd "$user" 2>/dev/null | cut -d: -f6 || true)"
    [[ -n "$home" ]] || { warn "Smartnode home unavailable."; return 1; }
    conf="$home/$CONF_DIR_NAME/$CONF_FILE"
    [[ -f "$conf" && ! -L "$conf" ]] || { warn "Smartnode config unavailable."; return 1; }
    case "$field" in
        smartnodeblsprivkey)
            [[ "$value" =~ ^[[:xdigit:]]{64}$ ]] || { warn "BLS key must be 64 hex characters."; return 1; }
            ;;
        rpcport)
            valid_port "$value" || { warn "Invalid RPC port."; return 1; }
            old_port="$(sed -n 's/^rpcport=//p' "$conf" | head -n1)"
            if [[ "$value" != "$old_port" ]] && ! port_is_available "$value"; then
                warn "RPC port already in use or reserved."
                return 1
            fi
            ;;
        externalip)
            [[ -n "$value" ]] || { warn "External IP is required."; return 1; }
            if [[ "$value" == *:* ]]; then
                [[ "$value" =~ ^[0-9A-Fa-f:]+$ ]] || { warn "Invalid IPv6 address."; return 1; }
            else
                [[ "$value" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { warn "Invalid IPv4 address."; return 1; }
            fi
            for other in "${EXISTING_USERS[@]}"; do
                [[ "$other" != "$user" ]] || continue
                other_home="$(getent passwd "$other" 2>/dev/null | cut -d: -f6 || true)"
                [[ -n "$other_home" ]] || continue
                other_conf="$other_home/$CONF_DIR_NAME/$CONF_FILE"
                [[ -f "$other_conf" ]] || continue
                if grep -qxF "externalip=$(format_external_endpoint "$value" "$DEFAULT_P2P_PORT")" "$other_conf"; then
                    warn "IP already assigned to Smartnode $other."
                    return 1
                fi
            done
            ;;
        *) warn "Unsupported setting."; return 1 ;;
    esac

    umask 077
    tmp="$(mktemp "$home/$CONF_DIR_NAME/.yerbas-edit.XXXXXXXX")" || return 1
    backup="$(mktemp "$conf.bak.XXXXXXXX")" || { rm -f "$tmp"; return 1; }
    if ! cp -p -- "$conf" "$backup"; then rm -f "$tmp" "$backup"; return 1; fi
    if [[ "$field" == externalip ]]; then
        awk '!/^(bind|externalip)=/' "$conf" >"$tmp"
        printf 'bind=%s\nexternalip=%s\n' "$(format_bind_address "$value")" "$(format_external_endpoint "$value" "$DEFAULT_P2P_PORT")" >>"$tmp"
    else
        awk -v key="$field" '$0 !~ ("^" key "=") {print}' "$conf" >"$tmp"
        printf '%s=%s\n' "$field" "$value" >>"$tmp"
    fi
    chown --reference="$conf" "$tmp" || { rm -f "$tmp"; return 1; }
    chmod 0600 "$tmp" || { rm -f "$tmp"; return 1; }
    mv -f -- "$tmp" "$conf" || return 1
    info "Updated $user; configuration backup: $backup"
    active="$(systemctl is-active "yerbasd@$user" 2>/dev/null || true)"
    if [[ "$active" != active ]]; then
        info "$user is not running; changes take effect at next start."
        return 0
    fi
    info "Restarting only yerbasd@$user..."
    if systemctl restart "yerbasd@$user" && systemctl is-active --quiet "yerbasd@$user"; then
        info "$user restarted successfully."
        return 0
    fi
    warn "Restart failed. Restoring the previous configuration for $user."
    cp -p -- "$backup" "$conf" || { warn "Restore failed; manual recovery needed from $backup."; return 1; }
    systemctl restart "yerbasd@$user" || warn "Restored config, but $user did not restart."
    return 1
}

edit_existing_smartnode() {
    local choice user field value i
    if (( ${#EXISTING_USERS[@]} == 0 )); then info "No Smartnodes available to edit."; return 0; fi
    echo
    echo "Select Smartnode:"
    for i in "${!EXISTING_USERS[@]}"; do printf '  %d) %s\n' "$((i+1))" "${EXISTING_USERS[i]}"; done
    read -r -p "Smartnode number (Enter to cancel): " choice
    [[ -n "$choice" ]] || return 0
    [[ "$choice" =~ ^[1-9][0-9]*$ ]] && (( choice <= ${#EXISTING_USERS[@]} )) || { warn "Invalid selection."; return 0; }
    user="${EXISTING_USERS[choice-1]}"
    echo "Editing $user:"
    echo "  1) Change external IP"
    echo "  2) Change BLS private key"
    echo "  3) Change RPC port"
    echo "  4) Cancel"
    read -r -p "Selection [4]: " choice
    case "${choice:-4}" in
        1) field=externalip; value="$(select_server_ip "$user")" || return 0 ;;
        2) field=smartnodeblsprivkey; read -r -s -p "New BLS key (hidden): " value; echo ;;
        3) field=rpcport; read -r -p "New RPC port: " value ;;
        4) return 0 ;;
        *) warn "Invalid selection."; return 0 ;;
    esac
    if prompt_yes_no "Save change for $user and restart it if running?" "N"; then
        edit_smartnode_setting "$user" "$field" "$value" || warn "Edit failed; check service logs and backup."
    else
        info "Edit cancelled; no changes made."
    fi
    unset value
}


smartnode_expected_home() { printf '/home/%s\n' "$1"; }

remove_existing_smartnode() {
    local choice user home conf mode confirmation expected backup tmp line
    local i
    local -a updated_users=()
    if (( ${#EXISTING_USERS[@]} == 0 )); then
        info "No installed Smartnodes available to remove."
        return 0
    fi

    echo
    echo "Select Smartnode to remove:"
    for i in "${!EXISTING_USERS[@]}"; do
        printf '  %d) %s\n' "$((i + 1))" "${EXISTING_USERS[i]}"
    done
    read -r -p "Smartnode number (Enter to cancel): " choice || return 0
    [[ -n "$choice" ]] || return 0
    if [[ ! "$choice" =~ ^[1-9][0-9]*$ ]] || (( choice > ${#EXISTING_USERS[@]} )); then
        warn "Invalid Smartnode selection."
        return 0
    fi
    user="${EXISTING_USERS[choice-1]}"
    valid_username "$user" || { warn "Invalid Smartnode username."; return 1; }
    home="$(getent passwd "$user" 2>/dev/null | cut -d: -f6 || true)"
    if [[ "$home" != "$(smartnode_expected_home "$user")" || ! -d "$home" || -L "$home" ]]; then
        warn "Unexpected home directory for $user. Refusing removal."
        return 1
    fi
    conf="$home/$CONF_DIR_NAME/$CONF_FILE"
    if [[ ! -f "$conf" || -L "$conf" ]]; then
        warn "Expected Smartnode configuration missing or is a symlink. Refusing removal."
        return 1
    fi
    # Installed nodes can be discovered from /home/*/.yerbascore/yerbas.conf
    # even when older installations never populated users. Do not require a
    # registry entry for a node already verified by discovery and home checks.
    if [[ ! -f "$USERS_FILE" ]] || ! grep -qxF "$user" "$USERS_FILE"; then
        warn "$user was discovered from its configuration, but is absent from the managed-users file."
        warn "Removal will still require selecting this node and typing its exact confirmation."
    fi

    echo
    echo "Removing Smartnode: $user"
    echo "  1) Disable and unregister; keep the Linux account and data"
    echo "  2) Permanently delete the node, its Linux account and all home data"
    echo "  3) Cancel"
    read -r -p "Selection [3]: " mode || return 0
    case "${mode:-3}" in
        1)
            expected="REMOVE $user"
            backup="$conf.removed.$(date -u +%Y%m%dT%H%M%SZ).$"
            [[ ! -e "$backup" ]] || { warn "Backup target already exists."; return 1; }
            ;;
        2) expected="DELETE $user"; backup="" ;;
        3) return 0 ;;
        *) warn "Invalid removal option."; return 0 ;;
    esac

    warn "Only $user will be affected; other Smartnodes and shared Yerbas binaries are untouched."
    if [[ "$mode" == 2 ]]; then
        warn "PERMANENT: /home/$user, its BLS key, wallet and blockchain data, and Linux user will be deleted."
        warn "Back up any BLS key required for on-chain ProTx separately before proceeding."
    else
        info "Blockchain data and account stay intact; config is renamed to avoid rediscovery."
    fi
    read -r -p "Type '$expected' to confirm: " confirmation || return 0
    if [[ "$confirmation" != "$expected" ]]; then
        info "Removal cancelled."
        return 0
    fi

    if ! systemctl disable --now "yerbasd@$user.service"; then
        warn "Could not disable/stop yerbasd@$user. Removal aborted."
        return 1
    fi
    if systemctl is-active --quiet "yerbasd@$user.service"; then
        warn "Service is still running. Removal aborted."
        return 1
    fi

    if [[ "$mode" == 1 ]]; then
        if ! mv -n -- "$conf" "$backup"; then
            warn "Unable to preserve config; registration remains unchanged."
            return 1
        fi
        info "Preserved configuration: $backup"
    else
        if ! userdel -r "$user"; then
            warn "Linux account removal failed; inspect its home before retrying."
            return 1
        fi
    fi

    tmp="$(mktemp "$STATE_DIR/.users.XXXXXXXX")" || { warn "Cannot update users registry."; return 1; }
    chmod 0600 "$tmp"
    if [[ -f "$USERS_FILE" ]]; then
        grep -vxF "$user" "$USERS_FILE" >"$tmp" || true
    fi
    if ! mv -f -- "$tmp" "$USERS_FILE"; then
        rm -f "$tmp"
        warn "Cannot save users registry; manual reconciliation required."
        return 1
    fi

    updated_users=()
    for line in "${EXISTING_USERS[@]}"; do
        [[ "$line" == "$user" ]] || updated_users+=("$line")
    done
    EXISTING_USERS=("${updated_users[@]}")
    updated_users=()
    for line in "${CONFIGURED_USERS[@]}"; do
        [[ "$line" == "$user" ]] || updated_users+=("$line")
    done
    CONFIGURED_USERS=("${updated_users[@]}")
    info "Smartnode $user removed from management. Other nodes unchanged."
}

increase_swap() {
    local free_bytes current_bytes current_gb add_gb size_bytes
    local swapfile="" index=1 fstab="${YERBAS_FSTAB:-/etc/fstab}"
    local prefix="${YERBAS_EXTRA_SWAP_PREFIX:-/swapfile.yerbas-extra}"
    current_bytes="$(swapon --show=SIZE --bytes --noheadings 2>/dev/null | awk '{sum += $1} END {print sum + 0}')"
    current_gb=$(( (current_bytes + 1073741823) / 1073741824 ))
    free_bytes="$(df -B1 --output=avail / | tail -n1 | tr -d ' ')"
    [[ "$free_bytes" =~ ^[0-9]+$ ]] || { warn "Cannot determine available disk space."; return 1; }
    echo
    echo "Current active swap: $current_gb GiB"
    echo "Available disk space: $((free_bytes / 1073741824)) GiB"
    echo "Add swap without disabling or resizing any existing swap."
    read -r -p "Additional swap in GiB (Enter to cancel): " add_gb || return 0
    [[ -n "$add_gb" ]] || return 0
    if [[ ! "$add_gb" =~ ^[1-9][0-9]{0,3}$ ]]; then
        warn "Enter a positive whole number of GiB (maximum 9999)."
        return 0
    fi
    size_bytes=$((add_gb * 1073741824))
    if (( size_bytes + 1073741824 > free_bytes )); then
        warn "Insufficient disk space: at least 1 GiB must remain free."
        return 0
    fi
    while :; do
        swapfile="$prefix-$index"
        [[ ! -e "$swapfile" && ! -L "$swapfile" ]] && break
        index=$((index + 1))
        (( index < 1000 )) || { warn "No available managed swapfile path."; return 1; }
    done
    echo "New swapfile: $swapfile ($add_gb GiB)"
    if ! prompt_yes_no "Create and enable this additional swapfile?" "N"; then
        info "Swap increase cancelled."
        return 0
    fi
    # Exclusive creation: never overwrite existing swap.
    if ! (umask 077; set -o noclobber; : >"$swapfile"); then
        warn "Cannot create swapfile safely."
        return 1
    fi
    if ! fallocate -l "$add_gb"G "$swapfile" || ! chmod 0600 "$swapfile" || ! mkswap "$swapfile" >/dev/null || ! swapon "$swapfile"; then
        rm -f -- "$swapfile"
        warn "Swap creation/activation failed; existing swap was untouched."
        return 1
    fi
    if ! printf '%s none swap sw 0 0\n' "$swapfile" >>"$fstab"; then
        swapoff "$swapfile" || true
        rm -f -- "$swapfile"
        warn "Could not save swap persistence; new swap was rolled back."
        return 1
    fi
    info "Added $add_gb GiB of swap at $swapfile without disabling existing swap."
}


# Existing synced 4.0.1.4 nodes must not prune before evidence migration.
prune_history_present() {
    local data="$1" dir
    for dir in blocks chainstate indexes evodb llmq; do
        if [[ -d "$data/$dir" ]] && [[ -n "$(find "$data/$dir" -mindepth 1 -print -quit 2>/dev/null)" ]]; then return 0; fi
    done
    compgen -G "$data/blk*.dat" >/dev/null || compgen -G "$data/rev*.dat" >/dev/null
}

# Resolve the daemon that systemd will launch for this specific Smartnode.
# Never infer its version from /opt/yerbas/current: an instance may override
# ExecStart to use a different Core release, as with mixed 4.0.1.4/4.0.1.6 hosts.
node_core_binary() {
    local user="$1" start configured resolved
    start="$(systemctl show "yerbasd@$user.service" -p ExecStart --value 2>/dev/null)" || return 1
    [[ "$start" =~ path=([^\;\ \}]+) ]] || return 1
    configured="${BASH_REMATCH[1]}"
    [[ "$configured" == /opt/yerbas/*/yerbasd || "$configured" == /opt/yerbas/releases/*/yerbasd ]] || return 1
    resolved="$(readlink -f -- "$configured" 2>/dev/null)" || return 1
    [[ "$resolved" == /opt/yerbas/releases/*/yerbasd && -x "$resolved" ]] || return 1
    printf '%s\n' "$resolved"
}

node_core_version() {
    local binary="$1" version
    version="$("$binary" --version 2>/dev/null | head -n1)" || return 1
    [[ "$version" =~ version[[:space:]]v?([0-9]+[.][0-9]+[.][0-9]+[.][0-9]+)($|[-+]) ]] || return 1
    printf '%s\n' "${BASH_REMATCH[1]}"
}

# Require an unambiguous, verified four-part Core version no older than 4.0.1.6.
core_supports_pruning() {
    local version="$1"
    [[ "$version" =~ ^[0-9]+[.][0-9]+[.][0-9]+[.][0-9]+$ ]] || return 1
    [[ "$(printf '%s\n' 4.0.1.6 "$version" | LC_ALL=C sort -V | head -n1)" == 4.0.1.6 ]]
}

# Read the minimum from the selected daemon, not a possibly older shared release.
core_prune_minimum_mib() {
    local binary="$1" help_text
    [[ -x "$binary" ]] || return 1
    help_text="$("$binary" -help 2>/dev/null)" || return 1
    if [[ "$help_text" =~ \>([0-9]+)[[:space:]]*= ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
    fi
    return 1
}

configure_smartnode_pruning() {
    local choice user home data conf amount active tmp backup current i has_history=0 confirmation core_min core_bin core_ver
    echo "Blockchain pruning — per Smartnode"
    echo "Only the selected node may be stopped with confirmation; it restarts after the change if previously running."
    if (( ${#EXISTING_USERS[@]} == 0 )); then info "No Smartnodes found."; return 0; fi
    for i in "${!EXISTING_USERS[@]}"; do
        user="${EXISTING_USERS[i]}"
        home="$(getent passwd "$user" 2>/dev/null | cut -d: -f6 || true)"
        current="unknown"
        if [[ -n "$home" && -f "$home/$CONF_DIR_NAME/$CONF_FILE" ]]; then
            current="$(sed -n 's/^[[:space:]]*prune[[:space:]]*=[[:space:]]*//p' "$home/$CONF_DIR_NAME/$CONF_FILE" | tail -n1)"
            current="${current:-0}"
        fi
        printf '  %d) %s (prune=%s)\n' "$((i+1))" "$user" "$current"
    done
    read -r -p "Smartnode to configure (Enter to cancel): " choice || return 0
    [[ -n "$choice" ]] || return 0
    if [[ ! "$choice" =~ ^[1-9][0-9]*$ ]] || (( choice > ${#EXISTING_USERS[@]} )); then warn "Invalid selection."; return 0; fi
    user="${EXISTING_USERS[choice-1]}"
    home="$(getent passwd "$user" 2>/dev/null | cut -d: -f6 || true)"
    [[ -n "$home" ]] || { warn "Missing Smartnode home."; return 0; }
    data="$home/$CONF_DIR_NAME"
    conf="$data/$CONF_FILE"
    [[ -f "$conf" && ! -L "$conf" ]] || { warn "Missing regular config; refusing."; return 0; }
    if ! core_bin="$(node_core_binary "$user")" || ! core_ver="$(node_core_version "$core_bin")"; then
        warn "Cannot verify $user service's Core binary; refusing to configure pruning."
        return 0
    fi
    if ! core_supports_pruning "$core_ver"; then
        warn "$user runs Core $core_ver; pruning migration requires verified Core 4.0.1.6 or newer."
        return 0
    fi
    current="$(sed -n 's/^[[:space:]]*prune[[:space:]]*=[[:space:]]*//p' "$conf" | tail -n1)"
    current="${current:-0}"
    [[ "$current" =~ ^[0-9]{1,8}$ ]] || { warn "Invalid current pruning setting; refusing."; return 0; }
    if prune_history_present "$data"; then
        has_history=1
        if [[ "$current" == 0 ]]; then
            warn "Existing archival blockchain detected. Core must verify historical evidence before first pruning."
            warn "Back up blockchain and operator keys before starting migration."
            if ! read -r -p "Type MIGRATE $user to authorize archival migration (Enter to cancel): " confirmation ||
                [[ "$confirmation" != "MIGRATE $user" ]]; then
                info "Archival migration cancelled; no changes made."
                return 0
            fi
        else
            warn "Existing pruned node: changing the target retains pruning and does not restore deleted blocks."
            if ! read -r -p "Type RESIZE $user to authorize changing its pruning target (Enter to cancel): " confirmation ||
                [[ "$confirmation" != "RESIZE $user" ]]; then
                info "Prune target update cancelled; no changes made."
                return 0
            fi
        fi
    fi
    active="$(systemctl is-active "yerbasd@$user" 2>/dev/null || true)"
    if ! core_min="$(core_prune_minimum_mib "$core_bin")" || [[ ! "$core_min" =~ ^[1-9][0-9]{0,7}$ ]]; then
        warn "Could not verify installed Core's pruning minimum; refusing to change configuration."
        return 0
    fi
    echo "Pruning target controls blk/rev files only, not index, chainstate, or evidence."
    echo "$user Core $core_ver minimum: ${core_min} MiB; requested default: 256 MiB."
    while true; do
        read -r -p "Target MiB [256] (Enter accepts default, q cancels): " amount || return 0
        [[ "$amount" == q || "$amount" == Q ]] && { info "Cancelled."; return 0; }
        amount="${amount:-256}"
        if [[ "$amount" =~ ^[1-9][0-9]{0,7}$ ]] && (( 10#$amount >= 10#$core_min )); then
            break
        fi
        warn "Target unsupported or invalid. Installed Core minimum is ${core_min} MiB; enter a supported value or q to cancel."
    done
    if [[ "$amount" == "$current" ]]; then
        info "Target unchanged (prune=$current); no service or configuration changed."
        return 0
    fi
    prompt_yes_no "Set prune=$amount for $user only?" "N" || { info "Cancelled."; return 0; }
    # Stop only the selected instance after all configuration decisions have been
    # made; do not interrupt other Smartnodes or restart this node implicitly.
    if [[ "$(systemctl is-active "yerbasd@$user" 2>/dev/null || true)" == active ]]; then
        warn "$user is running. Only this Smartnode will be stopped; other Smartnodes stay online."
        if ! prompt_yes_no "Stop $user to configure pruning, then automatically start it again?" "N"; then
            info "Cancelled. No service or configuration changed."
            return 0
        fi
        if ! systemctl stop "yerbasd@$user"; then
            warn "Could not stop $user; configuration unchanged."
            return 0
        fi
    fi
    if [[ "$(systemctl is-active "yerbasd@$user" 2>/dev/null || true)" == active ]] || pgrep -u "$user" -x yerbasd >/dev/null 2>&1; then
        warn "$user is still running or restarting; configuration unchanged."
        return 0
    fi
    if (( has_history == 0 )) && prune_history_present "$data"; then
        warn "Historical data appeared during confirmation; refusing."
        return 0
    fi
    if (( has_history == 1 )) && ! prune_history_present "$data"; then
        warn "Historical data disappeared during confirmation; refusing."
        return 0
    fi
    umask 077
    tmp="$(mktemp "$data/.yerbas-prune.XXXXXXXX")" || return 1
    backup="$(mktemp "$conf.prune-backup.XXXXXXXX")" || { rm -f -- "$tmp"; return 1; }
    cp -p -- "$conf" "$backup" || { rm -f -- "$tmp" "$backup"; return 1; }
    chmod 0600 "$backup" || { rm -f -- "$tmp" "$backup"; return 1; }
    # Remove the legacy experimental 4.0.1.6 heading when rewriting pruning
    # settings. Keep unrelated comments, credentials, and configuration intact.
    awk '!/^[[:space:]]*(prune|txindex)[[:space:]]*=/ &&
         !/^[[:space:]]*#[[:space:]]*Experimental Yerbas Core 4[.]0[.]1[.]6 pruning[[:space:]]*$/' "$conf" > "$tmp"
    printf 'txindex=0\nprune=%s\n' "$amount" >> "$tmp"
    chown --reference="$conf" "$tmp"
    chmod 0600 "$tmp"
    mv -f -- "$tmp" "$conf"
    info "Configured txindex=0 and prune=$amount for $user. Backup: $backup."
    if [[ "$active" == active ]]; then
        info "Starting $user automatically (only this Smartnode)."
        if ! systemctl start "yerbasd@$user"; then
            warn "START FAILED for $user. Configuration saved but service remains stopped."
            warn "Inspect: journalctl -u yerbasd@$user.service -n 100 --no-pager"
            return 1
        fi
        info "Start command completed for $user; Core may still be loading or verifying pruning evidence."
        info "Do not stop/restart $user or delete block files while evidence verification runs."
    else
        info "$user was already stopped; leaving it stopped. Start manually with: systemctl start yerbasd@$user"
    fi
    info "At first startup, Core MUST finish verified historical evidence migration before pruning; do not interrupt or delete block files."
}

# Choose an already staged Core binary for only one systemd Smartnode instance.
# Existing overrides are never overwritten; services are never auto-started.
configure_smartnode_core_release() {
    local choice user target version current_binary current_version dropdir dropin tmp confirmation i service
    local -a releases=()
    echo "Select staged Yerbas Core release for one Smartnode"
    for i in "${!EXISTING_USERS[@]}"; do
        printf '  %d) %s\n' "$((i+1))" "${EXISTING_USERS[i]}"
    done
    read -r -p "Smartnode (Enter cancels): " choice || return 0
    [[ -n "$choice" ]] || return 0
    if [[ ! "$choice" =~ ^[1-9][0-9]*$ ]] || (( choice > ${#EXISTING_USERS[@]} )); then
        warn "Invalid selection."; return 0
    fi
    user="${EXISTING_USERS[choice-1]}"
    current_binary="$(node_core_binary "$user")" || { warn "Cannot verify current binary."; return 0; }
    current_version="$(node_core_version "$current_binary")" || { warn "Cannot verify Core version."; return 0; }
    dropdir="$SYSTEMD_INSTANCE_DIR/yerbasd@$user.service.d"
    dropin="$dropdir/override.conf"
    if [[ -e "$dropin" || -L "$dropin" ]]; then
        warn "Existing override.conf for $user is preserved; refusing to overwrite."
        return 0
    fi
    for target in "$RELEASES_DIR"/*; do
        [[ -d "$target" && ! -L "$target" && -x "$target/yerbasd" && -x "$target/yerbas-cli" ]] || continue
        # Reject whitespace, control characters, and separators in systemd paths.
        [[ "${target##*/}" =~ ^[a-zA-Z0-9._-]+$ ]] || continue
        [[ "$(readlink -f -- "$target")" == "$target" ]] || continue
        [[ "$(stat -c %u -- "$target")" == 0 ]] || continue
        node_core_version "$target/yerbasd" >/dev/null || continue
        releases+=("$target")
    done
    if (( ${#releases[@]} == 0 )); then warn "No staged Core releases found."; return 0; fi
    echo "Current $user Core: $current_version"
    for i in "${!releases[@]}"; do
        target="${releases[i]}"
        printf '  %d) %s (%s)\n' "$((i+1))" "${target##*/}" "$(node_core_version "$target/yerbasd")"
    done
    read -r -p "Release (Enter cancels): " choice || return 0
    [[ -n "$choice" ]] || return 0
    if [[ ! "$choice" =~ ^[1-9][0-9]*$ ]] || (( choice > ${#releases[@]} )); then
        warn "Invalid release selection."; return 0
    fi
    target="${releases[choice-1]}"
    [[ "${target##*/}" =~ ^[a-zA-Z0-9._-]+$ ]] || { warn "Unsafe release name."; return 0; }
    version="$(node_core_version "$target/yerbasd")" || return 0
    if [[ "$version" != "$current_version" &&
          "$(printf '%s\n' "$version" "$current_version" | LC_ALL=C sort -V | head -n1)" == "$version" ]]; then
        warn "Downgrade refused: $current_version -> $version."; return 0
    fi
    [[ "$target/yerbasd" != "$current_binary" ]] || { info "Already using that release."; return 0; }
    echo "Only $user will be stopped. Other nodes and $CURRENT_LINK stay unchanged."
    if ! read -r -p "Type SWITCH $user to proceed: " confirmation ||
       [[ "$confirmation" != "SWITCH $user" ]]; then
        info "Cancelled."; return 0
    fi
    service="yerbasd@$user.service"
    if [[ "$(systemctl is-active "$service" 2>/dev/null || true)" == active ]]; then
        systemctl stop "$service" || { warn "Stop failed; no change."; return 0; }
    fi
    if [[ "$(systemctl is-active "$service" 2>/dev/null || true)" == active ]] ||
        pgrep -u "$user" -x yerbasd >/dev/null 2>&1; then
        warn "Node still running; no change."; return 0
    fi
    if [[ -e "$dropin" || -L "$dropin" || ! -x "$target/yerbasd" || ! -x "$target/yerbas-cli" ]]; then
        warn "Release or override changed; no change."; return 0
    fi
    install -d -m 0755 "$dropdir"
    tmp="$(mktemp "$dropdir/.override.XXXXXXXX")" || return 1
    {
        printf '[Service]\nWorkingDirectory=%s\n' "$target"
        printf 'ExecStart=\nExecStart=%s/yerbasd -daemon -datadir=/home/%s/.yerbascore\n' "$target" "$user"
        printf 'ExecStop=\nExecStop=%s/yerbas-cli -datadir=/home/%s/.yerbascore stop\n' "$target" "$user"
    } > "$tmp"
    chmod 0644 "$tmp"
    # Hard-link creation is atomic and fails if the destination already exists.
    # Unlike mv, it cannot replace another admin's override in a race.
    if ! ln -- "$tmp" "$dropin"; then
        rm -f -- "$tmp"
        warn "Instance override already exists or cannot be created; refusing."
        return 0
    fi
    rm -f -- "$tmp"
    if ! systemctl daemon-reload; then
        warn "systemd reload failed; $user remains stopped for inspection."
        return 1
    fi
    if [[ "$(node_core_binary "$user" 2>/dev/null || true)" != "$target/yerbasd" ]]; then
        warn "Effective executable mismatch; $user remains stopped."; return 1
    fi
    info "$user assigned Core $version and remains stopped for inspection."
    info "Inspect: systemctl cat $service"
    info "Start manually: systemctl start $service"
}

release_is_older_than_installed() {
    local installed_version latest_version
    # Restrict comparisons to known four-part Yerbas versions. Unknown labels
    # are not silently reinterpreted as version numbers.
    [[ "${INSTALLED_RELEASE:-}" =~ ^v?([0-9]+[.][0-9]+[.][0-9]+[.][0-9]+)($|[-+]) ]] || return 1
    installed_version="${BASH_REMATCH[1]}"
    [[ "${RELEASE_TAG:-}" =~ ^v?([0-9]+[.][0-9]+[.][0-9]+[.][0-9]+)($|[-+]) ]] || return 1
    latest_version="${BASH_REMATCH[1]}"
    [[ "$installed_version" != "$latest_version" ]] || return 1
    [[ "$(printf '%s\n' "$latest_version" "$installed_version" | LC_ALL=C sort -V | head -n1)" == "$latest_version" ]]
}

maintenance_menu() {
    local choice
    ADDITIONAL_USERS=0
    RUN_WALLET_UPDATE=0
    RUN_NETWORK_UPDATE=0
    echo
    echo "=================================================="
    echo "             Existing Installation"
    echo "=================================================="
    echo "Installed Yerbas wallet: ${INSTALLED_RELEASE:-unknown}"
    echo "Latest compatible release: $RELEASE_TAG"
    echo
    echo "  1) Add Smartnode"
    if release_is_older_than_installed; then
        echo "  2) Update Smartnodes (blocked: stable release older than installed)"
    elif [[ -n "$INSTALLED_RELEASE" && "$INSTALLED_RELEASE" == "$RELEASE_TAG" ]] && ! legacy_migration_needed; then
        echo "  2) Update Smartnodes (already current)"
    else
        echo "  2) Update Smartnodes"
    fi
    echo "  3) Update/add IPv4 or IPv6 address"
    echo "  4) Display Current Smartnodes' status"
    echo "  5) Edit Smartnode"
    echo "  6) Remove Smartnode"
    echo "  7) Increase swap"
    echo "  8) Configure blockchain pruning"
    echo "  9) Exit (no changes)"
    while true; do
        read -r -p "Selection [9]: " choice
        choice="${choice:-9}"
        case "$choice" in
            1) ADDITIONAL_USERS=1; break ;;
            2)
                if release_is_older_than_installed; then
                    warn "Refusing to downgrade installed $INSTALLED_RELEASE to older stable $RELEASE_TAG."
                    continue
                fi
                if [[ -n "$INSTALLED_RELEASE" && "$INSTALLED_RELEASE" == "$RELEASE_TAG" ]] && ! legacy_migration_needed; then
                    info "Yerbas wallet is already current ($RELEASE_TAG). No update needed."
                    continue
                fi
                RUN_WALLET_UPDATE=1
                break
                ;;
            3) RUN_NETWORK_UPDATE=1; break ;;
            4) display_smartnode_statuses ;;
            5) edit_existing_smartnode ;;
            6) remove_existing_smartnode ;;
            7) increase_swap ;;
            8) configure_smartnode_pruning ;;
            9) info "No maintenance changes selected."; break ;;
            *) echo "Enter 1 through 9." ;;
        esac
    done
}

github_latest_json() { curl -fsSL --retry 3 "https://api.github.com/repos/$1/releases/latest"; }
asset_url() { local json="$1" regex="$2"; jq -er --arg regex "$regex" '.assets[] | select(.name | test($regex; "i")) | .browser_download_url' <<<"$json" | head -n1; }

resolve_wallet_release() {
    local release_json wallet_regex available_assets
    info "Resolving latest Yerbas release..."
    release_json="$(github_latest_json "$YERB_REPO")" || die "Unable to query latest Yerbas release."
    RELEASE_TAG="$(jq -er '.tag_name' <<<"$release_json")" || die "Latest Yerbas release does not contain a valid tag."
    case "$ARCH:$UBUNTU_VERSION" in
        x86_64:22.04) wallet_regex='^yerbas-ubuntu-22\.04-x86-release-[0-9]+(\.[0-9]+)*\.(tar\.gz|tgz)$' ;;
        x86_64:24.04) wallet_regex='^yerbas-ubuntu-24\.04-x86-release-[0-9]+(\.[0-9]+)*\.(tar\.gz|tgz)$' ;;
        x86_64:26.04) wallet_regex='^yerbas-ubuntu-26\.04-x86-release-[0-9]+(\.[0-9]+)*\.(tar\.gz|tgz)$' ;;
        aarch64:22.04) wallet_regex='^yerbas-ubuntu-22\.04-arm64-release-[0-9]+(\.[0-9]+)*\.(tar\.gz|tgz)$' ;;
        aarch64:24.04) wallet_regex='^yerbas-ubuntu-24\.04-arm64-release-[0-9]+(\.[0-9]+)*\.(tar\.gz|tgz)$' ;;
        aarch64:26.04) wallet_regex='^yerbas-ubuntu-26\.04-arm64-release-[0-9]+(\.[0-9]+)*\.(tar\.gz|tgz)$' ;;
        *) die "No release matcher for Ubuntu $UBUNTU_VERSION on $ARCH." ;;
    esac
    WALLET_URL="$(asset_url "$release_json" "$wallet_regex" || true)"
    if [[ -z "$WALLET_URL" ]]; then available_assets="$(jq -r '.assets[].name' <<<"$release_json")"; { echo "Available assets in release $RELEASE_TAG:"; sed 's/^/  - /' <<<"$available_assets"; } | tee -a "$LOG_FILE" >&2; die "No compatible Yerbas wallet archive for Ubuntu $UBUNTU_VERSION on $ARCH."; fi
    info "Latest wallet release: $RELEASE_TAG"
    info "Selected wallet archive: ${WALLET_URL##*/}"
}

resolve_bootstrap_release() {
    local bootstrap_json
    bootstrap_json="$(github_latest_json "$BOOTSTRAP_REPO")" || die "Unable to query latest bootstrap release."
    BOOTSTRAP_URL="$(asset_url "$bootstrap_json" '^bootstrap\.zip$')" || true
    BOOTSTRAP_SIZE="$(jq -er '.assets[] | select(.name | ascii_downcase == "bootstrap.zip") | .size' <<<"$bootstrap_json" | head -n1)" || BOOTSTRAP_SIZE=0
    POWCACHE_URL="$(asset_url "$bootstrap_json" 'powcache\.dat$')" || true
}

resolve_release() {
    resolve_wallet_release
    resolve_bootstrap_release
}

installed_wallet_release() {
    local active_release=""
    # Prefer the active binary link over potentially stale state metadata.
    if [[ -L "$CURRENT_LINK" ]]; then
        active_release="$(readlink -f "$CURRENT_LINK" 2>/dev/null || true)"
        if [[ -n "$active_release" && -x "$active_release/$DAEMON" ]]; then
            basename "$active_release"
            return 0
        fi
    fi
    if [[ -x "$CURRENT_LINK/$DAEMON" && -s "$STATE_DIR/current-version" ]]; then
        cat "$STATE_DIR/current-version"
        return 0
    fi
    return 1
}

prompt_wallet_update_if_needed() {
    INSTALLED_RELEASE="$(installed_wallet_release || true)"
    if [[ -n "$INSTALLED_RELEASE" && "$INSTALLED_RELEASE" == "$RELEASE_TAG" ]] && ! legacy_migration_needed; then
        info "Yerbas wallet is already current ($RELEASE_TAG). Skipping update prompt."
        RUN_WALLET_UPDATE=0
    else
        info "Installed Yerbas wallet: ${INSTALLED_RELEASE:-unknown}; latest release: $RELEASE_TAG."
        if prompt_yes_no "Update existing Smartnodes to Yerbas $RELEASE_TAG?" "N"; then
            RUN_WALLET_UPDATE=1
        else
            RUN_WALLET_UPDATE=0
        fi
    fi
}

service_users() { { systemctl list-unit-files 'yerbasd@*.service' --no-legend 2>/dev/null || true; } | awk '{print $1}' | sed -n 's/^yerbasd@\(.*\)\.service$/\1/p' | sort -u; return 0; }

stop_all_nodes() { local user; while read -r user; do [[ -n "$user" ]] || continue; systemctl stop "yerbasd@$user" || true; done < <(service_users); }

install_shared_release() {
    local release_dir="$RELEASES_DIR/$RELEASE_TAG" temp archive binary_dir previous=""
    if [[ -L "$CURRENT_LINK" ]]; then previous="$(readlink -f "$CURRENT_LINK" || true)"; fi
    if [[ -x "$release_dir/$DAEMON" ]]; then info "Release $RELEASE_TAG is already installed."; else
        temp="$(mktemp -d)"; archive="$temp/yerbas.tar.gz"
        info "Downloading Yerbas $RELEASE_TAG..."
        curl -fL --retry 3 "$WALLET_URL" -o "$archive"
        tar -tzf "$archive" >/dev/null || die "Wallet archive validation failed."
        tar -xzf "$archive" -C "$temp"
        binary_dir="$(find "$temp" -type f -name "$DAEMON" -printf '%h\n' | head -n1)"
        [[ -n "$binary_dir" ]] || die "$DAEMON was not found in the archive."
        install -d -m 0755 "$release_dir"
        cp -a "$binary_dir"/. "$release_dir"/
        chmod 0755 "$release_dir/$DAEMON" "$release_dir/$CLI"
        [[ -f "$release_dir/$TX" ]] && chmod 0755 "$release_dir/$TX"
        rm -rf "$temp"
    fi
    ln -sfn "$release_dir" "$CURRENT_LINK"
    ln -sfn "$CURRENT_LINK/$DAEMON" /usr/local/bin/$DAEMON
    ln -sfn "$CURRENT_LINK/$CLI" /usr/local/bin/$CLI
    [[ -f "$CURRENT_LINK/$TX" ]] && ln -sfn "$CURRENT_LINK/$TX" /usr/local/bin/$TX
    echo "$previous" > "$STATE_DIR/previous-release"
    echo "$RELEASE_TAG" > "$STATE_DIR/current-version"
}

install_boot_status_reporting() {
    # Inline assets preserve the supported single-file installer workflow.
    install -d -m 0755 /usr/local/sbin /etc/systemd/system /etc/update-motd.d
    cat >/usr/local/sbin/yerbas-boot-status <<'BOOT_STATUS_SCRIPT'
#!/usr/bin/env bash
set -Eeuo pipefail
users_file=/var/lib/yerbas-installer/users
report_dir=/run/yerbas-smartnodes
report=$report_dir/status
cli=/opt/yerbas/current/yerbas-cli
mode="${1:-snapshot}"
case "$mode" in
    snapshot) rpc_timeout=8 ;;
    --live) rpc_timeout=2 ;;
    *) echo "Usage: yerbas-boot-status [--live]" >&2; exit 2 ;;
esac

generate_report() {
    if [[ "$mode" == "--live" ]]; then
        printf 'Yerbas Smartnode status at SSH login\n'
    else
        printf 'Yerbas Smartnode status after server startup\n'
    fi
    printf 'Checked: %s\n' "$(date -Is)"
    printf '%s\n' '--------------------------------------------------'
    if [[ ! -s "$users_file" ]]; then
        echo 'No registered Smartnodes found.'
    else
        while IFS= read -r user; do
            [[ "$user" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || continue
            service="$(systemctl is-active "yerbasd@$user" 2>/dev/null || true)"
            enabled="$(systemctl is-enabled "yerbasd@$user" 2>/dev/null || true)"
            printf '\n%s: service=%s enabled=%s\n' "$user" "$service" "$enabled"
            home="$(getent passwd "$user" 2>/dev/null | cut -d: -f6 || true)"
            if [[ -z "$home" || ! -f "$home/.yerbascore/yerbas.conf" ]]; then
                echo '  Smartnode: configuration unavailable'
                continue
            fi
            if [[ "$service" != active ]]; then
                echo '  Smartnode: RPC not checked (service inactive)'
                continue
            fi
            if [[ ! -x "$cli" ]]; then
                echo '  Smartnode: CLI unavailable'
                continue
            fi
            datadir="$home/.yerbascore"
            if output="$(timeout "$rpc_timeout" runuser -u "$user" -- "$cli" "-datadir=$datadir" smartnode status 2>/dev/null)"; then
                state="$(jq -r 'if type == "object" then (.state // .status // .result.state // .result.status // "unknown") else "unknown" end | tostring' <<<"$output" 2>/dev/null || true)"
                if [[ "$state" =~ ^[A-Za-z0-9_[:space:].:-]{1,80}$ ]]; then
                    printf '  Smartnode: %s\n' "$state"
                else
                    echo '  Smartnode: status unavailable'
                fi
            else
                echo '  Smartnode: RPC unavailable or still loading'
            fi
            if height="$(timeout "$rpc_timeout" runuser -u "$user" -- "$cli" "-datadir=$datadir" getblockcount 2>/dev/null)" && [[ "$height" =~ ^[0-9]+$ ]]; then
                printf '  Block height: %s\n' "$height"
            else
                echo '  Block height: unavailable'
            fi
        done < <(sort -u "$users_file")
    fi
    echo
    if [[ "$mode" == "snapshot" ]]; then
        echo 'Refresh manually: sudo systemctl start yerbas-boot-status.service'
    fi
}

if [[ "$mode" == "--live" ]]; then
    # Never update the boot snapshot during login.
    generate_report
else
    install -d -m 0755 "$report_dir"
    umask 022
    temp="$(mktemp "$report_dir/.status.XXXXXXXX")"
    trap 'rm -f "$temp"' EXIT
    generate_report >"$temp"
    chmod 0644 "$temp"
    mv -f "$temp" "$report"
    cat "$report"
fi
BOOT_STATUS_SCRIPT
    chmod 0755 /usr/local/sbin/yerbas-boot-status
    cat >/etc/systemd/system/yerbas-boot-status.service <<'BOOT_STATUS_UNIT'
[Unit]
Description=Read-only Yerbas Smartnode status report after boot
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/yerbas-boot-status
TimeoutStartSec=240
NoNewPrivileges=true
BOOT_STATUS_UNIT
    cat >/etc/systemd/system/yerbas-boot-status.timer <<'BOOT_STATUS_TIMER'
[Unit]
Description=Report Yerbas Smartnode status shortly after reboot
[Timer]
OnBootSec=180s
Unit=yerbas-boot-status.service
[Install]
WantedBy=timers.target
BOOT_STATUS_TIMER
    cat >/etc/update-motd.d/90-yerbas-smartnodes <<'BOOT_STATUS_MOTD'
#!/bin/sh
report=/run/yerbas-smartnodes/status
printf '\n'
# Refresh from the running daemons on every SSH login, but bound the total wait.
# The status command is read-only and --live never changes the boot snapshot.
if [ -x /usr/local/sbin/yerbas-boot-status ]; then
    live="$(timeout 16 /usr/local/sbin/yerbas-boot-status --live 2>/dev/null)" && {
        printf '%s\n' "$live"
        exit 0
    }
fi
if [ -r "$report" ]; then
    printf 'Live Smartnode status unavailable; showing previous boot snapshot:\n'
    cat "$report"
else
    printf 'Yerbas Smartnode status unavailable (no boot snapshot yet).\n'
fi
BOOT_STATUS_MOTD
    chmod 0755 /etc/update-motd.d/90-yerbas-smartnodes
    systemctl daemon-reload
    systemctl enable --now yerbas-boot-status.timer
}

install_service_template() {
    # Install the shared startup gate; template replacement does not restart
    # running instances. It takes effect on each instance's next start.
    if [[ -f "$SCRIPT_DIR/bin/yerbas-start-gate" ]]; then
        install -m 0755 "$SCRIPT_DIR/bin/yerbas-start-gate" /usr/local/sbin/yerbas-start-gate
    else
        # Support common curl|bash / standalone install.sh use without a
        # repository checkout. Keep the embedded gate identical to bin/.
        cat >/usr/local/sbin/yerbas-start-gate <<'YERBAS_START_GATE_SCRIPT'
#!/usr/bin/env bash
# Serialize Smartnode startup admission across all yerbasd@ instances.
# This gate never stops or modifies a daemon or its blockchain data.
set -Eeuo pipefail

node="${1:-unknown}"
state_dir="${YERBAS_START_STATE_DIR:-/run/yerbas-startup}"
interval="${YERBAS_START_INTERVAL_SEC:-90}"
minimum="${YERBAS_START_MIN_AVAILABLE_MIB:-128}"
max_wait="${YERBAS_START_MEMORY_WAIT_SEC:-180}"

valid_number() { [[ "$1" =~ ^(0|[1-9][0-9]{0,5})$ ]]; }
for value in "$interval" "$minimum" "$max_wait"; do
    valid_number "$value" || { echo "Invalid Yerbas startup gate setting" >&2; exit 1; }
done
[[ "$state_dir" == /* ]] || { echo "Startup state directory must be absolute" >&2; exit 1; }

mkdir -p -- "$state_dir"
exec 9>"$state_dir/lock"
# This lock is shared by all Smartnode service instances, including restarts.
flock -x -w 1200 9 || { echo "Timed out waiting for Yerbas startup gate: $node" >&2; exit 1; }

now="$(date +%s)"
last=0
if [[ -r "$state_dir/last-admitted" ]]; then
    read -r last < "$state_dir/last-admitted" || last=0
    [[ "$last" =~ ^[0-9]{1,12}$ ]] || last=0
fi
# Ignore clock changes/backwards jumps and an implausible future timestamp.
if (( last > 0 && now >= last && now-last < interval )); then
    remaining=$((interval - (now-last)))
    echo "Yerbas startup: holding $node for ${remaining}s to stagger daemon launches"
    sleep "$remaining"
fi

# Keep a bounded pause when the kernel reports low available physical RAM.
# Do not block all nodes indefinitely: the operator may provision additional swap.
waited=0
while (( minimum > 0 && waited < max_wait )); do
    available="$(awk '/^MemAvailable:/ {print int($2/1024); exit}' /proc/meminfo)"
    [[ "$available" =~ ^[0-9]+$ ]] || break
    (( available >= minimum )) && break
    delay=10
    (( max_wait-waited < delay )) && delay=$((max_wait-waited))
    echo "Yerbas startup: available RAM ${available}MiB below ${minimum}MiB; delaying $node for ${delay}s"
    sleep "$delay"
    waited=$((waited+delay))
done
if (( waited >= max_wait && minimum > 0 )); then
    echo "Yerbas startup: RAM wait limit reached for $node; continuing with caution" >&2
fi

date +%s > "$state_dir/last-admitted"
echo "Yerbas startup: admitted $node, minimum spacing ${interval}s"
YERBAS_START_GATE_SCRIPT
        chmod 0755 /usr/local/sbin/yerbas-start-gate
    fi
    bash -n /usr/local/sbin/yerbas-start-gate || die "Invalid Yerbas startup gate script; refusing to install service template."
    install -d -m 0755 /etc/default
    if [[ ! -e /etc/default/yerbas-startup ]]; then
        cat >/etc/default/yerbas-startup <<'STARTUP_DEFAULTS'
# Minimum seconds between Smartnode daemon launches.
YERBAS_START_INTERVAL_SEC=90
# Delay additional startup while physical available RAM is below this MiB.
YERBAS_START_MIN_AVAILABLE_MIB=128
# Maximum seconds of additional low-memory delay per Smartnode.
YERBAS_START_MEMORY_WAIT_SEC=180
STARTUP_DEFAULTS
        chmod 0644 /etc/default/yerbas-startup
    fi
    if [[ -f "$SCRIPT_DIR/systemd/yerbasd@.service" ]]; then install -m 0644 "$SCRIPT_DIR/systemd/yerbasd@.service" "$SERVICE_TEMPLATE"; else
        cat >"$SERVICE_TEMPLATE" <<'SERVICE'
[Unit]
Description=Yerbas Smartnode for %i
After=network-online.target
Wants=network-online.target
[Service]
Type=forking
User=%i
Group=%i
WorkingDirectory=/opt/yerbas/current
EnvironmentFile=-/etc/default/yerbas-startup
ExecStartPre=+/usr/local/sbin/yerbas-start-gate %i
ExecStart=/opt/yerbas/current/yerbasd -daemon -datadir=/home/%i/.yerbascore
ExecStop=/opt/yerbas/current/yerbas-cli -datadir=/home/%i/.yerbascore stop
Restart=on-failure
RestartSec=10
TimeoutStartSec=1500
TimeoutStopSec=180
LimitNOFILE=65536
PrivateTmp=true
NoNewPrivileges=true
[Install]
WantedBy=multi-user.target
SERVICE
    fi
    systemctl daemon-reload
}

ensure_user() {
    local user="$1" password confirmation
    if id "$user" &>/dev/null; then return; fi
    while true; do
        read -r -s -p "Password for new user $user: " password; echo
        read -r -s -p "Confirm password: " confirmation; echo
        [[ -n "$password" && "$password" == "$confirmation" ]] && break
        echo "Passwords are empty or do not match."
    done
    useradd -m -s /bin/bash "$user"
    printf '%s:%s\n' "$user" "$password" | chpasswd
    CREATED_USERS+=("$user")
    unset password confirmation
}

next_available_port() {
    local port="$1"
    valid_port "$port" || die "Invalid starting RPC port: $port"
    while (( port <= 65535 )); do
        if port_is_available "$port"; then printf '%s\n' "$port"; return 0; fi
        port=$((port + 1))
    done
    die "No available RPC ports remain between $1 and 65535."
}

install_bootstrap_for_user() {
    (( USE_BOOTSTRAP == 1 )) || return 0
    [[ -n "$BOOTSTRAP_URL" ]] || die "Latest bootstrap release has no bootstrap.zip asset."
    local user="$1" data="$2"
    local part="$data/.bootstrap.zip.part" extract="$data/.bootstrap-install-staging" pending_dir
    pending_dir="$(resume_node_dir "$user")"
    if [[ -f "$pending_dir/options" ]]; then
        [[ ! -f "$pending_dir/bootstrap-complete" ]] || return 0
        if [[ -f "$pending_dir/bootstrap-copy" ]]; then
            [[ -d "$extract" ]] || die "Missing retained bootstrap staging for $user; manual inspection required."
            rsync -a "$extract"/ "$data"/
            chown -R "$user:$user" "$data"
            resume_write "$pending_dir/bootstrap-complete" yes
            return 0
        fi
        prune_history_present "$data" && die "Existing blockchain data for $user; refusing bootstrap replacement."
    fi
    local available_bytes required_bytes actual_bytes extracted_bytes safety_bytes=$((1024 * 1024 * 1024))
    available_bytes="$(df -PB1 "$data" | awk 'NR == 2 {print $4}')"
    [[ "$available_bytes" =~ ^[0-9]+$ ]] || die "Unable to determine available disk space for bootstrap download for $user."
    if (( BOOTSTRAP_SIZE > 0 )); then required_bytes=$((BOOTSTRAP_SIZE + safety_bytes)); info "Bootstrap archive size for $user: $(numfmt --to=iec-i --suffix=B "$BOOTSTRAP_SIZE")."; info "Available storage for $user: $(numfmt --to=iec-i --suffix=B "$available_bytes")."; if (( available_bytes < required_bytes )); then die "Insufficient disk space for bootstrap download for $user. Required at least $(numfmt --to=iec-i --suffix=B "$required_bytes"); available $(numfmt --to=iec-i --suffix=B "$available_bytes")."; fi; fi
    info "Downloading bootstrap for $user..."
    rm -f "$part"; rm -rf "$extract"; mkdir -p "$extract"
    if ! curl -fL --retry 3 --retry-delay 2 "$BOOTSTRAP_URL" -o "$part"; then available_bytes="$(df -PB1 "$data" | awk 'NR == 2 {print $4}')"; rm -f "$part"; rm -rf "$extract"; if (( BOOTSTRAP_SIZE > 0 && available_bytes < BOOTSTRAP_SIZE )); then die "Insufficient disk space for bootstrap download for $user."; fi; die "Bootstrap download failed for $user."; fi
    actual_bytes="$(stat -c '%s' "$part")"
    if (( BOOTSTRAP_SIZE > 0 && actual_bytes != BOOTSTRAP_SIZE )); then rm -f "$part"; rm -rf "$extract"; die "Bootstrap download incomplete for $user. Expected $(numfmt --to=iec-i --suffix=B "$BOOTSTRAP_SIZE"), but received $(numfmt --to=iec-i --suffix=B "$actual_bytes")."; fi
    if ! unzip -tq "$part" >/dev/null; then rm -f "$part"; rm -rf "$extract"; die "Downloaded bootstrap.zip failed ZIP validation for $user."; fi
    extracted_bytes="$(LC_ALL=C unzip -Z -t "$part" 2>/dev/null | awk '/bytes uncompressed/ {gsub(/,/, "", $3); print $3; exit}')"
    available_bytes="$(df -PB1 "$data" | awk 'NR == 2 {print $4}')"
    if [[ "$extracted_bytes" =~ ^[0-9]+$ ]]; then required_bytes=$((extracted_bytes + safety_bytes)); if (( available_bytes < required_bytes )); then rm -f "$part"; rm -rf "$extract"; die "Insufficient disk space to extract bootstrap for $user. Required approximately $(numfmt --to=iec-i --suffix=B "$required_bytes"); available $(numfmt --to=iec-i --suffix=B "$available_bytes")."; fi; fi
    info "Extracting bootstrap directly for $user..."
    if ! unzip -q "$part" -d "$extract"; then rm -f "$part"; rm -rf "$extract"; die "Bootstrap extraction failed for $user."; fi
    if [[ -d "$extract/bootstrap" ]]; then shopt -s dotglob nullglob; mv "$extract/bootstrap"/* "$extract"/ 2>/dev/null || true; shopt -u dotglob nullglob; rmdir "$extract/bootstrap" 2>/dev/null || true; fi
    if [[ -f "$pending_dir/options" ]]; then
        resume_write "$pending_dir/bootstrap-copy" yes
        rsync -a "$extract"/ "$data"/
        chown -R "$user:$user" "$data"
        resume_write "$pending_dir/bootstrap-complete" yes
        return 0
    fi
    rm -rf "$data/assets" "$data/blocks" "$data/chainstate" "$data/evodb" "$data/llmq"
    rsync -a --remove-source-files "$extract"/ "$data"/
    find "$extract" -depth -type d -empty -delete 2>/dev/null || true
    chown -R "$user:$user" "$data"
    rm -f "$part"; rm -rf "$extract"
    info "Bootstrap installation completed for $user; temporary files deleted."
}

is_public_ipv4() { local ip="$1"; [[ "$ip" =~ ^10\. ]] && return 1; [[ "$ip" =~ ^127\. ]] && return 1; [[ "$ip" =~ ^169\.254\. ]] && return 1; [[ "$ip" =~ ^192\.168\. ]] && return 1; [[ "$ip" =~ ^172\.(1[6-9]|2[0-9]|3[01])\. ]] && return 1; [[ "$ip" =~ ^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\. ]] && return 1; return 0; }
is_public_ipv6() { local ip="${1,,}"; [[ "$ip" == ::1 ]] && return 1; [[ "$ip" == fe8* || "$ip" == fe9* || "$ip" == fea* || "$ip" == feb* ]] && return 1; [[ "$ip" == fc* || "$ip" == fd* ]] && return 1; return 0; }

select_server_ip() {
    local user="$1" choice manual default=0 i ip candidate
    local -a public_v4=() public_v6=() choices=() labels=()
    while read -r candidate; do [[ -n "$candidate" ]] || continue; is_public_ipv4 "$candidate" && public_v4+=("$candidate"); done < <({ ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([^ ]*\).*/\1/p'; ip -o -4 addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1; curl -4fsS --max-time 4 https://api.ipify.org 2>/dev/null || true; echo; } | awk 'NF && !seen[$0]++')
    while read -r candidate; do [[ -n "$candidate" ]] || continue; is_public_ipv6 "$candidate" && public_v6+=("$candidate"); done < <({ ip -6 route get 2606:4700:4700::1111 2>/dev/null | sed -n 's/.* src \([^ ]*\).*/\1/p'; ip -o -6 addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | sed 's/%.*//'; curl -6fsS --max-time 4 https://api64.ipify.org 2>/dev/null || true; echo; } | awk 'NF && !seen[$0]++' | python3 -c 'import ipaddress,sys; print("\n".join(sorted((x.strip() for x in sys.stdin if x.strip()), key=ipaddress.ip_address)))')
    for ip in "${public_v4[@]}"; do choices+=("$ip"); labels+=("Public IPv4"); done
    for ip in "${public_v6[@]}"; do choices+=("$ip"); labels+=("Public IPv6"); done
    echo >&2; echo "Select the public external IP address for $user" >&2; echo >&2
    if ((${#choices[@]} == 0)); then die "No public IPv4 or IPv6 addresses were detected on this server."; fi
    for i in "${!choices[@]}"; do printf ' %2d) %-39s (%s)\n' "$i" "${choices[$i]}" "${labels[$i]}" >&2; done
    printf ' %2d) Enter a different public IP manually\n' "${#choices[@]}" >&2
    while true; do
        read -r -p "Selection [$default]: " choice; choice="${choice:-$default}"
        [[ "$choice" =~ ^[0-9]+$ ]] || { echo "Enter a menu number." >&2; continue; }
        if ((choice >= 0 && choice < ${#choices[@]})); then printf '%s\n' "${choices[$choice]}"; return
        elif ((choice == ${#choices[@]})); then
            read -r -p "Enter public IPv4 or IPv6 address: " manual
            [[ -n "$manual" ]] || { echo "Address cannot be blank." >&2; continue; }
            manual="${manual#[}"; manual="${manual%]}"
            if is_public_ipv4 "$manual" || is_public_ipv6 "$manual"; then printf '%s\n' "$manual"; return; fi
            echo "Enter a public IPv4 or IPv6 address." >&2; continue
        fi
        echo "Invalid selection." >&2
    done
}

format_external_endpoint() { local ip="$1" port="$2"; if [[ "$ip" == *:* ]]; then printf '[%s]:%s\n' "$ip" "$port"; else printf '%s:%s\n' "$ip" "$port"; fi; }
format_bind_address() { local ip="$1"; if [[ "$ip" == *:* ]]; then printf '[%s]\n' "$ip"; else printf '%s\n' "$ip"; fi; }


# Fresh Smartnodes have no historical blocks; configure pruning before first startup.
# Existing nodes must use configure_smartnode_pruning() with its migration safeguards.
prompt_new_smartnode_pruning() {
    local user="$1" amount minimum binary version
    NEW_NODE_PRUNE_TARGET=""
    if ! prompt_yes_no "Enable blockchain pruning for new Smartnode $user?" "N"; then
        info "Pruning disabled for $user (archival node)."
        return 0
    fi
    binary="$(readlink -f -- "$CURRENT_LINK/$DAEMON" 2>/dev/null)" || binary=""
    if [[ -z "$binary" || ! -x "$binary" ]] ||
       ! version="$(node_core_version "$binary")" || ! core_supports_pruning "$version"; then
        warn "Pruning requires verified Yerbas Core 4.0.1.6 or newer; leaving $user archival."
        return 0
    fi
    if ! minimum="$(core_prune_minimum_mib "$binary")" || [[ ! "$minimum" =~ ^[1-9][0-9]{0,7}$ ]]; then
        warn "Cannot verify the Core pruning minimum; leaving $user archival."
        return 0
    fi
    info "Pruning targets block/undo files only. Indexes, chainstate, and EvoDB remain."
    while true; do
        if ! read -r -p "Pruning target for $user in MiB [256] (q cancels): " amount; then
            info "No pruning target selected; leaving $user archival."
            return 0
        fi
        case "$amount" in q|Q) info "Pruning cancelled for $user."; return 0 ;; esac
        amount="${amount:-256}"
        if [[ "$amount" =~ ^[1-9][0-9]{0,7}$ ]] && (( 10#$amount >= 10#$minimum )); then
            NEW_NODE_PRUNE_TARGET="$amount"
            info "Selected txindex=0 and prune=$amount for $user."
            return 0
        fi
        warn "Invalid target. Installed Core requires at least $minimum MiB."
    done
}

# Persist only non-secret installation choices. Never source journal data.
resume_dir() { printf '%s/pending-nodes\n' "$STATE_DIR"; }
resume_write() {
    local file="$1" value="$2" tmp
    tmp="$(mktemp "$file.tmp.XXXXXXXX")" || return 1
    printf '%s\n' "$value" > "$tmp" && chmod 0600 "$tmp" && mv -f -- "$tmp" "$file" || { rm -f -- "$tmp"; return 1; }
}
resume_node_dir() { printf '%s/%s\n' "$(resume_dir)" "$1"; }
resume_record_node() {
    local user="$1" dir
    valid_username "$user" || return 1
    dir="$(resume_node_dir "$user")"
    install -d -m 0700 "$dir"
    resume_write "$dir/options" "$RELEASE_TAG $USE_BOOTSTRAP $USE_POWCACHE"
}
resume_pending_nodes() {
    local dir user tag bootstrap powcache extra
    local -a pending=()
    for dir in "$(resume_dir)"/*; do
        [[ -d "$dir" && -f "$dir/options" ]] || continue
        user="${dir##*/}"
        valid_username "$user" || die "Invalid pending node journal."
        pending+=("$user")
    done
    (( ${#pending[@]} > 0 )) || return 1
    info "Interrupted Smartnode installation detected: ${pending[*]}"
    if ! prompt_yes_no "Resume pending Smartnode installation(s)?" "Y"; then
        info "Pending installation preserved. Exiting without changes."
        return 0
    fi
    resolve_wallet_release
    resolve_bootstrap_release
    for user in "${pending[@]}"; do
        dir="$(resume_node_dir "$user")"
        read -r tag bootstrap powcache extra < "$dir/options"
        [[ "$tag" == "$RELEASE_TAG" && "$tag" == "$(installed_wallet_release)" &&
           "$bootstrap" =~ ^[01]$ && "$powcache" =~ ^[01]$ && -z "$extra" ]] ||
            die "Pending installation release or options differ; refusing automatic resume."
        USE_BOOTSTRAP="$bootstrap"; USE_POWCACHE="$powcache"
        ensure_user "$user" || die "Pending user setup failed."
        configure_user_node "$user" || die "Pending node configuration failed."
        start_nodes "$user" || die "Pending Smartnode start failed."
        verify_services "$user" || die "Pending Smartnode service verification failed."
        rm -f -- "$dir/options" "$dir/configured" "$dir/prepared" "$dir/bootstrap-copy" "$dir/bootstrap-complete"
        rmdir "$dir" || true
        verify_smartnodes "$user"
    done
    return 0
}

finish_pending_node() {
    local user="$1" data="$2" pending_dir="$3"
    if (( USE_POWCACHE == 1 )); then
        if [[ ! -s "$CACHE_DIR/powcache.dat" ]]; then [[ -n "$POWCACHE_URL" ]] || die "Latest bootstrap release has no powcache.dat."; curl -fL --retry 3 "$POWCACHE_URL" -o "$CACHE_DIR/powcache.dat"; fi
        install -m 0644 -o "$user" -g "$user" "$CACHE_DIR/powcache.dat" "$data/powcache.dat"
    fi
    install_bootstrap_for_user "$user" "$data"
    if [[ -f "$pending_dir/options" ]]; then
        resume_write "$pending_dir/configured" yes
        rm -f -- "$data/.bootstrap.zip.part"
        rm -rf -- "$data/.bootstrap-install-staging"
    fi

}

configure_user_node() {
    local user="$1" home data p2p rpc ip endpoint bls rpcuser rpcpass v ch preview pending_dir config_tmp
    pending_dir="$(resume_node_dir "$user")"
    home="$(getent passwd "$user" | cut -d: -f6)"; data="$home/$CONF_DIR_NAME"
    install -d -m 0700 -o "$user" -g "$user" "$data"
    if [[ -f "$data/$CONF_FILE" ]]; then
        info "Existing Smartnode configuration found for $user; preserving configuration and blockchain data."
        grep -qxF "$user" "$USERS_FILE" || echo "$user" >> "$USERS_FILE"
        local existing_p2p
        existing_p2p="$(sed -n 's/^port=//p' "$data/$CONF_FILE" | head -n1)"
        [[ -n "$existing_p2p" ]] && ufw allow "$existing_p2p/tcp"
        systemctl enable "yerbasd@$user"
        if [[ -f "$pending_dir/options" ]]; then
            if [[ ! -f "$pending_dir/prepared" ]]; then
                # A pre-existing configuration without our checkpoint is not safe
                # to bootstrap automatically. Preserve it for operator inspection.
                die "Pending node $user has an unverified existing configuration; refusing bootstrap."
            fi
            if [[ ! -f "$pending_dir/configured" ]]; then
                finish_pending_node "$user" "$data" "$pending_dir"
            fi
            NEW_NODE_USERS+=("$user")
        fi
        CONFIGURED_USERS+=("$user")
        return
    fi
    p2p="$DEFAULT_P2P_PORT"; rpc="$(next_available_port "$DEFAULT_RPC_PORT")"
    while true; do read -r -p "RPC port for $user [$rpc]: " v; rpc="${v:-$rpc}"; port_is_available "$rpc" && break; echo "Port is invalid, duplicated, or in use."; done
    ip="$(select_server_ip "$user")"
    if grep -RqsE "^externalip=(\[$ip\]|$ip):$DEFAULT_P2P_PORT$" /home/*/.yerbascore/yerbas.conf 2>/dev/null; then die "Public IP $ip is already assigned to another Yerbas Smartnode. This installer requires one Smartnode per public IP."; fi
    info "Using required Yerbas P2P port $DEFAULT_P2P_PORT for $user."
    while true; do
        bls=""; preview=""; printf "BLS private key for %s: " "$user"
        while IFS= read -r -s -n1 ch; do
            if [[ -z "$ch" ]]; then printf '\n'; break; fi
            if [[ "$ch" == $'\177' || "$ch" == $'\b' ]]; then if (( ${#bls} > 0 )); then bls="${bls%?}"; fi; else bls+="$ch"; fi
            if (( ${#bls} >= 8 )); then preview="${bls:0:4}...${bls: -4}"; elif (( ${#bls} >= 4 )); then preview="${bls:0:4}..."; else preview="$bls"; fi
            printf '\r\033[2KBLS private key for %s: %s' "$user" "$preview"
        done
        [[ -n "$bls" ]] || { echo "BLS private key is required."; continue; }
        if (( ${#bls} < 8 )); then echo "BLS private key is too short."; continue; fi
        break
    done
    prompt_new_smartnode_pruning "$user"
    rpcuser="yerbas_${user}"; rpcpass="$(openssl rand -hex 32)"
    umask 077
    config_tmp="$(mktemp "$data/.yerbas-config.XXXXXXXX")"
    cat >"$config_tmp" <<EOF_CONF
rpcallowip=127.0.0.1
listen=1
server=1
daemon=1
rpcuser=$rpcuser
rpcpassword=$rpcpass
rpcport=$rpc
port=$p2p
EOF_CONF
    if [[ -n "$ip" ]]; then endpoint="$(format_external_endpoint "$ip" "$p2p")"; echo "bind=$(format_bind_address "$ip")" >>"$config_tmp"; echo "externalip=$endpoint" >>"$config_tmp"; fi
    if [[ -n "$bls" ]]; then echo "smartnodeblsprivkey=$bls" >>"$config_tmp"; fi
    if [[ -n "${NEW_NODE_PRUNE_TARGET:-}" ]]; then
        printf 'txindex=0\nprune=%s\n' "$NEW_NODE_PRUNE_TARGET" >> "$config_tmp"
    fi
    chown "$user:$user" "$config_tmp"; chmod 0600 "$config_tmp"
    if [[ -f "$pending_dir/options" ]]; then resume_write "$pending_dir/prepared" yes; fi
    mv -f -- "$config_tmp" "$data/$CONF_FILE"
    finish_pending_node "$user" "$data" "$pending_dir"
    grep -qxF "$user" "$USERS_FILE" || echo "$user" >> "$USERS_FILE"
    ufw allow "$p2p/tcp"
    systemctl enable "yerbasd@$user"
    CONFIGURED_USERS+=("$user"); NEW_NODE_USERS+=("$user")
    unset bls rpcpass
}

detect_existing_install() {
    local user home
    if [[ -L "$CURRENT_LINK" || -x "$CURRENT_LINK/$DAEMON" || -s "$USERS_FILE" ]] || compgen -G "/home/*/$CONF_DIR_NAME/$CONF_FILE" >/dev/null; then EXISTING_INSTALL=1; fi
    if (( EXISTING_INSTALL == 0 )); then return 0; fi
    while read -r user; do
        [[ -n "$user" ]] || continue; id "$user" &>/dev/null || continue
        home="$(getent passwd "$user" | cut -d: -f6)"; [[ -f "$home/$CONF_DIR_NAME/$CONF_FILE" ]] || continue
        [[ " ${EXISTING_USERS[*]} " == *" $user "* ]] || EXISTING_USERS+=("$user")
    done < <({ cat "$USERS_FILE" 2>/dev/null || true; find /home -mindepth 3 -maxdepth 3 -path "*/$CONF_DIR_NAME/$CONF_FILE" -printf '%h\n' 2>/dev/null | sed -E 's#^/home/([^/]+)/.*#\1#'; } | sort -u)
    info "Existing Yerbas installation detected."
    if ((${#EXISTING_USERS[@]})); then info "Existing Smartnode users: ${EXISTING_USERS[*]}"; CONFIGURED_USERS+=("${EXISTING_USERS[@]}"); fi
    INSTALLED_RELEASE="$(installed_wallet_release || true)"
    info "Currently installed Yerbas wallet release: ${INSTALLED_RELEASE:-unknown}"
}

configure_multiple_users() {
    local count i user prompt_text="How many Smartnode users should be installed or configured? [1]: "
    local -a users_to_configure=()
    (( EXISTING_INSTALL == 1 )) && prompt_text="How many additional Smartnode users should be added? [1]: "
    while true; do read -r -p "$prompt_text" count; count="${count:-1}"; [[ "$count" =~ ^[1-9][0-9]*$ ]] && break; echo "Enter a whole number greater than zero."; done
    for ((i=1; i<=count; i++)); do
        while true; do read -r -p "Smartnode username $i/$count: " user; valid_username "$user" || { echo "Use a valid lowercase Linux username."; continue; }; break; done
        ensure_user "$user"; users_to_configure+=("$user")
    done
    prompt_yes_no "Download and install the latest bootstrap for each new node?" "N" && USE_BOOTSTRAP=1
    if (( EXISTING_INSTALL == 1 )); then
        if [[ -s "$CACHE_DIR/powcache.dat" ]]; then USE_POWCACHE=1; info "Existing PoW cache detected. Reusing it for additional Smartnode users."; else info "No shared PoW cache is available. New users will synchronize without a preloaded PoW cache."; fi
    else
        prompt_yes_no "Download and install the latest PoW cache?" "Y" && USE_POWCACHE=1
    fi
    for user in "${users_to_configure[@]}"; do
        local home
        home="$(getent passwd "$user" | cut -d: -f6)"
        if [[ ! -f "$home/$CONF_DIR_NAME/$CONF_FILE" ]]; then resume_record_node "$user"; fi
    done
    for user in "${users_to_configure[@]}"; do configure_user_node "$user"; done
}

start_nodes() { local user failed=0; for user in "$@"; do [[ -n "$user" ]] || continue; info "Starting Smartnode service for $user..."; if ! systemctl start "yerbasd@$user"; then warn "$user service failed to start. Check: journalctl -u yerbasd@$user"; failed=1; fi; done; return "$failed"; }

# Only migrate exact installer-generated legacy pruning overrides. Unknown
# administrator overrides remain a hard refusal, even inside releases/.
legacy_pin_file() {
    local user="$1" path="$2" target file expected
    [[ "$path" =~ ^/opt/yerbas/releases/v4[.]0[.]1[.]6-[a-f0-9]+-prune-trial/yerbasd$ ]] || return 1
    [[ "$RELEASE_TAG" =~ ^v([0-9]+[.][0-9]+[.][0-9]+[.][0-9]+)$ ]] || return 1
    [[ "$(printf '%s\n' 4.0.1.7 "${BASH_REMATCH[1]}" | sort -V | head -n1)" == 4.0.1.7 ]] || return 1
    target="${path%/yerbasd}"
    local trial matches=0 selected=""
    expected="$(printf '[Service]\nWorkingDirectory=%s\nExecStart=\nExecStart=%s/yerbasd -daemon -datadir=/home/%s/.yerbascore\nExecStop=\nExecStop=%s/yerbas-cli -datadir=/home/%s/.yerbascore stop\n' "$target" "$target" "$user" "$target" "$user")"
    trial="$(printf '%s\nTimeoutStartSec=infinity\nTimeoutStopSec=900\nRestart=no' "$expected")"
    for file in "$SYSTEMD_INSTANCE_DIR/yerbasd@$user.service.d/override.conf" \
                "$SYSTEMD_INSTANCE_DIR/yerbasd@$user.service.d/90-pruning-trial.conf"; do
        [[ -f "$file" && ! -L "$file" && "$(stat -c %u "$file")" == 0 ]] || continue
        if [[ "$(cat "$file")" == "$expected" ]] ||
           [[ "$file" == */90-pruning-trial.conf && "$(cat "$file")" == "$trial" ]]; then
            selected="$file"
            matches=$((matches + 1))
        fi
    done
    [[ "$matches" == 1 ]] || return 1
    printf '%s\n' "$selected"
}

service_exec_path() {
    local output
    output="$(systemctl show "yerbasd@$1.service" -p ExecStart --value)" || return 1
    [[ "$output" =~ path=([^;[:space:]}]+) ]] || return 1
    printf '%s\n' "${BASH_REMATCH[1]}"
}

legacy_migration_needed() {
    local user path
    for user in "${EXISTING_USERS[@]}"; do
        path="$(service_exec_path "$user")" || continue
        if legacy_pin_file "$user" "$path" >/dev/null; then return 0; fi
    done
    return 1
}

MIGRATION_FILES=()
MIGRATION_BACKUPS=()

restore_legacy_pins() {
    local i failed=0
    for i in "${!MIGRATION_FILES[@]}"; do
        cp -p -- "${MIGRATION_BACKUPS[i]}" "${MIGRATION_FILES[i]}" || failed=1
    done
    systemctl daemon-reload || failed=1
    return "$failed"
}

migrate_legacy_pins() {
    local user path file backup
    for user in "$@"; do
        path="$(service_exec_path "$user")" || return 1
        [[ "$path" == "$CURRENT_LINK/$DAEMON" ]] && continue
        file="$(legacy_pin_file "$user" "$path")" || return 1
        backup="$(mktemp "$file.migration-backup.XXXXXXXX")" || return 1
        cp -p -- "$file" "$backup" || return 1
        MIGRATION_FILES+=("$file")
        MIGRATION_BACKUPS+=("$backup")
        # Both recognized legacy formats are redundant with the shared template.
        # The trial-only timeouts and Restart=no revert to template defaults.
        rm -- "$file" || return 1
        info "Migrated $user legacy Core pin; backup: $backup"
    done
    systemctl daemon-reload || return 1
    for user in "$@"; do
        [[ "$(service_exec_path "$user")" == "$CURRENT_LINK/$DAEMON" ]] || return 1
    done
}

# Refuse shared updates if an instance has an independently pinned executable.
# Never remove or replace administrator systemd overrides automatically.
verify_shared_release_service_paths() {
    local user unit output path blocked=0
    local exec_regex='path=([^;[:space:]}]+)'
    for user in "$@"; do
        [[ -n "$user" ]] || continue
        unit="yerbasd@$user.service"
        output="$(systemctl show "$unit" -p ExecStart --value 2>/dev/null)" || output=""
        path=""
        if [[ "$output" =~ $exec_regex ]]; then
            path="${BASH_REMATCH[1]}"
        fi
        if [[ "$path" != "/opt/yerbas/current/yerbasd" ]] && ! legacy_pin_file "$user" "$path" >/dev/null; then
            warn "$unit has an independently selected Core executable: ${path:-unavailable}"
            warn "Inspect: systemctl cat $unit"
            blocked=1
        fi
    done
    if (( blocked )); then
        warn "Wallet update refused: systemd pins would prevent an all-node Core upgrade."
        warn "Review the overrides, explicitly migrate them to the shared Core, and retry."
        return 1
    fi
    return 0
}
rolling_restart_nodes() {
    local user attempt failed=0 max_attempts=60 binary version expected
    expected="${RELEASE_TAG#v}"
    for user in "$@"; do
        [[ -n "$user" ]] || continue
        info "Rolling restart: restarting Smartnode service for $user..."
        if ! systemctl restart "yerbasd@$user"; then warn "$user service failed to restart. Check: journalctl -u yerbasd@$user"; return 1; fi
        attempt=0
        until systemctl is-active --quiet "yerbasd@$user"; do attempt=$((attempt + 1)); if (( attempt >= max_attempts )); then warn "$user service did not become active after rolling restart. Check: journalctl -u yerbasd@$user"; failed=1; break; fi; sleep 2; done
        if systemctl is-active --quiet "yerbasd@$user"; then
            if ! binary="$(node_core_binary "$user")" ||
               ! version="$(node_core_version "$binary")" || [[ "$version" != "$expected" ]] ||
               [[ "$(readlink -f "/proc/$(systemctl show "yerbasd@$user.service" -p MainPID --value)/exe")" != "$binary" ]]; then
                warn "$user daemon executable version mismatch: expected $expected, found ${version:-unavailable}."
                failed=1
            else
                info "$user rolling restart complete; service active on Core $version."
            fi
        fi
        (( failed == 0 )) || return 1
    done
    return "$failed"
}

verify_services() { local user attempt failed=0 max_attempts=15; for user in "$@"; do [[ -n "$user" ]] || continue; attempt=0; until systemctl is-active --quiet "yerbasd@$user"; do attempt=$((attempt + 1)); if (( attempt >= max_attempts )); then warn "$user service is not active. Check: journalctl -u yerbasd@$user"; failed=1; break; fi; sleep 2; done; if systemctl is-active --quiet "yerbasd@$user"; then info "$user service is active."; fi; done; return "$failed"; }

verify_smartnodes() {
    local user home attempts status_output max_attempts=24 retry_delay=5
    if (( $# == 0 )); then info "No newly configured Smartnodes require detailed status verification."; return 0; fi
    for user in "$@"; do
        [[ -n "$user" ]] || continue; home="$(getent passwd "$user" | cut -d: -f6)"; attempts=0
        info "Loading blocks and waiting for RPC for $user. Wait up to 2 minutes. Roll one up..."
        until sudo -u "$user" "$CLI" -datadir="$home/$CONF_DIR_NAME" getblockchaininfo >/dev/null 2>&1; do attempts=$((attempts + 1)); if (( attempts >= max_attempts )); then warn "$user service is active, but RPC is still not ready after 2 minutes. The chain may still be loading. Check: journalctl -u yerbasd@$user"; break; fi; sleep "$retry_delay"; done
        if (( attempts >= max_attempts )); then continue; fi
        info "$user RPC health check passed. Waiting for Smartnode readiness..."; attempts=0
        while (( attempts < max_attempts )); do
            status_output="$(sudo -u "$user" "$CLI" -datadir="$home/$CONF_DIR_NAME" smartnode status 2>&1 || true)"
            log "SMARTNODE STATUS $user attempt $((attempts + 1))/$max_attempts: $status_output"
            if grep -qiE '"state"[[:space:]]*:[[:space:]]*"READY"|"status"[[:space:]]*:[[:space:]]*"Ready"' <<<"$status_output"; then echo; echo -e "${GREEN}============================================================${RESET}"; echo -e "${GREEN}  ★ $user Smartnode is READY and ready to rock! ★${RESET}"; echo -e "${GREEN}============================================================${RESET}"; echo; log "INFO: $user Smartnode is READY and ready to rock!"; break; fi
            attempts=$((attempts + 1))
            if grep -q 'WAITING_FOR_PROTX' <<<"$status_output"; then if (( attempts >= max_attempts )); then warn "$user Smartnode is still waiting for ProTx after 2 minutes."; break; fi; sleep "$retry_delay"; continue; fi
            if grep -qiE 'make sure server is running|could not connect|connection refused|couldn.t connect' <<<"$status_output"; then if (( attempts >= max_attempts )); then warn "$user could not query Smartnode status after 2 minutes. Make sure the server is running and the correct RPC port is configured."; break; fi; sleep "$retry_delay"; continue; fi
            if (( attempts >= max_attempts )); then warn "$user did not report READY within 2 minutes. Review $home/$CONF_DIR_NAME/$CONF_FILE and run: yerbas-node-manager cli $user smartnode status"; break; fi
            sleep "$retry_delay"
        done
    done
}

rollback_release() {
    local previous
    previous="$(cat "$STATE_DIR/previous-release" 2>/dev/null || true)"
    [[ -n "$previous" && -x "$previous/$DAEMON" && -x "$previous/$CLI" ]] || return 1
    warn "Rolling back shared binaries to $previous"
    # This function is called in a conditional, where errexit is disabled.
    ln -sfn "$previous" "$CURRENT_LINK" || return 1
    RELEASE_TAG="$(basename "$previous")"
    printf '%s\n' "$RELEASE_TAG" > "$STATE_DIR/current-version" || return 1
    return 0
}

install_manager() {
    if [[ -f "$SCRIPT_DIR/bin/yerbas-node-manager" ]]; then install -m 0755 "$SCRIPT_DIR/bin/yerbas-node-manager" "$MANAGER"; return; fi
    cat >"$MANAGER" <<'MANAGER_SCRIPT'
#!/usr/bin/env bash
set -Eeuo pipefail

USERS_FILE="/var/lib/yerbas-installer/users"
CLI="/usr/local/bin/yerbas-cli"
CONF_DIR_NAME=".yerbascore"

usage() {
    cat <<'USAGE'
Usage:
  yerbas-node-manager status
  yerbas-node-manager start USER
  yerbas-node-manager stop USER
  yerbas-node-manager restart USER
  yerbas-node-manager logs USER
  yerbas-node-manager cli USER [RPC COMMAND...]
  yerbas-node-manager info USER
USAGE
}

users() {
    [[ -f "$USERS_FILE" ]] && sort -u "$USERS_FILE"
}

require_user() {
    [[ -n "${1:-}" ]] || { usage; exit 1; }
    id "$1" &>/dev/null || { echo "Unknown Linux user: $1" >&2; exit 1; }
}

node_home() {
    getent passwd "$1" | cut -d: -f6
}


service_core_version() {
    local out path ver
    out="$(systemctl show "yerbasd@$1.service" -p ExecStart --value 2>/dev/null)" || return 1
    [[ "$out" =~ path=([^;\ \}]+) ]] || return 1
    path="${BASH_REMATCH[1]}"
    [[ -x "$path" ]] || return 1
    ver="$(timeout 4 "$path" --version 2>/dev/null | head -n1)" || return 1
    [[ "$ver" =~ v([0-9]+[.][0-9]+[.][0-9]+[.][0-9]+)([-+][a-zA-Z0-9._-]+)? ]] || return 1
    printf '%s\n' "${BASH_REMATCH[1]}${BASH_REMATCH[2]:-}"
}

configured_prune() {
    local value
    [[ -f "$1" ]] || { printf unavailable; return; }
    value="$(awk '/^[[:space:]]*\[/ { exit } /^[[:space:]]*prune[[:space:]]*=/ {
      sub(/^[^=]*=[[:space:]]*/, ""); sub(/[[:space:]]*#.*/, ""); sub(/[[:space:]]*$/, ""); print
    }' "$1")"
    case "$value" in
      "") printf 'not set' ;;
      0) printf disabled ;;
      1) printf manual ;;
      *) if [[ "$value" =~ ^[1-9][0-9]{0,7}$ ]]; then printf '%s MiB target' "$value"
         else printf 'invalid or duplicated'; fi ;;
    esac
}

status_rpc() {
    local user="$1" home="$2"
    shift 2
    timeout 8 sudo -n -u "$user" "$CLI" -datadir="$home/$CONF_DIR_NAME" "$@"
}

# Show only strictly matched Core pruning-evidence warmup progress.
pruning_evidence_status() {
    local progress current total percent
    progress="$(printf '%s\n' "$1" | grep -Eom1 'Verifying pruning evidence: [0-9]+/[0-9]+' || true)"
    [[ -n "$progress" ]] || return 1
    current="${progress#Verifying pruning evidence: }"
    total="${current#*/}"
    current="${current%%/*}"
    [[ "$current" =~ ^[0-9]+$ && "$total" =~ ^[0-9]+$ ]] || return 1
    (( total > 0 )) || return 1
    percent="$(awk -v a="$current" -v b="$total" 'BEGIN {printf "%.1f", 100*a/b}')"
    printf '  Pruning evidence: verifying %s/%s (%s%%)\n' "$current" "$total" "$percent"
    echo '  WARNING: Do not stop/restart this Smartnode or delete block files during evidence verification.'
}

print_node_status() {
    local u="$1" home conf version setting response state
    printf '%-20s service=%-10s enabled=%s\n' "$u" \
      "$(systemctl is-active "yerbasd@$u" 2>/dev/null || echo unknown)" \
      "$(systemctl is-enabled "yerbasd@$u" 2>/dev/null || echo unknown)"
    version="$(service_core_version "$u" || true)"
    printf '  Core version: %s\n' "${version:-unavailable}"
    home="$(node_home "$u" 2>/dev/null || true)"
    conf="$home/$CONF_DIR_NAME/yerbas.conf"
    if [[ -z "$home" || ! -f "$conf" ]]; then
        echo "  Smartnode: configuration unavailable"
        echo "  Block height: unavailable"
        echo "  Pruning: unavailable (configuration missing)"
        echo "  IBD: unavailable"
        return 0
    fi
    setting="$(configured_prune "$conf")"
    if [[ ! -x "$CLI" ]] || ! command -v jq >/dev/null 2>&1; then
        echo "  Smartnode: CLI or jq unavailable"
        echo "  Block height: unavailable"
        printf '  Pruning: unavailable (configured: %s)\n' "$setting"
        echo "  IBD: unavailable"
        return 0
    fi
    if response="$(status_rpc "$u" "$home" smartnode status)" &&
       jq -e 'type == "object"' >/dev/null 2>&1 <<<"$response"; then
        state="$(jq -r '(.state // .status // .result.state // "unavailable") | tostring' <<<"$response")"
        printf '  Smartnode: %s\n' "$state"
    else
        echo "  Smartnode: RPC unavailable"
    fi
    if response="$(status_rpc "$u" "$home" getblockchaininfo 2>&1)" &&
       jq -e 'type == "object"' >/dev/null 2>&1 <<<"$response"; then
        jq -r --arg configured "$setting" '
          def height: if type == "number" and . >= 0 and floor == . then tostring else "unavailable" end;
          "  Block height: \(.blocks | height)",
          "  Pruning: \(if .pruned == true then "enabled" elif .pruned == false then "disabled" else "unavailable" end) (configured: \($configured)\(if .pruned == true then "; prune height: \(.pruneheight | height)" else "" end))",
          "  IBD: \(if .initialblockdownload == true then "Yes" elif .initialblockdownload == false then "No" else "unavailable" end)"
        ' <<<"$response"
    else
        echo "  Block height: unavailable"
        printf '  Pruning: unavailable (configured: %s; RPC unavailable)\n' "$setting"
        echo "  IBD: unavailable"
        if [[ "$(systemctl is-active "yerbasd@$u" 2>/dev/null || true)" == active ]]; then pruning_evidence_status "$response" || true; fi
    fi
}

cmd="${1:-}"
user="${2:-}"

case "$cmd" in
    status)
        while read -r u; do
            [[ -n "$u" ]] || continue
            print_node_status "$u"
        done < <(users)
        ;;
    start|stop|restart)
        require_user "$user"
        systemctl "$cmd" "yerbasd@$user"
        ;;
    logs)
        require_user "$user"
        journalctl -u "yerbasd@$user" -f
        ;;
    cli)
        require_user "$user"
        shift 2
        home="$(node_home "$user")"
        sudo -u "$user" "$CLI" -datadir="$home/$CONF_DIR_NAME" "$@"
        ;;
    info)
        require_user "$user"
        home="$(node_home "$user")"
        conf="$home/$CONF_DIR_NAME/yerbas.conf"
        echo "User: $user"
        echo "Home: $home"
        echo "Service: $(systemctl is-active "yerbasd@$user" 2>/dev/null || true)"
        if [[ -f "$conf" ]]; then
            sed -n -E 's/^(port|rpcport|externalip)=/\1: /p' "$conf"
        fi
        ;;
    *)
        usage
        exit 1
        ;;
esac
MANAGER_SCRIPT
    chmod 0755 "$MANAGER"
}

summary() { echo; echo -e "${GREEN}Yerbas multi-user installation finished.${RESET}"; echo "Version: $RELEASE_TAG"; echo "Shared binaries: $CURRENT_LINK"; echo "Configured users: ${CONFIGURED_USERS[*]:-(none)}"; echo "Status: yerbas-node-manager status"; echo "Logs: yerbas-node-manager logs USER"; echo "CLI: yerbas-node-manager cli USER getblockchaininfo"; }

main() {
    local installed_release=""
    require_root
    initialize_paths
    exec 8>"$STATE_DIR/installer.lock"
    flock -n 8 || die "Another Yerbas installer is running."
    install_boot_status_reporting
    if [[ ! -f "$NETWORK_RESUME_FLAG" && ! -f "$LEGACY_IPV6_RESUME_FLAG" ]]; then : > "$LOG_FILE"; fi
    banner
    detect_platform
    if compgen -G "$(resume_dir)/*/options" >/dev/null; then
        resume_pending_nodes
        return
    fi
    detect_existing_install

    # Apply boot pacing automatically on existing installations, even when
    # the operator selects Exit. Reloading systemd does not restart live nodes.
    if (( EXISTING_INSTALL == 1 )); then
        install_service_template
        info "Staggered Smartnode boot startup configured; running nodes remain untouched."
        resolve_wallet_release
        maintenance_menu
    fi

    if (( EXISTING_INSTALL == 0 )); then
        install_dependencies
        network_provisioning
        create_swap
        resolve_release
    else
        info "Existing-install mode: skipping required packages, firewall, Fail2Ban, and swap configuration."
        if (( RUN_NETWORK_UPDATE == 1 )); then network_provisioning; fi
        if (( ADDITIONAL_USERS == 1 || RUN_WALLET_UPDATE == 1 )); then resolve_bootstrap_release; fi
    fi

    if (( EXISTING_INSTALL == 1 && ADDITIONAL_USERS == 0 && RUN_WALLET_UPDATE == 0 )); then
        if (( RUN_NETWORK_UPDATE == 1 )); then info "Network maintenance completed. Existing Smartnode services were left running."; else info "No maintenance changes selected. Existing Smartnode services were left running."; fi
        return 0
    fi

    if (( EXISTING_INSTALL == 1 )); then
        installed_release="$INSTALLED_RELEASE"
        if release_is_older_than_installed; then
            warn "Installed Yerbas $INSTALLED_RELEASE is newer than published stable $RELEASE_TAG."
            warn "Refusing to replace shared binaries or start an add-node operation with an older release."
            info "No existing Smartnodes were modified."
            return 0
        fi
        if [[ -n "$installed_release" && "$installed_release" != "$RELEASE_TAG" ]]; then RELEASE_CHANGED=1; info "Yerbas release change detected: $installed_release -> $RELEASE_TAG."; info "Existing Smartnodes will be rolling-restarted one at a time."; else RELEASE_CHANGED=0; info "Yerbas release is unchanged at $RELEASE_TAG."; info "Existing Smartnodes will remain running."; fi
    fi

    if (( EXISTING_INSTALL == 1 && RUN_WALLET_UPDATE == 1 )) && legacy_migration_needed; then RELEASE_CHANGED=1; fi

    if (( EXISTING_INSTALL == 1 && RELEASE_CHANGED == 1 && RUN_WALLET_UPDATE == 0 )); then
        warn "Adding Smartnodes requires switching the shared Yerbas binaries from ${installed_release:-unknown} to $RELEASE_TAG."
        if ! prompt_yes_no "Allow this wallet update and rolling restart of existing Smartnodes?" "N"; then
            info "Update declined. Existing Smartnodes and their shared binaries were left unchanged."
            return 0
        fi
        RUN_WALLET_UPDATE=1
    fi

    if (( EXISTING_INSTALL == 1 && RELEASE_CHANGED == 1 )); then
        verify_shared_release_service_paths "${EXISTING_USERS[@]}" || return 1
    fi

    install_shared_release
    install_service_template
    install_manager
    (( EXISTING_INSTALL == 0 || ADDITIONAL_USERS == 1 )) && configure_multiple_users

    if (( EXISTING_INSTALL == 0 )); then
        if ! start_nodes "${CONFIGURED_USERS[@]}" || ! verify_services "${CONFIGURED_USERS[@]}"; then if rollback_release; then start_nodes "${CONFIGURED_USERS[@]}" || true; verify_services "${CONFIGURED_USERS[@]}" || true; fi; die "One or more Smartnode services failed after the install; rollback attempted."; fi
        verify_smartnodes "${CONFIGURED_USERS[@]}"
    else
        if (( RELEASE_CHANGED == 1 )); then
            if ! migrate_legacy_pins "${EXISTING_USERS[@]}" || ! rolling_restart_nodes "${EXISTING_USERS[@]}"; then
                restore_legacy_pins || warn "Override restoration failed; inspect migration backups."
                if rollback_release; then
                    local rollback_user
                    for rollback_user in "${EXISTING_USERS[@]}"; do
                        systemctl restart "yerbasd@$rollback_user" || warn "Rollback restart failed for $rollback_user."
                    done
                fi
                die "Core migration or rolling update failed; rollback attempted."
            fi
        else
            info "Leaving existing Smartnode services running without restart."
        fi
        if (( ADDITIONAL_USERS == 1 && ${#NEW_NODE_USERS[@]} > 0 )); then
            if ! start_nodes "${NEW_NODE_USERS[@]}" || ! verify_services "${NEW_NODE_USERS[@]}"; then die "One or more newly added Smartnodes failed to start. Existing Smartnodes were left untouched."; fi
            verify_smartnodes "${NEW_NODE_USERS[@]}"
            info "Existing Smartnodes were left running; only newly added Smartnodes were started and checked."
        elif (( RELEASE_CHANGED == 1 )); then
            info "Existing Smartnodes completed the rolling release restart."
            if prompt_yes_no "Would you like to enable or adjust pruning for an updated Smartnode?" "N"; then
                warn "Changing pruning on an existing node requires a verified Core binary and explicit migration authorization."
                configure_smartnode_pruning
            fi
        else
            info "No Smartnode service restarts were required."
        fi
    fi
    local pending_user pending_path
    for pending_user in "${CONFIGURED_USERS[@]}"; do
        pending_path="$(resume_node_dir "$pending_user")"
        if [[ -f "$pending_path/configured" ]] && systemctl is-active --quiet "yerbasd@$pending_user"; then
            rm -f -- "$pending_path/options" "$pending_path/configured" "$pending_path/prepared" "$pending_path/bootstrap-copy" "$pending_path/bootstrap-complete"
            rmdir "$pending_path" || true
        fi
    done
    summary
    # Show every configured node, including nodes just added during this run.
    display_smartnode_statuses "${CONFIGURED_USERS[@]}"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
