/* Optional native NetBSD amd64 check, independent of Clair. */
#define _NETBSD_SOURCE 1
#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>
#include <sys/statvfs.h>
#include <sys/sysctl.h>
#include <uvm/uvm_extern.h>
#include <sys/envsys.h>
#include <prop/proplib.h>
#include <sys/ioctl.h>
#include <fcntl.h>
#include <time.h>

#include <sys/socket.h>
#include <netinet/in.h>
#include <ifaddrs.h>

_Static_assert(sizeof(struct statvfs) == 3296, "statvfs90 size");
_Static_assert(offsetof(struct statvfs, f_frsize) == 16, "fragment size");
_Static_assert(offsetof(struct statvfs, f_blocks) == 32, "block count");
_Static_assert(offsetof(struct statvfs, f_bavail) == 48, "available blocks");
_Static_assert(offsetof(struct statvfs, f_fsidx) == 128, "filesystem ID");
_Static_assert(offsetof(struct statvfs, f_fstypename) == 192, "filesystem type");
_Static_assert(offsetof(struct statvfs, f_mntonname) == 224, "mount point");
_Static_assert(sizeof(((struct statvfs *)0)->f_fstypename) == 32, "type length");
_Static_assert(sizeof(((struct statvfs *)0)->f_mntonname) == 1024, "mount length");
_Static_assert(MNT_NOWAIT == 2, "mount flag");
_Static_assert(CTL_VM == 2 && VM_UVMEXP2 == 5, "UVM query");
_Static_assert(offsetof(struct uvmexp_sysctl, pagesize) == 0, "page size");
_Static_assert(offsetof(struct uvmexp_sysctl, npages) == 24, "page count");
_Static_assert(offsetof(struct uvmexp_sysctl, active) == 40, "active");
_Static_assert(offsetof(struct uvmexp_sysctl, wired) == 64, "wired");
_Static_assert(offsetof(struct uvmexp_sysctl, swpages) == 136, "swap total");
_Static_assert(offsetof(struct uvmexp_sysctl, swpginuse) == 144, "swap use");
_Static_assert(sizeof(struct plistref) == 16, "plistref size");
_Static_assert(ENVSYS_GETDICTIONARY == 0xc0104500UL, "envsys get dictionary");
_Static_assert(CLOCK_MONOTONIC == 3, "monotonic clock");
_Static_assert(O_CLOEXEC == 0x00400000, "close-on-exec flag");

_Static_assert(offsetof(struct ifaddrs, ifa_flags) == 16 &&
               offsetof(struct ifaddrs, ifa_addr) == 24, "ifaddrs LP64");
_Static_assert(offsetof(struct sockaddr, sa_family) == 1 &&
               offsetof(struct sockaddr_in, sin_addr) == 4, "BSD IPv4 ABI");

int main(void) { return 0; }
