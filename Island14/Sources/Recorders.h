// SPDX-License-Identifier: MIT
//
// replayd asks once whether there is an island, and if it started before the
// island was switched on, keeps sending neither a recording's time nor that it
// was saved to it: a spinner and 00:00 stay in the island. It and ReplayKitAngel,
// which draws that island, start again when next needed, so they are ended when
// the island is switched and when SpringBoard starts.
#import <errno.h>
#import <signal.h>
#import <stdlib.h>
#import <string.h>
#import <sys/sysctl.h>

// Ends them, telling ended of each: name, pid, and 0 or errno.
static inline void IBEndRecorders(void (^ended)(const char *name, int pid, int error)) {
    int mib[] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size == 0) {
        return;
    }
    size += size / 8; // more may start meanwhile
    struct kinfo_proc *processes = malloc(size);
    if (processes == NULL || sysctl(mib, 3, processes, &size, NULL, 0) != 0) {
        free(processes);
        return;
    }
    for (size_t i = 0; i < size / sizeof(*processes); i++) {
        const char *name = processes[i].kp_proc.p_comm;
        int pid = processes[i].kp_proc.p_pid;
        if (strcmp(name, "replayd") == 0 || strcmp(name, "ReplayKitAngel") == 0) {
            int error = kill(pid, SIGKILL) == 0 ? 0 : errno;
            if (ended != NULL) {
                ended(name, pid, error);
            }
        }
    }
    free(processes);
}
