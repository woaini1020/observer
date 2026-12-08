// obs_kernel.c —— kfund 内核读写封装
// 目标：iOS 16.x 拿到 kernel r/w，用于进程外读取游戏内存（不注入、不改游戏）

#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

// libkfd 失败时会 sleep(30)+exit(1)，这里劫持成 longjmp，避免把宿主 App 直接杀掉
static jmp_buf g_jb;
static volatile int g_jb_active = 0;
void obs_kfd_exit_hook(int code);

#define exit obs_kfd_exit_hook
#include "libkfd/libkfd.h"
#undef exit

#include "kpf/patchfinder.h"
#include "fun/krw.h"

static uint64_t g_kfd = 0;
static char g_status[256] = "未初始化";

void obs_kfd_exit_hook(int code)
{
    if (g_jb_active) {
        longjmp(g_jb, 1);          // 回到 init 里处理
    }
    // 无 longjmp 上下文时静默返回，避免杀进程
}

/// 返回状态字符串（供 UI 显示）
const char *obs_kernel_init(void)
{
    if (g_kfd) {
        snprintf(g_status, sizeof(g_status), "已就绪 kfd=0x%llx", (unsigned long long)g_kfd);
        return g_status;
    }

    int iosMajor = 0, iosMinor = 0;
    // 由 Swift 侧传入更准确，这里用编译期兜底
    iosMajor = 16;

    // 16.0 - 16.3: physpuppet；16.4 - 16.5: smith；16.6+: landa
    uint64_t puaf = puaf_physpuppet;
    uint64_t kread_m = kread_kqueue_workloop_ctl;
    uint64_t kwrite_m = kwrite_dup;

    if (setjmp(g_jb) == 0) {
        g_jb_active = 1;
        g_kfd = kopen(2048, puaf, kread_m, kwrite_m);
        g_jb_active = 0;
    } else {
        g_jb_active = 0;
        g_kfd = 0;
        snprintf(g_status, sizeof(g_status), "kopen 失败（exploit 不适用或已修补）");
        return g_status;
    }

    if (!g_kfd) {
        snprintf(g_status, sizeof(g_status), "kopen 返回 0");
        return g_status;
    }

    // 内核基址 + 动态 patchfinder
    uint64_t kbase = get_vm_kernel_link_addr();
    if (setjmp(g_jb) == 0) {
        g_jb_active = 1;
        run_kfd_patchfinder(g_kfd, kbase);
        g_jb_active = 0;
    } else {
        g_jb_active = 0;
        snprintf(g_status, sizeof(g_status), "kopen OK(0x%llx) 但 patchfinder 失败",
                 (unsigned long long)g_kfd);
        return g_status;
    }

    snprintf(g_status, sizeof(g_status), "内核读写就绪 · kfd=0x%llx · kbase=0x%llx",
             (unsigned long long)g_kfd, (unsigned long long)kbase);
    return g_status;
}

/// 读内核虚拟地址
int obs_kernel_read(uint64_t kaddr, void *dst, uint64_t size)
{
    if (!g_kfd || !dst || size == 0) return -1;
    if (setjmp(g_jb) == 0) {
        g_jb_active = 1;
        kread(g_kfd, kaddr, dst, size);
        g_jb_active = 0;
        return 0;
    }
    g_jb_active = 0;
    return -2;
}

/// 写内核虚拟地址
int obs_kernel_write(uint64_t kaddr, const void *src, uint64_t size)
{
    if (!g_kfd || !src || size == 0) return -1;
    if (setjmp(g_jb) == 0) {
        g_jb_active = 1;
        kwrite(g_kfd, (void *)src, kaddr, size);
        g_jb_active = 0;
        return 0;
    }
    g_jb_active = 0;
    return -2;
}

int obs_kernel_ready(void) { return g_kfd ? 1 : 0; }
uint64_t obs_kernel_base(void) { return get_vm_kernel_link_addr(); }
