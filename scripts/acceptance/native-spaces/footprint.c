// Per-process physical footprint from the kernel, including process birth and parent identity.
#include <errno.h>
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <mach/mach_time.h>
int main(int argc, char **argv) {
    mach_timebase_info_data_t clock;
    if (mach_timebase_info(&clock) != KERN_SUCCESS || !clock.denom) return 2;
    int children = argc > 1 && strcmp(argv[1], "--children") == 0;
    int first = children ? 2 : 1;
    for (int i = first; i < argc; ++i) {
        char *end = NULL;
        long id = strtol(argv[i], &end, 10);
        if (*end || id <= 1 || id > INT32_MAX) return 2;
        struct proc_bsdinfo proc = {0}, after = {0};
        struct rusage_info_v4 usage = {0};
        if (proc_pidinfo((int)id, PROC_PIDTBSDINFO, 0, &proc, sizeof(proc)) != sizeof(proc) ||
            proc_pid_rusage((int)id, RUSAGE_INFO_V4, (rusage_info_t *)&usage) != 0 ||
            proc_pidinfo((int)id, PROC_PIDTBSDINFO, 0, &after, sizeof(after)) != sizeof(after) ||
            proc.pbi_pid != id || after.pbi_pid != id || proc.pbi_ppid != after.pbi_ppid ||
            proc.pbi_start_tvsec != after.pbi_start_tvsec || proc.pbi_start_tvusec != after.pbi_start_tvusec) return 3;
        printf("%ld %u %llu %llu %llu %llu %llu", id, proc.pbi_ppid, (unsigned long long)proc.pbi_start_tvsec,
               (unsigned long long)proc.pbi_start_tvusec, (unsigned long long)usage.ri_phys_footprint,
               (unsigned long long)(((__uint128_t)usage.ri_user_time * clock.numer) / clock.denom),
               (unsigned long long)(((__uint128_t)usage.ri_system_time * clock.numer) / clock.denom));
        // Optional cumulative CPU of reaped children. Keep the original seven
        // columns unchanged for existing collectors; all CPU columns are ns.
        if (children) printf(" %llu %llu",
               (unsigned long long)(((__uint128_t)usage.ri_child_user_time * clock.numer) / clock.denom),
               (unsigned long long)(((__uint128_t)usage.ri_child_system_time * clock.numer) / clock.denom));
        putchar('\n');
    }
    return argc > first ? 0 : 2;
}
