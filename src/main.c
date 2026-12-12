#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include "shell.h"

#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
    if (argc == 1) {
        return run_shell_loop();
    }

    if (argc == 3 && strcmp(argv[1], "-c") == 0) {
        command_t cmd;
        int parse_rc = parse_command_line(argv[2], &cmd);
        if (parse_rc == 0) {
            return 0;
        }
        if (parse_rc < 0) {
            return 2;
        }

        int status = execute_command(&cmd);
        free_command(&cmd);
        return status;
    }

    fprintf(stderr, "Usage: %s [-c command]\n", argv[0]);
    return 1;
}
