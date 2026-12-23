#include "cpty.h"

#include <errno.h>
#include <fcntl.h>
#include <paths.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <unistd.h>

// 为什么不直接 posix_spawn：它的 POSIX_SPAWN_SETSID 在文件动作之后才生效，没有办法让子进程以会话首进程的身份
// 打开终端，也就拿不到控制终端 —— zsh 里没有作业控制，Ctrl-C 也没人收。
// 所以先 fork，在子进程里建会话、开终端，再用 posix_spawn 原地换成目标程序（SETEXEC）。
// 主进程是多线程的，fork 出来的子进程里只能碰 async-signal-safe 的函数：要分配内存的都提前在父进程里备好。

static void run_child(const char *slave_path, char *const directories[], char *const candidates[], char *const argv[], char *script_argv[],
                      char *const envp[], const posix_spawn_file_actions_t *actions, const posix_spawnattr_t *attributes) {
    setsid();
    int slave = open(slave_path, O_RDWR);           // 会话首进程第一次打开终端，它就成了控制终端
    if (slave < 0) return;
    while (*directories && **directories && chdir(*directories) != 0) directories++;
    if (!*directories) return;
    for (int fd = 0; fd <= 2; fd++) {
        if (dup2(slave, fd) < 0) return;
    }
    for (; *candidates; candidates++) {
        if (posix_spawn(NULL, *candidates, actions, attributes, argv, envp) != ENOEXEC) continue;
        // 没有 #! 的脚本，execvp 会交给 sh 跑，posix_spawn 不会
        script_argv[1] = *candidates;
        posix_spawn(NULL, _PATH_BSHELL, actions, attributes, script_argv, envp);
        return;
    }
}

pid_t cpty_spawn(const char *slave_path, char *const directories[], char *const candidates[], char *const argv[], char *const envp[]) {
    size_t argc = 0;
    while (argv[argc]) argc++;
    char **script_argv = calloc(argc + 2, sizeof(char *));
    if (!script_argv) return -1;
    script_argv[0] = argv[0];
    for (size_t i = 1; i < argc; i++) script_argv[i + 1] = argv[i];

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    for (int fd = 0; fd <= 2; fd++) posix_spawn_file_actions_addinherit_np(&actions, fd);

    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
    sigset_t all_signals, no_signals;
    sigfillset(&all_signals);
    sigemptyset(&no_signals);
    posix_spawnattr_setsigdefault(&attributes, &all_signals);
    posix_spawnattr_setsigmask(&attributes, &no_signals);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETEXEC | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK);

    // 子进程换成目标程序之前，用的还是主进程的信号处理函数。这时发来的 SIGHUP（窗口刚开就关）会被它吞掉，
    // 所以先全部挡住，等换好了、处理方式也恢复成默认了，再由 posix_spawn 放行。
    sigset_t previous_mask;
    pthread_sigmask(SIG_SETMASK, &all_signals, &previous_mask);
    pid_t pid = fork();
    if (pid == 0) {
        run_child(slave_path, directories, candidates, argv, script_argv, envp, &actions, &attributes);
        _exit(1);
    }
    int error = errno;
    pthread_sigmask(SIG_SETMASK, &previous_mask, NULL);
    posix_spawnattr_destroy(&attributes);
    posix_spawn_file_actions_destroy(&actions);
    free(script_argv);
    errno = error;
    return pid;
}

void cpty_resume_output(int master) {
    ioctl(master, TIOCSTART, 0);
}
