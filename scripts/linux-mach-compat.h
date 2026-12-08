// linux-mach-compat.h — CPU family constants missing from the theos
// iPhoneOS16.5 SDK (values verified against xnu-12377 osfmk/mach/machine.h
// and llvm/lib/TargetParser/Host.cpp — both upstream agree).
//
// Forced-in via clang -include by scripts/linux-build.sh only on the Linux
// toolchain; the macOS/CI SDK (Xcode 26.x) already defines all of these, and
// the #ifndef guards make double definition impossible.
#ifndef LINUX_MACH_COMPAT_H
#define LINUX_MACH_COMPAT_H

#ifndef CPUFAMILY_ARM_EVEREST_SAWTOOTH
#define CPUFAMILY_ARM_EVEREST_SAWTOOTH 0x8765edea // A16
#endif

#ifndef CPUFAMILY_ARM_IBIZA
#define CPUFAMILY_ARM_IBIZA 0xfa33415e // M3
#endif

#ifndef CPUFAMILY_ARM_COLL
#define CPUFAMILY_ARM_COLL 0x2876f5b5 // A17 Pro
#endif

#ifndef CPUFAMILY_ARM_DONAN
#define CPUFAMILY_ARM_DONAN 0x6f5129ac // M4
#endif

#ifndef CPUFAMILY_ARM_BRAVA
#define CPUFAMILY_ARM_BRAVA 0x17d5b93a // M4 Pro/Max
#endif

#ifndef CPUFAMILY_ARM_TAHITI
#define CPUFAMILY_ARM_TAHITI 0x75d4acb9 // A18 Pro
#endif

#ifndef CPUFAMILY_ARM_TUPAI
#define CPUFAMILY_ARM_TUPAI 0x204526d0 // A18
#endif

#endif /* LINUX_MACH_COMPAT_H */
