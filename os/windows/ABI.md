# Windows detectors (x64 and ARM64)

The backend ports the 1754368 Zig implementation with native Windows
Unicode APIs, rather than parsing localized command output. No extra
runtime dependency or subprocess is used.

Sources for the native ABI: Microsoft Windows SDK
[winnt.h](https://github.com/microsoft/win32metadata/blob/main/generation/WinSDK/RecompiledIdlHeaders/um/winnt.h),
[wingdi.h](https://github.com/microsoft/win32metadata/blob/main/generation/WinSDK/RecompiledIdlHeaders/um/wingdi.h),
[sysinfoapi.h](https://github.com/microsoft/win32metadata/blob/main/generation/WinSDK/RecompiledIdlHeaders/um/sysinfoapi.h)
and official API documentation:

- OS version [RtlGetVersion](https://learn.microsoft.com/en-us/windows/win32/devnotes/rtlgetversion)
  with OSVERSIONINFOEXW (distinguishes server/workstation); hostname via
  GetComputerNameW.
- Memory [GlobalMemoryStatusEx](https://learn.microsoft.com/en-us/windows/win32/api/sysinfoapi/nf-sysinfoapi-globalmemorystatusex);
  pagefile usage [EnumPageFilesW](https://learn.microsoft.com/en-us/windows/win32/api/psapi/nf-psapi-enumpagefilesw)
  and [ENUM_PAGE_FILE_INFORMATION](https://learn.microsoft.com/en-us/windows/win32/api/psapi/ns-psapi-enum_page_file_information);
  actual pagefile sizes/usage, not commitment limit estimates.
- CPU model RegGetValueW (ProcessorNameString), frequency from ~MHz;
  [GetLogicalProcessorInformationEx](https://learn.microsoft.com/en-us/windows/win32/api/sysinfoapi/nf-sysinfoapi-getlogicalprocessorinformationex),
  [CACHE_RELATIONSHIP](https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-cache_relationship)
  and GetActiveProcessorCount. Cache values are largest single instance per
  level/type, not summed over cores. Feature flags are the features
  exposed by IsProcessorFeaturePresent.
- GPU enumeration [EnumDisplayDevicesW](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-enumdisplaydevicesw)
  ignores mirroring drivers; primary display mode via EnumDisplaySettingsW.
  Monitor EDID/model not shown (dimensions and refresh rate are real).
- Storage via GetLogicalDrives, GetDriveTypeW, GetDiskFreeSpaceExW and
  GetVolumeInformationW. Fixed drives only; default system drive and
  optional all drives. Battery via GetSystemPowerStatus.
- Package counters for Scoop, Chocolatey, MSYS2 pacman (local database
  directories), and Cygwin installed.db. These match the original package
  managers; no winget query or package manager launch. Directory enumeration
  and environment lookup are UTF-16, then converted to UTF-8.
- Parent process/shell via Toolhelp32; locale via GetUserDefaultLocaleName.

Windows ABI assertions in abi_test.c cover sizes, alignment-sensitive
offsets and record headers. Compile with cl /std:c11 abi_test.c or
gcc -std=c11 abi_test.c on a Windows SDK/mingw toolchain.
Run the Clair fixture on Windows:
`clair compiler os/windows/test.clr --std PATH_TO_STD --vérifier-mémoire -o test.exe`
then execute test.exe. The fixture checks conversions, OS classification,
memory formatting and actual system queries. Cross compilation passed for
both Windows architectures; native execution not yet verified here.
