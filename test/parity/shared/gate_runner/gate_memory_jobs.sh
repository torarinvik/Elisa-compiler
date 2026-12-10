# The memory the host has free for the gate, in KB; empty when the host does not say.
gate_free_memory_kb() {
    local free_kb=""
    case "$(uname -s)" in
        Darwin)
            # memory_pressure's free percentage, not vm_stat: free+inactive pages
            # badly UNDERSTATE reclaimable memory on macOS (compressed memory and
            # file cache are invisible to them) — this pool once picked 3 workers
            # while the system reported 66% of 24GB free. The kernel's own pressure
            # figure already accounts for everything reclaimable.
            local free_pct total_bytes
            free_pct="$(memory_pressure -Q 2>/dev/null | awk -F': ' '/free percentage/ {gsub(/%/,"",$2); print int($2)}')"
            total_bytes="$(sysctl -n hw.memsize 2>/dev/null)"
            if [[ -n "$free_pct" && -n "$total_bytes" ]]; then
                free_kb=$(( total_bytes / 1024 * free_pct / 100 ))
            else
                free_kb="$(vm_stat 2>/dev/null | awk -v ps="$(sysctl -n hw.pagesize 2>/dev/null || echo 4096)" '
                    /Pages free/ {f=$3} /Pages inactive/ {i=$3}
                    END {gsub(/\./,"",f); gsub(/\./,"",i); if (f=="") exit 1; print int((f+i)*ps/1024)}')" || free_kb=""
            fi
            ;;
        Linux)
            free_kb="$(awk '/MemAvailable/ {print $2}' /proc/meminfo 2>/dev/null)"
            ;;
    esac
    printf '%s' "$free_kb"
}

# The memory the gate's checks may use together, in KB: nine tenths of what is free, the
# rest left for the dispatcher, the shell and the host. ELISA_GATE_MEMORY_KB overrides it.
gate_memory_budget_kb() {
    if [[ -n "${ELISA_GATE_MEMORY_KB:-}" ]]; then
        printf '%s' "$ELISA_GATE_MEMORY_KB"
        return
    fi
    local free_kb
    free_kb="$(gate_free_memory_kb)"
    if [[ -n "$free_kb" ]]; then
        printf '%s' $((free_kb / 10 * 9))
    fi
}

# How many checks run at once: one per 3 GB free, at most one per core. The dispatcher also
# admits each check by the peak it is expected to reach (gate_check_memory.py), so large
# checks run fewer at a time than this.
gate_jobs_by_memory() {
    local free_kb gb
    free_kb="$(gate_free_memory_kb)"
    # Unknown host: use a fixed default rather than guessing.
    [[ -z "$free_kb" ]] && { echo 6; return; }
    gb=$((free_kb / 1048576))
    # ~3 GB of headroom per concurrent check, floor of 2 so a loaded host still finishes.
    # Ceiling: the core count. ELISA_GATE_JOBS still overrides.
    local n=$((gb / 3)) cores
    cores="$( (nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 6) )"
    # A container quota beats the visible core count. When cgroup `cpu.max` grants fewer
    # CPUs than the host advertises, a pool sized by the advertised cores is throttled in
    # every period. Size the pool by the quota, rounded up, or the gate thrashes.
    if [[ -r /sys/fs/cgroup/cpu.max ]]; then
        local quota period
        read -r quota period < /sys/fs/cgroup/cpu.max
        if [[ "$quota" != max && -n "$period" && "$period" -gt 0 ]]; then
            local q=$(( (quota + period - 1) / period ))
            (( q < cores )) && cores=$q
        fi
    fi
    (( n < 2 )) && n=2
    (( n > cores )) && n=$cores
    echo "$n"
}
