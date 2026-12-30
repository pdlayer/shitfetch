# FreeBSD detectors

Port of the 1754368 Zig backend to Clair LP64 (x86_64/aarch64).
FreeBSD 14.3 headers are the baseline:

- [clock IDs](https://github.com/freebsd/freebsd-src/blob/releng/14.3/sys/sys/_clock_id.h)
  and BSD socket address family at byte 1.
- [sysctl](https://github.com/freebsd/freebsd-src/blob/releng/14.3/sys/sys/sysctl.h)
  and [kenv](https://github.com/freebsd/freebsd-src/blob/releng/14.3/sys/sys/kenv.h):
  system information, VM counts, SMBIOS, ACPI battery, CPU threads/frequency.
- [vm_param.h](https://github.com/freebsd/freebsd-src/blob/releng/14.3/sys/vm/vm_param.h)
  and [swap_pager.c](https://github.com/freebsd/freebsd-src/blob/releng/14.3/sys/vm/swap_pager.c):
  swap information version 2, length 32; each returned device is validated.
- [mount.h](https://github.com/freebsd/freebsd-src/blob/releng/14.3/sys/sys/mount.h)
  and [libc/gen/Symbol.map](https://github.com/freebsd/freebsd-src/blob/releng/14.3/lib/libc/gen/Symbol.map):
  current INO64 getmntinfo (FBSD_1.5) explicitly selected via dlvsym because
  Clair ELF imports aren't symbol-versioned. statfs stride 2352. Duplicate
  filesystem IDs and pseudo-filesystems suppressed, negative available
  blocks clamped before unsigned conversion.
- [pciio.h](https://github.com/freebsd/freebsd-src/blob/releng/14.3/sys/sys/pciio.h)
  and [ioccom.h](https://github.com/freebsd/freebsd-src/blob/releng/14.3/sys/sys/ioccom.h):
  read-only PCI enumeration, real FreeBSD PCIOCGETCONF and current struct
  stride (unlike the previous Zig declaration). Optional pci.ids database;
  fallback to dmesg.boot when device enumeration is unavailable.
- DRM/KMS UAPI [drm_mode.h](https://github.com/torvalds/linux/blob/v6.6/include/uapi/drm/drm_mode.h)
  and [drm.h](https://github.com/torvalds/linux/blob/v6.6/include/uapi/drm/drm.h):
  read-only active CRTC mode query on drm-kmod; absent/permission-restricted
  driver returns no display. No EDID/name and no inactive preferred-mode
  guess. Outputs first active CRTC, matching one-display summary.
- Packages: local installed package database, via existing
  /usr/local/sbin/pkg query; fixed command, no shell interpolation, no pkg
  bootstrap or remote repository command. If pkg/database absent, unknown.
- CPU details unavailable from the previous Zig BSD backend (physical
  cores, cache sizes, x86 family/model/flags) remain unknown, never invented.

Native test: CLAIR=/absolute/clair CLAIR_STD=/absolute/std os/freebsd/test.sh.
The C fixture verifies the documented ABI and dynamic symbol version.
The Clair fixture exercises pure parsers/formatting, OS and actual disk/VM
reads. Cross-compiled principal.clr with memory checks for both FreeBSD
architectures; native execution is not yet verified.
