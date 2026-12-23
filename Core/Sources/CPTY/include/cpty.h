#ifndef CPTY_H
#define CPTY_H

#include <sys/types.h>

/// 在伪终端从端 `slave_path` 上拉起一个程序：新会话、以这个终端为控制终端、信号全部复位、只继承 0/1/2。
/// `directories` 是依次去试的工作目录，第一个进得去的算数，空串是留在当前目录。
/// `candidates` 是依次去试的程序路径，第一个能执行的算数。
/// 返回子进程 pid；-1 表示连子进程都没建出来（看 errno）。
/// 之后的失败（目录进不去、文件不能执行）表现为子进程以退出码 1 结束，和 node-pty 的 spawn-helper 一样。
pid_t cpty_spawn(const char *slave_path, char *const directories[], char *const candidates[], char *const argv[], char *const envp[]);

/// 输出被 Ctrl+S 停住的话，放行
void cpty_resume_output(int master);

#endif
