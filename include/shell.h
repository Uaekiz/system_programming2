#ifndef SHELL_H
#define SHELL_H

#include "redirection.h"

typedef struct {
    char **argv;           /* NULL ile sonlanan komut ve arguman dizisi */
    int argc;              /* Arguman sayisi */
    redirection_t *redirs; /* Soldan saga yonlendirme listesi */
    int redir_count;       /* Yonlendirme sayisi */
} command_t;

/* Etkilesimli mini-shell ana dongusunu calistirir. */
int run_shell_loop(void);

/*
 * Girilen satiri argv ve redirs olarak ayristirir.
 * Donus: 1 = gecerli komut, 0 = bos satir, -1 = sozdizimi/bellek hatasi.
 */
int parse_command_line(const char *line, command_t *cmd);

/* Ayristirilmis komutu (yerlesik veya harici) calistirir. */
int execute_command(const command_t *cmd);

/* command_t icindeki tum dinamik bellegi temizler. */
void free_command(command_t *cmd);

#endif /* SHELL_H */