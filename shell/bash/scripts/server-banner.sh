#!/usr/bin/env bash

# ==========================================
# Debian Home Server - SSH Banner
# ==========================================

# Colors
if [[ -t 1 ]]; then
    RESET='\033[0m'
    CYAN='\033[1;36m'
    BLUE='\033[1;34m'
    GREEN='\033[1;32m'
    ORANGE='\033[38;5;208m'
    RED='\033[1;31m'
else
    RESET='' CYAN='' BLUE='' GREEN='' ORANGE='' RED=''
fi

# Accents are applied to punctuation, not to the text
BULLET="${BLUE}-${RESET}"
COLON="${ORANGE}:${RESET}"

# Debian version and date
IFS=. read -r DEBIAN_MAJOR DEBIAN_MINOR _ < /etc/debian_version 2>/dev/null
DEBIAN_VERSION=$DEBIAN_MAJOR
[[ -n $DEBIAN_MINOR ]] && DEBIAN_VERSION+=".$DEBIAN_MINOR"
DATE=$(date '+%H:%M - %a %m/%d/%Y')

# Hardware and system
MODEL="Unknown"
if [[ -r /sys/devices/virtual/dmi/id/product_name ]]; then
    IFS= read -r MODEL < /sys/devices/virtual/dmi/id/product_name
    [[ -n $MODEL ]] || MODEL="Unknown"
fi
KERNEL=$(uname -r)
UPTIME=$(uptime -p 2>/dev/null)
UPTIME=${UPTIME#up }

# Short CPU model from the first /proc/cpuinfo entry
CPU_MODEL=
while IFS=: read -r key value _; do
    key=${key%"${key##*[![:space:]]}"}
    if [[ $key == "model name" ]]; then
        CPU_MODEL=${value# }
        break
    fi
done < /proc/cpuinfo

if [[ -n $CPU_MODEL ]]; then
    CPU_MODEL=${CPU_MODEL//(R)/}
    CPU_MODEL=${CPU_MODEL//(TM)/}
    CPU_MODEL=${CPU_MODEL%% @ *}
    CPU_MODEL=${CPU_MODEL%% CPU}
fi

# Format bytes using decimal units by default; pass 1024 for memory sizes.
# The result is returned through FB so no subshell/awk is spawned per call.
format_bytes() {
    local bytes=$1 base=${2:-1000} k m g t whole frac

    k=$base
    m=$(( k * base ))
    g=$(( m * base ))
    t=$(( g * base ))

    if (( bytes >= t )); then
        whole=$(( bytes / t ))
        frac=$(( (bytes % t) / (t / 100) ))
        printf -v FB "%.1f TB" "$whole.$frac"
    elif (( bytes >= g )); then
        whole=$(( bytes / g ))
        frac=$(( (bytes % g) / (g / 1000) ))
        printf -v FB "%.1f GB" "$whole.$frac"
    elif (( bytes >= m )); then
        whole=$(( bytes / m ))
        frac=$(( (bytes % m) / (m / 1000) ))
        printf -v FB "%.1f MB" "$whole.$frac"
    elif (( bytes >= k )); then
        whole=$(( bytes / k ))
        frac=$(( (bytes % k) / (k / 10) ))
        printf -v FB "%.1f KB" "$whole.$frac"
    else
        printf -v FB "%d B" "$bytes"
    fi
}

# Temperature color: green below 50°C, orange from 50°C, red from 70°C.
# Returned through COLOR so the escape stays inside the printf format string.
temp_color() {
    local t=${1%%.*}

    if [[ $1 == "Unavailable" ]]; then
        COLOR=
    elif (( t >= 70 )); then
        COLOR=$RED
    elif (( t >= 50 )); then
        COLOR=$ORANGE
    else
        COLOR=$GREEN
    fi
}

# CPU temperature
CPU_TEMP=$(sensors 2>/dev/null | awk '
/Package id 0:|Tctl:|Tdie:|CPU:|Core 0:/ {
    if (match($0, /[+-]?[0-9]+([.][0-9]+)?°C/)) {
        v = substr($0, RSTART, RLENGTH)
        gsub(/[+°C]/, "", v)
        print v
        exit
    }
}')

# CPU temperature fallback
if [[ -z $CPU_TEMP ]]; then
    for sensor in /sys/class/thermal/thermal_zone*/temp; do
        [[ -r $sensor ]] || continue
        IFS= read -r millideg < "$sensor" || continue

        m=${millideg#-} sign=
        [[ $millideg == -* ]] && sign=-
        CPU_TEMP=$(printf "%s%d.%d" "$sign" \
            $(( m / 1000 )) $(( (m / 100) % 10 )))
        break
    done
fi

# Use the same one-decimal format for both temperatures
if [[ -n $CPU_TEMP ]]; then
    CPU_TEMP="$(printf "%.1f" "$CPU_TEMP") °C"
else
    CPU_TEMP="Unavailable"
fi

# NVIDIA GPU information (name comes from the same nvidia-smi call)
GPU_MODEL=
GPU_INFO=$(nvidia-smi \
    --query-gpu=name,temperature.gpu,memory.used,memory.total \
    --format=csv,noheader,nounits 2>/dev/null)
GPU_INFO=${GPU_INFO%%$'\n'*}

if [[ -n $GPU_INFO ]]; then
    IFS=',' read -r GPU_MODEL GPU_TEMP GPU_MEM_USED GPU_MEM_TOTAL <<< "$GPU_INFO"

    GPU_MODEL=${GPU_MODEL#"${GPU_MODEL%%[![:space:]]*}"}
    GPU_MODEL=${GPU_MODEL%"${GPU_MODEL##*[![:space:]]}"}
    GPU_MODEL=${GPU_MODEL/NVIDIA GeForce /NVIDIA }
    GPU_TEMP=${GPU_TEMP//[[:space:]]/}
    GPU_MEM_USED=${GPU_MEM_USED//[[:space:]]/}
    GPU_MEM_TOTAL=${GPU_MEM_TOTAL//[[:space:]]/}

    if [[ $GPU_MEM_TOTAL =~ ^[0-9]+$ ]] &&
       [[ $GPU_MEM_USED =~ ^[0-9]+$ ]] &&
       (( GPU_MEM_TOTAL > 0 )); then

        format_bytes $(( GPU_MEM_USED * 1048576 )) 1024; GPU_MEM_USED_H=$FB
        format_bytes $(( GPU_MEM_TOTAL * 1048576 )) 1024; GPU_MEM_TOTAL_H=$FB
        GPU_MEM_PERCENT=$(( GPU_MEM_USED * 100 / GPU_MEM_TOTAL ))
        VRAM_AVAILABLE=true
    else
        VRAM_AVAILABLE=false
    fi
else
    VRAM_AVAILABLE=false
fi

if [[ -n $GPU_TEMP ]]; then
    GPU_TEMP="$(printf "%.1f" "$GPU_TEMP") °C"
else
    GPU_TEMP="Unavailable"
fi

temp_color "$CPU_TEMP"; CPU_COLOR=$COLOR
temp_color "$GPU_TEMP"; GPU_COLOR=$COLOR

CPU_SUFFIX=
[[ -n $CPU_MODEL ]] && CPU_SUFFIX=" · $CPU_MODEL"
GPU_SUFFIX=
[[ -n $GPU_MODEL ]] && GPU_SUFFIX=" · $GPU_MODEL"

# RAM usage (used = total - available)
RAM_TOTAL=0 RAM_AVAIL=0
while IFS=: read -r key value _; do
    case $key in
        MemTotal)     read -r RAM_TOTAL _ <<< "$value" ;;
        MemAvailable) read -r RAM_AVAIL _ <<< "$value" ;;
    esac
done < /proc/meminfo

if (( RAM_TOTAL > 0 )); then
    RAM_USED=$(( (RAM_TOTAL - RAM_AVAIL) * 1024 ))
    RAM_TOTAL=$(( RAM_TOTAL * 1024 ))
    RAM_PERCENT=$(( (RAM_USED * 100 + RAM_TOTAL / 2) / RAM_TOTAL ))
else
    RAM_USED=0 RAM_TOTAL=0 RAM_PERCENT=0
fi

format_bytes "$RAM_USED" 1024;  RAM_USED_H=$FB
format_bytes "$RAM_TOTAL" 1024; RAM_TOTAL_H=$FB

# Network information
NET=$(ip -4 route get 1.1.1.1 2>/dev/null)
IP="Unavailable"
IFACE="Unknown"
read -ra route <<< "$NET"
for ((i = 0; i < ${#route[@]}; i++)); do
    case ${route[i]} in
        src) IP=${route[i + 1]} ;;
        dev) IFACE=${route[i + 1]} ;;
    esac
done

# Disk usage by mount point
disk_usage() {
    local mount=$1 used total percent header

    # --output and -P are mutually exclusive in current coreutils, and
    # --output already prints one line per filesystem, so -P is dropped.
    {
        read -r header
        read -r used total percent
    } < <(df -B1 --output=used,size,pcent "$mount" 2>/dev/null)

    [[ -n $used && -n $total ]] || return 0
    (( total > 0 )) || return 0

    format_bytes "$used";  local used_h=$FB
    format_bytes "$total"; local total_h=$FB
    printf " ${BULLET} %-8s${COLON} %s / %s (%s)\n" \
        "$mount" "$used_h" "$total_h" "$percent"
}

# ==========================================
# Display banner
# ==========================================

printf '\n'
printf "${CYAN} ─────────────────────────────────────────────────────${RESET}\n"
printf " Debian v%s ${COLON} %s\n" "$DEBIAN_VERSION" "$DATE"
printf "${CYAN} ─────────────────────────────────────────────────────${RESET}\n"

printf " ${BULLET} Device model ${COLON} %s\n" "$MODEL"
printf " ${BULLET} Kernel       ${COLON} %s\n" "$KERNEL"
printf " ${BULLET} Uptime       ${COLON} %s\n" "$UPTIME"
printf " ${BULLET} CPU temp     ${COLON} ${CPU_COLOR}%s${RESET}%s\n" \
    "$CPU_TEMP" "$CPU_SUFFIX"
printf " ${BULLET} GPU temp     ${COLON} ${GPU_COLOR}%s${RESET}%s\n" \
    "$GPU_TEMP" "$GPU_SUFFIX"
printf " ${BULLET} RAM usage    ${COLON} %s / %s (%s%%)\n" \
    "$RAM_USED_H" "$RAM_TOTAL_H" "$RAM_PERCENT"
if [[ $VRAM_AVAILABLE == true ]]; then
    printf " ${BULLET} VRAM usage   ${COLON} %s / %s (%s%%)\n" \
        "$GPU_MEM_USED_H" "$GPU_MEM_TOTAL_H" "$GPU_MEM_PERCENT"
else
    printf " ${BULLET} VRAM usage   ${COLON} Unavailable\n"
fi
printf " ${BULLET} LAN IP       ${COLON} %s (%s)\n" "$IP" "$IFACE"

printf "${CYAN} ─────────────────────────────────────────────────────${RESET}\n"
printf " Disk Usage ${COLON}\n"

disk_usage "/"

if mountpoint -q /srv; then
    disk_usage "/srv"
fi

printf "${CYAN} ─────────────────────────────────────────────────────${RESET}\n"

printf '\n'

printf " systemctl --failed   ${COLON} Check failed services\n"
printf " journalctl -p err -b ${COLON} View boot errors\n"
printf " lsblk -f             ${COLON} View disks and filesystems\n"
printf " ip -br addr          ${COLON} View network interfaces\n"

printf '\n'
