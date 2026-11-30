#include "CPlatform.h"
#include <libproc.h>
#include <sys/resource.h>
#include <mach/mach_time.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

PBProcessList pb_process_list(void) {
    PBProcessList result = {0};
    int capacity = proc_listallpids(NULL, 0);
    if (capacity <= 0 || capacity > 1000000) return result;
    capacity += 256;
    pid_t *pids = calloc((size_t)capacity, sizeof(pid_t));
    if (!pids) return result;
    int count = proc_listallpids(pids, capacity * (int)sizeof(pid_t));
    if (count <= 0) { free(pids); return result; }
    if (count > capacity) count = capacity;
    result.items = calloc((size_t)count, sizeof(PBProcessCounters));
    if (!result.items) { free(pids); return result; }
    mach_timebase_info_data_t timebase;
    if (mach_timebase_info(&timebase) != KERN_SUCCESS || !timebase.denom) {
        free(result.items); free(pids); result.items = NULL; return result;
    }
    result.valid = true;
    for (int i = 0; i < count; i++) {
        if (pids[i] <= 0) continue;
        struct rusage_info_v2 usage = {0};
        if (proc_pid_rusage(pids[i], RUSAGE_INFO_V2, (rusage_info_t *)&usage)) {
            if (errno != ESRCH && errno != ENOENT) result.unreadable_count++;
            continue;
        }
        if (usage.ri_proc_exit_abstime) continue;
        PBProcessCounters *entry = &result.items[result.count++];
        entry->pid = pids[i];
        entry->start_time = usage.ri_proc_start_abstime;
        // rusage CPU times are Mach absolute ticks, not nanoseconds (125/3 on M1).
        __uint128_t ticks = (__uint128_t)usage.ri_user_time + usage.ri_system_time;
        entry->cpu_nanoseconds = (uint64_t)(ticks * timebase.numer / timebase.denom);
        entry->memory_bytes = usage.ri_phys_footprint;
        entry->read_bytes = usage.ri_diskio_bytesread;
        entry->write_bytes = usage.ri_diskio_byteswritten;
        struct proc_bsdinfo bsd = {0};
        if (proc_pidinfo(pids[i], PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) == sizeof(bsd))
            entry->parent_pid = (int32_t)bsd.pbi_ppid;
        proc_pidpath(pids[i], entry->path, sizeof(entry->path));
        if (proc_name(pids[i], entry->name, sizeof(entry->name)) <= 0)
            snprintf(entry->name, sizeof(entry->name), "PID %d", pids[i]);
        entry->name[sizeof(entry->name) - 1] = 0;
        entry->path[sizeof(entry->path) - 1] = 0;
    }
    free(pids);
    return result;
}

void pb_free_process_list(PBProcessList list) { free(list.items); }
