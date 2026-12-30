/* Native OpenBSD/amd64 ABI check: cc -std=gnu11 test_abi.c -o /tmp/test_abi */
#include <sys/types.h>
#include <sys/time.h>
#include <sys/sysctl.h>
#include <sys/mount.h>
#include <sys/ioctl.h>
#include <sys/fcntl.h>
#include <sys/socket.h>
#include <uvm/uvmexp.h>
#include <machine/apmvar.h>
#include <dev/wscons/wsconsio.h>
#include <stddef.h>

#include <sys/socket.h>
#include <netinet/in.h>
#include <ifaddrs.h>

_Static_assert(CLOCK_MONOTONIC == 3 && offsetof(struct sockaddr, sa_family) == 1, "clock/socket ABI");
_Static_assert(CTL_KERN == 1 && KERN_OSRELEASE == 2 && CTL_VM == 2 &&
    VM_UVMEXP == 4 && CTL_HW == 6 && HW_VENDOR == 14 && HW_PRODUCT == 15 &&
    HW_NCPUONLINE == 25 && HW_CPUSPEED == 12 && HW_NCPUFOUND == 21, "MIB");
_Static_assert(offsetof(struct uvmexp, pagesize) == 0 &&
    offsetof(struct uvmexp, npages) == 12 &&
    offsetof(struct uvmexp, active) == 20 &&
    offsetof(struct uvmexp, paging) == 28 &&
    offsetof(struct uvmexp, wired) == 32 &&
    offsetof(struct uvmexp, swpages) == 104 &&
    offsetof(struct uvmexp, swpginuse) == 108, "UVM");
_Static_assert(sizeof(struct statfs) == 568 && offsetof(struct statfs, f_bsize) == 4 &&
    offsetof(struct statfs, f_blocks) == 16 && offsetof(struct statfs, f_bavail) == 32 &&
    offsetof(struct statfs, f_fsid) == 96 && offsetof(struct statfs, f_fstypename) == 120 &&
    offsetof(struct statfs, f_mntonname) == 136 && MNT_NOWAIT == 2, "statfs");
_Static_assert(sizeof(struct apm_power_info) == 32 && APM_IOC_GETPOWER == 0x40204103 &&
    offsetof(struct apm_power_info, battery_life) == 2 &&
    offsetof(struct apm_power_info, minutes_left) == 4 &&
    APM_BATT_CHARGING == 3 && APM_BATTERY_ABSENT == 4, "APM");
_Static_assert((WSDISPLAYIO_GINFO == 0x40105741 || WSDISPLAYIO_GINFO == 0x40185741) &&
    offsetof(struct wsdisplay_fbinfo, height) == 0 &&
    offsetof(struct wsdisplay_fbinfo, width) == 4, "wsdisplay");
_Static_assert((O_RDONLY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC) == 0x18004, "open flags");

_Static_assert(offsetof(struct ifaddrs, ifa_flags) == 16 &&
               offsetof(struct ifaddrs, ifa_addr) == 24, "ifaddrs LP64");
_Static_assert(offsetof(struct sockaddr, sa_family) == 1 &&
               offsetof(struct sockaddr_in, sin_addr) == 4, "BSD IPv4 ABI");

int main(void) { return 0; }
