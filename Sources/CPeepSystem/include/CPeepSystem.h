// System calls Swift can't make itself. `shm_open` is variadic (its mode is a variadic
// argument), and Swift imports no variadic C function.
#ifndef CPEEPSYSTEM_H
#define CPEEPSYSTEM_H

/// Creates the POSIX shared memory object `name` (it must not exist), readable and writable by
/// the owner only, and returns a descriptor open for reading and writing, or -1 with `errno`.
int peep_shm_create(const char *name);

/// Opens the existing object `name` read-only, or -1 with `errno`.
int peep_shm_open_existing(const char *name);

#endif
