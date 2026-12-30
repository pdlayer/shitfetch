/* Native ABI verification, no privileged access or device opening. */
#include <sys/types.h>
#include <sys/mount.h>
#include <sys/pciio.h>
#include <sys/time.h>
#include <sys/fcntl.h>
#include <vm/vm_param.h>
#include <dlfcn.h>
#include <stddef.h>

#include <sys/socket.h>
#include <netinet/in.h>
#include <ifaddrs.h>

_Static_assert(sizeof(void *) == 8, "LP64");
_Static_assert(CLOCK_MONOTONIC == 4, "monotonic clock");
_Static_assert(O_CLOEXEC == 0x00100000, "close-on-exec");
_Static_assert(STATFS_VERSION == 0x20140518, "statfs version");
_Static_assert(sizeof(struct statfs) == 2352, "statfs stride");
_Static_assert(offsetof(struct statfs, f_bsize) == 16, "block size");
_Static_assert(offsetof(struct statfs, f_blocks) == 32, "block count");
_Static_assert(offsetof(struct statfs, f_bavail) == 48, "available");
_Static_assert(offsetof(struct statfs, f_fsid) == 200, "fsid");
_Static_assert(offsetof(struct statfs, f_fstypename) == 288, "fstype");
_Static_assert(offsetof(struct statfs, f_mntonname) == 1328, "mount point");
_Static_assert(XSWDEV_VERSION == 2, "swap version");
_Static_assert(sizeof(struct xswdev) == 32, "swap stride");
_Static_assert(offsetof(struct xswdev, xsw_nblks) == 20, "swap size");
_Static_assert(offsetof(struct xswdev, xsw_used) == 24, "swap used");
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
    return dlvsym(RTLD_DEFAULT, "getmntinfo", "FBSD_1.5") == NULL;
}
