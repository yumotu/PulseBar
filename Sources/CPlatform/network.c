#include "CPlatform.h"
#include <SystemConfiguration/SystemConfiguration.h>
#include <sys/sysctl.h>
#include <sys/socket.h>
#include <net/if.h>
#include <net/route.h>
#include <stdlib.h>
#include <string.h>

static bool primary_interface(char *name, size_t capacity) {
    const CFStringRef keys[] = {
        CFSTR("State:/Network/Global/IPv4"), CFSTR("State:/Network/Global/IPv6")
    };
    for (unsigned i = 0; i < 2; i++) {
        CFPropertyListRef value = SCDynamicStoreCopyValue(NULL, keys[i]);
        bool found = false;
        if (value && CFGetTypeID(value) == CFDictionaryGetTypeID()) {
            CFStringRef interface = CFDictionaryGetValue(value, CFSTR("PrimaryInterface"));
            if (interface && CFGetTypeID(interface) == CFStringGetTypeID())
                found = CFStringGetCString(interface, name, capacity, kCFStringEncodingUTF8);
        }
        if (value) CFRelease(value);
        if (found) return true;
    }
    return false;
}

PBNetworkCounters pb_network_counters(void) {
    PBNetworkCounters result = {0};
    if (!primary_interface(result.interface_name, sizeof(result.interface_name))) return result;
    unsigned index = if_nametoindex(result.interface_name);
    if (!index) return result;
    int mib[] = { CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, (int)index };
    // The route list may grow between sysctl calls. Retry rather than report a spike.
    for (int attempt = 0; attempt < 3; attempt++) {
        size_t size = 0;
        if (sysctl(mib, 6, NULL, &size, NULL, 0) || !size) return result;
        char *buffer = malloc(size);
        if (!buffer) return result;
        if (sysctl(mib, 6, buffer, &size, NULL, 0)) { free(buffer); continue; }
        char *cursor = buffer, *end = buffer + size;
        while ((size_t)(end - cursor) >= sizeof(struct if_msghdr)) {
            struct if_msghdr *header = (struct if_msghdr *)cursor;
            if (!header->ifm_msglen || cursor + header->ifm_msglen > end) break;
            if (header->ifm_type == RTM_IFINFO2 && header->ifm_msglen >= sizeof(struct if_msghdr2)) {
                struct if_msghdr2 *info = (struct if_msghdr2 *)cursor;
                if (info->ifm_index == index && (info->ifm_flags & IFF_UP) && !(info->ifm_flags & IFF_LOOPBACK)) {
                    result.received = info->ifm_data.ifi_ibytes;
                    result.sent = info->ifm_data.ifi_obytes;
                    result.valid = true;
                    break;
                }
            }
            cursor += header->ifm_msglen;
        }
        free(buffer);
        return result;
    }
    return result;
}
