# DragonFly BSD (amd64)

The detector follows the original Zig backend at 1754368 but uses the DragonFly
6.4 ABI, not FreeBSD's versioned structures. ARM is not a DragonFly target.
The native probe requires no root permissions. Unavailable metrics are left
unknown/absent; detection doesn't enable devices, change settings or install packages.

- [Kernel environment](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/sys/sys/kenv.h):
  KENV_GET reads SMBIOS properties for hardware model; falls back to hostname.
- [VM counters](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/sys/vm/vm_meter.c):
  RAM uses managed pages minus free, inactive and cache pages. Independently
  read counters can race; clamp differences. [Swap](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/sys/vm/swap_pager.c)
  reports vm.swap_size and vm.swap_free in pages; multiply by hardware page size.
- [CPU topology](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/sys/kern/subr_cpu_topology.c):
  count distinct (physical_id, core_id) pairs only when every logical CPU has
  both IDs. hw.clockrate is in MHz. Cache sizes / ISA detail not exposed here.
- [getmntinfo](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/lib/libc/gen/getmntinfo.c)
  returns a libc-owned array of [struct statfs](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/sys/sys/mount.h):
  320-byte stride, 16-byte filesystem type and 80-byte mount point, signed
  block counts. No FreeBSD symbol version or FreeBSD statfs layout. Default
  root mount only; all-mounts mode filters pseudo and duplicate filesystems.
- [PCI enumeration](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/sys/sys/pciio.h)
  uses read-only /dev/pci (class 3), optional pci.ids names and dmesg.boot
  fallback. [DRM/KMS](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/sys/dev/drm/include/uapi/drm/drm_mode.h)
  reports the first active CRTC via GETRESOURCES/GETCRTC; failure to access a
  device is not treated as a detected resolution. Native O_CLOEXEC = 0x20000.
- [ACPI](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/sys/dev/acpica/acpi_battery.c)
  exposes units, life, state and remaining minutes. Local packages are counted
  with a fixed installed pkg query; no package bootstrap or network access.
- [clock_gettime](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/sys/sys/time.h)
  has CLOCK_MONOTONIC = 4. [getifaddrs](https://github.com/DragonFlyBSD/DragonFlyBSD/blob/DragonFly_RELEASE_6_4/include/ifaddrs.h)
  and the BSD sockaddr layout are used for local IPv4. Native system zlib
  uses the LP64 streaming adapter.

On a DragonFly host run `CLAIR=/absolute/path/to/clair CLAIR_STD=/absolute/path/to/std ./os/dragonfly/test.sh`
to validate libc layouts against the installed headers and run OS/RAM/disk
and parser probes. The pure parser fixture also runs independently on Linux.
An ELF cross-build does not prove a working native loader/driver.
