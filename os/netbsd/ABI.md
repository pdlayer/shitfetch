# NetBSD amd64

The backend follows the Zig reference at `1754368`. It obtains OS and host
information from sysctl, RAM/swap from UVMEXP2, local pkgsrc packages,
mounts from the versioned `__getmntinfo90`, GPU names from kernel boot logs,
battery readings from the local envsys property list, and display modes
from read-only DRM queries. No external command is needed.

The layout and constants were checked against official NetBSD 10 headers:
[statvfs.h](https://github.com/NetBSD/src/blob/netbsd-10/sys/sys/statvfs.h),
[fstypes.h](https://github.com/NetBSD/src/blob/netbsd-10/sys/sys/fstypes.h),
[uvm_extern.h](https://github.com/NetBSD/src/blob/netbsd-10/sys/uvm/uvm_extern.h),
[uvm_param.h](https://github.com/NetBSD/src/blob/netbsd-10/sys/uvm/uvm_param.h),
[envsys.h](https://github.com/NetBSD/src/blob/netbsd-10/sys/sys/envsys.h),
[fcntl.h](https://github.com/NetBSD/src/blob/netbsd-10/sys/sys/fcntl.h) and
[drm_mode.h](https://github.com/NetBSD/src/blob/netbsd-10/sys/external/bsd/drm2/dist/include/uapi/drm/drm_mode.h).

Unavailable physical core counts, cache sizes, CPU feature data, battery or
display data are omitted. Display-mode information does not promise that
an inactive connector is currently displaying that mode. Runtime device and
filesystem behavior requires actual NetBSD testing.

Native ABI and parser checks (with CLAIR and CLAIR_STD set):
```sh
cc -std=c11 os/netbsd/abi_check.c -o /tmp/nbabi
/tmp/nbabi
"$CLAIR" compiler os/netbsd/test.clr --std "$CLAIR_STD" --vérifier-mémoire -o /tmp/nbtest
/tmp/nbtest
make test CLAIR="$CLAIR" CLAIR_STD="$CLAIR_STD"
```
