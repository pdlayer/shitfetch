/* Optional native Android LP64 fixture (Termux clang). */
#include <stddef.h>
#include <sys/sysinfo.h>
#include <sys/system_properties.h>
#include <time.h>
#include <unistd.h>

_Static_assert(PROP_VALUE_MAX == 92, "property buffer");
_Static_assert(_SC_NPROCESSORS_ONLN == 0x61, "Bionic sysconf number");
_Static_assert(sizeof(struct sysinfo) == 112, "sysinfo size");
_Static_assert(offsetof(struct sysinfo, totalram) == 32, "RAM offset");
_Static_assert(offsetof(struct sysinfo, freeram) == 40, "free RAM offset");
_Static_assert(offsetof(struct sysinfo, totalswap) == 64, "swap offset");
_Static_assert(offsetof(struct sysinfo, freeswap) == 72, "free swap offset");
_Static_assert(offsetof(struct sysinfo, mem_unit) == 104, "unit offset");
int main(void) { return 0; }
