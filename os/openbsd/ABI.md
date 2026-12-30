# OpenBSD amd64

Native read-only detection, based on the original Zig implementation and
OpenBSD headers. No shell subprocesses or hardware state changes.

- [sys/sys/sysctl.h](https://github.com/openbsd/src/blob/master/sys/sys/sysctl.h):
  MIBs for release, hardware vendor/product, CPU population and speed.
- [sys/uvm/uvmexp.h](https://github.com/openbsd/src/blob/master/sys/uvm/uvmexp.h):
  signed 32-bit page counters, VM_UVMEXP=4. RAM usage is active + paging +
  wired, capped at managed pages, as in the original. Swap is in-use pages /
  allocated swap pages. Errors are not silently turned into zero usage.
- [sys/sys/mount.h](https://github.com/openbsd/src/blob/master/sys/sys/mount.h):
  LP64 statfs stride 568, bsize/block/available/fsid/type/mount offsets
  4/16/32/96/120/136. MNT_NOWAIT uses cached stats; negative available blocks
  count as zero; duplicate fsids prefer a shorter mount name.
- [amd64/include/apmvar.h](https://github.com/openbsd/src/blob/master/sys/arch/amd64/include/apmvar.h):
  read-only APM getpower; charging is state 3, absent is state 4.
- [dev/wscons/wsconsio.h](https://github.com/openbsd/src/blob/master/sys/dev/wscons/wsconsio.h)
  and [OpenBSD 7.8 wsdisplay(4)](https://man.openbsd.org/OpenBSD-7.8/wsdisplay.4):
  read framebuffer dimensions via the 24-byte and historical 16-byte forms
  of WSDISPLAYIO_GINFO. This is a console framebuffer, not a DRM connector
  inventory or refresh-rate query. Unavailable on permission failure or a
  text-only console.
- [sys/sys/_time.h](https://github.com/openbsd/src/blob/master/sys/sys/_time.h),
  [sys/sys/fcntl.h](https://github.com/openbsd/src/blob/master/sys/sys/fcntl.h),
  [sys/sys/ioccom.h](https://github.com/openbsd/src/blob/master/sys/sys/ioccom.h):
  clock ID, read-only nonblocking flag set and ioctl ABI.
- [amd64/amd64/identcpu.c](https://github.com/openbsd/src/blob/master/sys/arch/amd64/amd64/identcpu.c)
  and [amd64/amd64/cacheinfo.c](https://github.com/openbsd/src/blob/master/sys/arch/amd64/amd64/cacheinfo.c):
  CPU0 boot-log family/model signature, feature lines and cache descriptors.
  Core count is reported only when distinct topology records cover all
  CPUs discovered by the kernel; cache sizes are for CPU0 and may be rounded
  by the kernel log. Model/caches may be unavailable if the log is unreadable.

GPU names are parsed from VGA and DRM activation descriptions in
`/var/run/dmesg.boot`, as in the original. Packages are counted by directory
in `/var/db/pkg`; the desktop is obtained from session environment only.

Native test commands (with CLAIR and STD pointing to compiler/library):
```sh
cc -std=gnu11 os/openbsd/test_abi.c -o /tmp/obabi
/tmp/obabi
"$CLAIR" compiler os/openbsd/test_detect.clr --std "$STD" --cible x86_64-openbsd --vérifier-mémoire -o /tmp/obtest
/tmp/obtest
```
