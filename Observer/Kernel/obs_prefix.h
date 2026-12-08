// obs_prefix.h —— 等价于 kfund 原工程的 Prefix.pch
// 所有内核模块文件都会被强制先包含它，避免 uint64_t / uid_t / mode_t 未定义
#ifndef OBS_PREFIX_H
#define OBS_PREFIX_H

#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdbool.h>
#include <errno.h>
#include <unistd.h>

#include <sys/types.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/attr.h>
#include <sys/ioctl.h>

#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>

#include <pthread.h>
#include <semaphore.h>
#include <dlfcn.h>

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#endif

#endif /* OBS_PREFIX_H */
