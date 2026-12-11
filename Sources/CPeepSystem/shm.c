#include "CPeepSystem.h"

#include <fcntl.h>
#include <sys/mman.h>

// macOS's shm_open refuses O_CLOEXEC (EINVAL), so close-on-exec is set after.
static int close_on_exec(int descriptor) {
    if (descriptor >= 0) {
        fcntl(descriptor, F_SETFD, FD_CLOEXEC);
    }
    return descriptor;
}

int peep_shm_create(const char *name) {
    return close_on_exec(shm_open(name, O_CREAT | O_EXCL | O_RDWR, 0600));
}

int peep_shm_open_existing(const char *name) {
    return close_on_exec(shm_open(name, O_RDONLY));
}
