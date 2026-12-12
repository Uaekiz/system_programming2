#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include "redirection.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int redirect_fd_to_file(const char *filename, int flags, mode_t mode, int target_fd) {
    if (filename == NULL || target_fd < 0) {
        fprintf(stderr, "minishell: invalid redirection parameters\n");
        return -1;
    }

    int fd;
    if ((flags & O_CREAT) != 0) {
        fd = open(filename, flags, mode);
    } else {
        fd = open(filename, flags);
    }

    if (fd < 0) {
        fprintf(stderr, "minishell: %s: %s\n", filename, strerror(errno));
        return -1;
    }

    /*
     * Eger open() zaten hedef fd'yi dondurduyse (ornegin N> ile acilan fd 3),
     * dup2 ve close cagirmaya gerek yoktur; kapatirsak hedef fd kaybolur.
     */
    if (fd != target_fd) {
        if (dup2(fd, target_fd) < 0) {
            fprintf(stderr, "minishell: dup2(%d, %d): %s\n",
                    fd, target_fd, strerror(errno));
            close(fd);
            return -1;
        }
        if (close(fd) < 0) {
            fprintf(stderr, "minishell: close(%d): %s\n", fd, strerror(errno));
            return -1;
        }
    }

    return 0;
}

int apply_redirections(const redirection_t *redirs, int count) {
    if (redirs == NULL || count <= 0) {
        return 0;
    }

    /* Yonlendirmeleri kesinlikle soldan saga sirayla uygula */
    for (int i = 0; i < count; i++) {
        const redirection_t *r = &redirs[i];

        switch (r->type) {
            case REDIR_INPUT:
                if (redirect_fd_to_file(r->filename, O_RDONLY, 0, r->src_fd) != 0) {
                    return -1;
                }
                break;

            case REDIR_OUTPUT_TRUNC:
                if (redirect_fd_to_file(r->filename, O_WRONLY | O_CREAT | O_TRUNC,
                                        0666, r->src_fd) != 0) {
                    return -1;
                }
                break;

            case REDIR_OUTPUT_APPEND:
                if (redirect_fd_to_file(r->filename, O_WRONLY | O_CREAT | O_APPEND,
                                        0666, r->src_fd) != 0) {
                    return -1;
                }
                break;

            case REDIR_DUP_FD:
                if (r->src_fd < 0 || r->target_fd < 0) {
                    fprintf(stderr, "minishell: invalid file descriptor redirection\n");
                    return -1;
                }
                if (r->src_fd == r->target_fd) {
                    if (fcntl(r->target_fd, F_GETFD) < 0) {
                        fprintf(stderr, "minishell: %d: %s\n",
                                r->target_fd, strerror(errno));
                        return -1;
                    }
                } else {
                    if (dup2(r->target_fd, r->src_fd) < 0) {
                        fprintf(stderr, "minishell: dup2(%d, %d): %s\n",
                                r->target_fd, r->src_fd, strerror(errno));
                        return -1;
                    }
                }
                break;

            default:
                fprintf(stderr, "minishell: unknown redirection type\n");
                return -1;
        }
    }

    return 0;
}

void free_redirections(redirection_t *redirs, int count) {
    if (redirs == NULL || count <= 0) {
        return;
    }

    for (int i = 0; i < count; i++) {
        free(redirs[i].filename);
        redirs[i].filename = NULL;
    }
}
