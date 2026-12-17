#!/usr/bin/env bash
# ==============================================================================
# system_health.sh — Production Linux System Health Check & Logging Automation
# Exit codes:
#   0 = Healthy
#   1 = Warning threshold exceeded
#   2 = Critical threshold exceeded
# ==============================================================================
set -euo pipefail
export LC_ALL=C

# Default warning thresholds (%)
CPU_WARN=90
MEM_WARN=85
DISK_WARN=80

# Default critical thresholds (%)
CPU_CRIT=95
MEM_CRIT=95
DISK_CRIT=90

# Output & rotation defaults
LOG_FILE="${HEALTH_LOG_FILE:-./health_log.txt}"
MAX_LOG_BYTES="${MAX_LOG_BYTES:-5242880}" # 5 MiB
MAX_ROTATIONS="${MAX_ROTATIONS:-5}"
JSON_OUTPUT=false
ALERT_WEBHOOK_URL="${ALERT_WEBHOOK_URL:-}"

usage() {
  cat <<'EOF'
Usage: system_health.sh [OPTIONS]

Collects CPU usage, memory usage, disk usage (all mounted filesystems),
load average, and top 5 memory-consuming processes. Appends a timestamped
record to health_log.txt with automatic log rotation.

Options:
  --cpu <percent>         CPU warning threshold (default: 90)
  --cpu-crit <percent>    CPU critical threshold (default: 95)
  --mem <percent>         Memory warning threshold (default: 85)
  --mem-crit <percent>    Memory critical threshold (default: 95)
  --disk <percent>        Disk warning threshold (default: 80)
  --disk-crit <percent>   Disk critical threshold (default: 90)
  --log-file <path>       Log file path (default: ./health_log.txt)
  --max-log-bytes <bytes> Max log size before rotation (default: 5242880)
  --json                  Emit structured JSON output
  -h, --help              Show this help message and exit

Environment Variables:
  HEALTH_LOG_FILE         Default log file path
  ALERT_WEBHOOK_URL       Optional Slack/Discord webhook URL for alerts

Exit Codes:
  0  Healthy
  1  Warning threshold exceeded
  2  Critical threshold exceeded
EOF
}

is_integer() {
  [[ "${1:-}" =~ ^[0-9]+$ ]]
}

validate_percent() {
  local name="$1"
  local value="$2"
  if ! is_integer "$value" || (( value < 1 || value > 100 )); then
    printf 'Error: %s must be an integer between 1 and 100 (got: %s)\n' "$name" "$value" >&2
    exit 2
  fi
}

parse_args() {
  while (( $# > 0 )); do
    case "$1" in
      --cpu|-cpu)
        [[ $# -ge 2 ]] || { echo "Error: --cpu requires a value" >&2; exit 2; }
        validate_percent "--cpu" "$2"
        CPU_WARN="$2"
        shift 2
        ;;
      --cpu-crit)
        [[ $# -ge 2 ]] || { echo "Error: --cpu-crit requires a value" >&2; exit 2; }
        validate_percent "--cpu-crit" "$2"
        CPU_CRIT="$2"
        shift 2
        ;;
      --mem|-mem)
        [[ $# -ge 2 ]] || { echo "Error: --mem requires a value" >&2; exit 2; }
        validate_percent "--mem" "$2"
        MEM_WARN="$2"
        shift 2
        ;;
      --mem-crit)
        [[ $# -ge 2 ]] || { echo "Error: --mem-crit requires a value" >&2; exit 2; }
        validate_percent "--mem-crit" "$2"
        MEM_CRIT="$2"
        shift 2
        ;;
      --disk|-disk)
        [[ $# -ge 2 ]] || { echo "Error: --disk requires a value" >&2; exit 2; }
        validate_percent "--disk" "$2"
        DISK_WARN="$2"
        shift 2
        ;;
      --disk-crit)
        [[ $# -ge 2 ]] || { echo "Error: --disk-crit requires a value" >&2; exit 2; }
        validate_percent "--disk-crit" "$2"
        DISK_CRIT="$2"
        shift 2
        ;;
      --log-file)
        [[ $# -ge 2 ]] || { echo "Error: --log-file requires a path" >&2; exit 2; }
        LOG_FILE="$2"
        shift 2
        ;;
      --max-log-bytes)
        [[ $# -ge 2 ]] || { echo "Error: --max-log-bytes requires a number" >&2; exit 2; }
        if ! is_integer "$2" || (( $2 < 1024 )); then
          echo "Error: --max-log-bytes must be >= 1024" >&2
          exit 2
        fi
        MAX_LOG_BYTES="$2"
        shift 2
        ;;
      --json)
        JSON_OUTPUT=true
        shift
        ;;
      -h|--help|-help)
        usage
        exit 0
        ;;
      *)
        printf 'Error: Unknown option: %s\n' "$1" >&2
        usage >&2
        exit 2
        ;;
    esac
  done

  # Ensure critical thresholds are never lower than warning thresholds
  (( CPU_CRIT < CPU_WARN )) && CPU_CRIT="$CPU_WARN"
  (( MEM_CRIT < MEM_WARN )) && MEM_CRIT="$MEM_WARN"
  (( DISK_CRIT < DISK_WARN )) && DISK_CRIT="$DISK_WARN"
  return 0
}

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/}"
  s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

rotate_logs() {
  local log_dir
  log_dir="$(dirname "$LOG_FILE")"
  mkdir -p "$log_dir"

  if [[ ! -f "$LOG_FILE" ]]; then
    return 0
  fi

  local file_size=0
  file_size="$(stat -c%s "$LOG_FILE" 2>/dev/null || wc -c < "$LOG_FILE")"

  if (( file_size < MAX_LOG_BYTES )); then
    return 0
  fi

  local i prev
  for (( i = MAX_ROTATIONS; i >= 1; i-- )); do
    if (( i == MAX_ROTATIONS )) && [[ -f "${LOG_FILE}.${i}" ]]; then
      rm -f "${LOG_FILE}.${i}"
    elif [[ -f "${LOG_FILE}.${i}" ]]; then
      prev=$(( i + 1 ))
      mv -f "${LOG_FILE}.${i}" "${LOG_FILE}.${prev}"
    fi
  done

  mv -f "$LOG_FILE" "${LOG_FILE}.1"
  : > "$LOG_FILE"
}

# Measure CPU utilization via /proc/stat delta over 0.5s (portable across Linux)
get_cpu_usage() {
  if [[ -r /proc/stat ]]; then
    local _cpu1 user1 nice1 sys1 idle1 iowait1 irq1 softirq1 steal1 _rest1
    local _cpu2 user2 nice2 sys2 idle2 iowait2 irq2 softirq2 steal2 _rest2
    read -r _cpu1 user1 nice1 sys1 idle1 iowait1 irq1 softirq1 steal1 _rest1 < /proc/stat
    sleep 0.5
    read -r _cpu2 user2 nice2 sys2 idle2 iowait2 irq2 softirq2 steal2 _rest2 < /proc/stat

    local idle_all1=$(( idle1 + iowait1 ))
    local idle_all2=$(( idle2 + iowait2 ))
    local non_idle1=$(( user1 + nice1 + sys1 + irq1 + softirq1 + steal1 ))
    local non_idle2=$(( user2 + nice2 + sys2 + irq2 + softirq2 + steal2 ))
    local total1=$(( idle_all1 + non_idle1 ))
    local total2=$(( idle_all2 + non_idle2 ))
    local total_diff=$(( total2 - total1 ))
    local idle_diff=$(( idle_all2 - idle_all1 ))

    if (( total_diff > 0 )); then
      awk -v t="$total_diff" -v i="$idle_diff" 'BEGIN { printf "%.1f", ((t - i) * 100.0) / t }'
      return 0
    fi
  fi
  echo "0.0"
}

get_memory_stats() {
  # Returns: "<used_mb> <total_mb> <pct>"
  awk '
    /^MemTotal:/     { total = $2 }
    /^MemAvailable:/ { avail = $2 }
    END {
      if (total > 0) {
        used = total - avail
        printf "%.0f %.0f %.1f\n", used / 1024, total / 1024, (used * 100.0) / total
      } else {
        print "0 0 0.0"
      }
    }
  ' /proc/meminfo
}

get_load_average() {
  awk '{ printf "%s %s %s\n", $1, $2, $3 }' /proc/loadavg
}

# List mounted filesystems excluding pseudo-filesystems
get_disk_lines() {
  df -PT -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs 2>/dev/null \
    | awk 'NR > 1 { gsub(/%/, "", $6); printf "%s|%s|%s|%s|%s\n", $1, $2, $6, $7, $3 }'
}

# Top 5 processes by memory
get_top_processes() {
  ps -eo pid=,comm=,pmem=,pcpu= --sort=-%mem | head -n 5 | awk '{ printf "%s|%s|%s|%s\n", $1, $2, $3, $4 }'
}

send_webhook_alert() {
  local status_label="$1"
  local host="$2"
  local summary="$3"

  [[ -n "$ALERT_WEBHOOK_URL" ]] || return 0
  command -v curl >/dev/null 2>&1 || return 0

  local payload
  payload="$(printf '{"content":"[%s] Host %s health alert: %s","text":"[%s] Host %s health alert: %s"}' \
    "$(json_escape "$status_label")" \
    "$(json_escape "$host")" \
    "$(json_escape "$summary")" \
    "$(json_escape "$status_label")" \
    "$(json_escape "$host")" \
    "$(json_escape "$summary")")"

  curl -fsS -m 5 -H "Content-Type: application/json" -d "$payload" "$ALERT_WEBHOOK_URL" >/dev/null 2>&1 || true
}

main() {
  parse_args "$@"
  rotate_logs

  local timestamp hostname_val cpu_pct mem_used_mb mem_total_mb mem_pct load1 load5 load15
  timestamp="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  hostname_val="$(hostname -f 2>/dev/null || hostname)"
  cpu_pct="$(get_cpu_usage)"
  read -r mem_used_mb mem_total_mb mem_pct <<< "$(get_memory_stats)"
  read -r load1 load5 load15 <<< "$(get_load_average)"

  local -a disk_entries=()
  while IFS= read -r line; do
    [[ -n "$line" ]] && disk_entries+=("$line")
  done < <(get_disk_lines)

  local -a top_procs=()
  while IFS= read -r line; do
    [[ -n "$line" ]] && top_procs+=("$line")
  done < <(get_top_processes)

  # Evaluate thresholds -> Exit code 0 (healthy), 1 (warning), 2 (critical)
  local exit_code=0
  local -a alerts=()

  local cpu_int mem_int
  cpu_int="${cpu_pct%%.*}"
  mem_int="${mem_pct%%.*}"

  if (( cpu_int >= CPU_CRIT )); then
    alerts+=("[CRITICAL] CPU usage ${cpu_pct}% >= ${CPU_CRIT}%")
    (( exit_code < 2 )) && exit_code=2
  elif (( cpu_int >= CPU_WARN )); then
    alerts+=("[WARNING] CPU usage ${cpu_pct}% >= ${CPU_WARN}%")
    (( exit_code < 1 )) && exit_code=1
  fi

  if (( mem_int >= MEM_CRIT )); then
    alerts+=("[CRITICAL] Memory usage ${mem_pct}% >= ${MEM_CRIT}%")
    (( exit_code < 2 )) && exit_code=2
  elif (( mem_int >= MEM_WARN )); then
    alerts+=("[WARNING] Memory usage ${mem_pct}% >= ${MEM_WARN}%")
    (( exit_code < 1 )) && exit_code=1
  fi

  local d_fs d_type d_pct d_mount _d_size
  for entry in "${disk_entries[@]}"; do
    IFS='|' read -r d_fs d_type d_pct d_mount _d_size <<< "$entry"
    if is_integer "$d_pct"; then
      if (( d_pct >= DISK_CRIT )); then
        alerts+=("[CRITICAL] Disk usage on ${d_mount} (${d_fs}) is ${d_pct}% >= ${DISK_CRIT}%")
        (( exit_code < 2 )) && exit_code=2
      elif (( d_pct >= DISK_WARN )); then
        alerts+=("[WARNING] Disk usage on ${d_mount} (${d_fs}) is ${d_pct}% >= ${DISK_WARN}%")
        (( exit_code < 1 )) && exit_code=1
      fi
    fi
  done

  local status_label="healthy"
  if (( exit_code == 1 )); then
    status_label="warning"
  elif (( exit_code == 2 )); then
    status_label="critical"
  fi

  # Build JSON representation
  local disks_json="" first=true
  for entry in "${disk_entries[@]}"; do
    IFS='|' read -r d_fs d_type d_pct d_mount _d_size <<< "$entry"
    [[ "$first" == true ]] && first=false || disks_json+=","
    disks_json+=$(printf '{"filesystem":"%s","type":"%s","mount":"%s","use_percent":%s}' \
      "$(json_escape "$d_fs")" "$(json_escape "$d_type")" "$(json_escape "$d_mount")" "${d_pct:-0}")
  done

  local procs_json=""
  first=true
  local p_pid p_cmd p_mem p_cpu
  for entry in "${top_procs[@]}"; do
    IFS='|' read -r p_pid p_cmd p_mem p_cpu <<< "$entry"
    [[ "$first" == true ]] && first=false || procs_json+=","
    procs_json+=$(printf '{"pid":%s,"command":"%s","mem_percent":%s,"cpu_percent":%s}' \
      "${p_pid:-0}" "$(json_escape "$p_cmd")" "${p_mem:-0}" "${p_cpu:-0}")
  done

  local alerts_json=""
  first=true
  for a in "${alerts[@]}"; do
    [[ "$first" == true ]] && first=false || alerts_json+=","
    alerts_json+=$(printf '"%s"' "$(json_escape "$a")")
  done

  local json_record
  json_record=$(printf '{"timestamp":"%s","hostname":"%s","status":"%s","exit_code":%d,"cpu_percent":%s,"memory":{"used_mb":%s,"total_mb":%s,"use_percent":%s},"load_average":{"1m":%s,"5m":%s,"15m":%s},"disks":[%s],"top_processes_by_mem":[%s],"alerts":[%s]}' \
    "$timestamp" "$(json_escape "$hostname_val")" "$status_label" "$exit_code" \
    "$cpu_pct" "$mem_used_mb" "$mem_total_mb" "$mem_pct" \
    "$load1" "$load5" "$load15" \
    "$disks_json" "$procs_json" "$alerts_json")

  # Build human-readable report
  local text_report=""
  text_report+="===================================================================="$'\n'
  text_report+="Timestamp : ${timestamp} | Host: ${hostname_val} | Status: ${status_label^^}"$'\n'
  text_report+="CPU Usage : ${cpu_pct}% (warn=${CPU_WARN}%, crit=${CPU_CRIT}%)"$'\n'
  text_report+="Memory    : ${mem_used_mb}MB / ${mem_total_mb}MB (${mem_pct}%, warn=${MEM_WARN}%, crit=${MEM_CRIT}%)"$'\n'
  text_report+="Load Avg  : ${load1} (1m), ${load5} (5m), ${load15} (15m)"$'\n'
  text_report+="Disks     :"$'\n'
  for entry in "${disk_entries[@]}"; do
    IFS='|' read -r d_fs d_type d_pct d_mount _d_size <<< "$entry"
    text_report+="  - ${d_mount} (${d_fs}, ${d_type}): ${d_pct}% used"$'\n'
  done
  text_report+="Top 5 Processes by Memory:"$'\n'
  for entry in "${top_procs[@]}"; do
    IFS='|' read -r p_pid p_cmd p_mem p_cpu <<< "$entry"
    text_report+="  - PID=${p_pid} CMD=${p_cmd} MEM=${p_mem}% CPU=${p_cpu}%"$'\n'
  done
  if (( ${#alerts[@]} > 0 )); then
    text_report+="Alerts:"$'\n'
    for a in "${alerts[@]}"; do
      text_report+="  ${a}"$'\n'
    done
  fi

  # Append entry to log file
  if [[ "$JSON_OUTPUT" == true ]]; then
    printf '%s\n' "$json_record" >> "$LOG_FILE"
    printf '%s\n' "$json_record"
    # Still print warnings to stderr in JSON mode so pipelines/monitoring see them cleanly
    for a in "${alerts[@]}"; do
      printf '%s\n' "$a" >&2
    done
  else
    printf '%s' "$text_report" >> "$LOG_FILE"
    printf '%s' "$text_report"
  fi

  if (( exit_code > 0 )); then
    local joined_alerts
    joined_alerts="$(IFS='; '; echo "${alerts[*]}")"
    send_webhook_alert "$status_label" "$hostname_val" "$joined_alerts"
  fi

  exit "$exit_code"
}

main "$@"
