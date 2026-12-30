/* Native ABI verification, no privileged access or device opening. */
#include <sys/types.h>
#include <sys/mount.h>
#include <sys/pciio.h>
#include <sys/time.h>
#include <sys/fcntl.h>
#include <time.h>
#include <sys/kenv.h>
#include <stddef.h>

#include <sys/socket.h>
#include <netinet/in.h>
#include <ifaddrs.h>

_Static_assert(sizeof(void *) == 8, "LP64");
_Static_assert(CLOCK_MONOTONIC == 4, "monotonic clock");
_Static_assert(O_CLOEXEC == 0x00020000, "close-on-exec");
_Static_assert(KENV_GET == 0 && MNT_NOWAIT == 2, "kernel read flags");
_Static_assert(sizeof(struct statfs) == 320, "statfs stride");
_Static_assert(offsetof(struct statfs, f_bsize) == 8, "block size");
_Static_assert(offsetof(struct statfs, f_blocks) == 24, "block count");
_Static_assert(offsetof(struct statfs, f_bavail) == 40, "available");
_Static_assert(offsetof(struct statfs, f_fsid) == 64, "fsid");
_Static_assert(offsetof(struct statfs, f_fstypename) == 104, "fstype");
_Static_assert(offsetof(struct statfs, f_mntonname) == 120, "mount point");
_Static_assert(sizeof(struct pci_conf) == 48, "pci stride");
_Static_assert(offsetof(struct pci_conf, pc_vendor) == 14, "pci vendor");
_Static_assert(offsetof(struct pci_conf, pc_device) == 16, "pci device");
_Static_assert(offsetof(struct pci_conf, pc_class) == 18, "pci class");
_Static_assert(sizeof(struct pci_conf_io) == 48, "pci ioctl size");
_Static_assert(offsetof(struct pci_conf_io, matches) == 24, "pci buffer");
_Static_assert(offsetof(struct pci_conf_io, status) == 40, "pci status");
_Static_assert(PCIOCGETCONF == 0xc0307005UL, "pci ioctl number");

_Static_assert(offsetof(struct ifaddrs, ifa_flags) == 16 &&
               offsetof(struct ifaddrs, ifa_addr) == 24, "ifaddrs LP64");
_Static_assert(offsetof(struct sockaddr, sa_family) == 1 &&
               offsetof(struct sockaddr_in, sin_addr) == 4, "BSD IPv4 ABI");

int main(void) {
    struct statfs *mounts = NULL;
    return getmntinfo(&mounts, MNT_NOWAIT) < 1 || mounts == NULL;
}
