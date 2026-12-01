// Placeholder process named TangentHub: Pomfort apps only connect to the Hub port when a process
// with this name runs. It watches Panel Hub (its parent): if Panel Hub disappears without
// stopping it (crash, force quit), it restores the real Tangent Hub and exits.
// Usage: TangentHub [<launchd domain> <Tangent Hub LaunchAgent plist>]
#include <unistd.h>

int main(int argc, char *argv[]) {
    pid_t parent = getppid();
    while (getppid() == parent) sleep(1);
    if (argc == 3) execl("/bin/launchctl", "launchctl", "bootstrap", argv[1], argv[2], (char *)0);
    return 0;
}
