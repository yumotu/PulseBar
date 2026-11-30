#pragma once
#include <stdint.h>
#include <stdbool.h>

typedef struct {
    bool valid;
    char interface_name[32];
    uint64_t received;
    uint64_t sent;
} PBNetworkCounters;

// The primary routed interface only: avoids counting VPN + physical traffic twice.
PBNetworkCounters pb_network_counters(void);

typedef struct {
    int32_t pid;
    int32_t parent_pid;
    uint64_t start_time;
    uint64_t cpu_nanoseconds;
    uint64_t memory_bytes;
    uint64_t read_bytes;
    uint64_t write_bytes;
    char name[256];
    char path[4096];
} PBProcessCounters;

typedef struct {
    PBProcessCounters *items;
    int count;
    int unreadable_count;
    bool valid;
} PBProcessList;

PBProcessList pb_process_list(void);
void pb_free_process_list(PBProcessList list);
