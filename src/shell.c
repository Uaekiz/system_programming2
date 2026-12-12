#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include "shell.h"
#include "dir_manager.h"
#include "file_ops.h"

#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#define MAX_FD_VALUE 1024

static int g_should_exit = 0;
static int g_last_status = 0;

/* =========================================================================
 * Yardimci Bellek ve Sayi Fonksiyonlari
 * ========================================================================= */

static char *dup_str(const char *s) {
    size_t len = strlen(s) + 1U;
    char *copy = (char *)malloc(len);
    if (copy == NULL) {
        return NULL;
    }
    memcpy(copy, s, len);
    return copy;
}

static int parse_fd_number(const char *s, int *out_fd) {
    if (s == NULL || s[0] == '\0') {
        return -1;
    }

    for (size_t i = 0; s[i] != '\0'; i++) {
        if (!isdigit((unsigned char)s[i])) {
            return -1;
        }
    }

    errno = 0;
    char *endptr = NULL;
    long val = strtol(s, &endptr, 10);
    if (errno != 0 || endptr == NULL || *endptr != '\0' ||
        val < 0 || val > MAX_FD_VALUE) {
        return -1;
    }

    *out_fd = (int)val;
    return 0;
}

/* =========================================================================
 * Dinamik String Tamponu ve Token Listesi
 * ========================================================================= */

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} strbuf_t;

static void sb_init(strbuf_t *sb) {
    sb->data = NULL;
    sb->len = 0;
    sb->cap = 0;
}

static int sb_append_char(strbuf_t *sb, char c) {
    if (sb->len + 2U > sb->cap) {
        size_t new_cap = (sb->cap == 0U) ? 32U : (sb->cap * 2U);
        char *new_data = (char *)realloc(sb->data, new_cap);
        if (new_data == NULL) {
            return -1;
        }
        sb->data = new_data;
        sb->cap = new_cap;
    }
    sb->data[sb->len++] = c;
    sb->data[sb->len] = '\0';
    return 0;
}

static char *sb_take_string(strbuf_t *sb) {
    if (sb->data == NULL) {
        return dup_str("");
    }
    char *res = sb->data;
    sb->data = NULL;
    sb->len = 0;
    sb->cap = 0;
    return res;
}

static void sb_free(strbuf_t *sb) {
    free(sb->data);
    sb->data = NULL;
    sb->len = 0;
    sb->cap = 0;
}

typedef enum {
    TOK_WORD = 0,
    TOK_REDIR_IN,
    TOK_REDIR_OUT,
    TOK_REDIR_APPEND,
    TOK_REDIR_DUP
} token_kind_t;

typedef struct {
    token_kind_t kind;
    char *text;
    int fd;
} token_t;

typedef struct {
    token_t *items;
    size_t count;
    size_t cap;
} token_list_t;

static void token_list_init(token_list_t *list) {
    list->items = NULL;
    list->count = 0;
    list->cap = 0;
}

static void token_list_free(token_list_t *list) {
    for (size_t i = 0; i < list->count; i++) {
        free(list->items[i].text);
    }
    free(list->items);
    list->items = NULL;
    list->count = 0;
    list->cap = 0;
}

static int token_list_push(token_list_t *list, token_kind_t kind, char *text, int fd) {
    if (list->count == list->cap) {
        size_t new_cap = (list->cap == 0U) ? 16U : (list->cap * 2U);
        token_t *new_items = (token_t *)realloc(list->items, new_cap * sizeof(token_t));
        if (new_items == NULL) {
            free(text);
            return -1;
        }
        list->items = new_items;
        list->cap = new_cap;
    }

    list->items[list->count].kind = kind;
    list->items[list->count].text = text;
    list->items[list->count].fd = fd;
    list->count++;
    return 0;
}

/* =========================================================================
 * Komut Satiri Sozcukleyici (Lexer) ve Ayristirici (Parser)
 * ========================================================================= */

static int tokenize_line(const char *line, token_list_t *tokens) {
    size_t pos = 0;

    while (line[pos] != '\0') {
        while (line[pos] != '\0' && isspace((unsigned char)line[pos])) {
            pos++;
        }
        if (line[pos] == '\0') {
            break;
        }

        /* Tirnaksiz rakamlar dogrudan < veya > ile birlesiyorsa N>/N</N>&M */
        bool has_explicit_fd = false;
        int explicit_fd = -1;

        if (isdigit((unsigned char)line[pos])) {
            size_t scan = pos;
            while (isdigit((unsigned char)line[scan])) {
                scan++;
            }
            if (line[scan] == '>' || line[scan] == '<') {
                size_t num_len = scan - pos;
                char *num_buf = (char *)malloc(num_len + 1U);
                if (num_buf == NULL) {
                    fprintf(stderr, "minishell: memory allocation failed\n");
                    return -1;
                }
                memcpy(num_buf, line + pos, num_len);
                num_buf[num_len] = '\0';

                if (parse_fd_number(num_buf, &explicit_fd) != 0) {
                    fprintf(stderr, "minishell: syntax error: invalid file descriptor '%s'\n",
                            num_buf);
                    free(num_buf);
                    return -1;
                }
                free(num_buf);
                has_explicit_fd = true;
                pos = scan;
            }
        }

        /* Yonlendirme operatorleri */
        if (line[pos] == '<') {
            int src_fd = has_explicit_fd ? explicit_fd : STDIN_FILENO;
            pos++;
            if (token_list_push(tokens, TOK_REDIR_IN, NULL, src_fd) != 0) {
                fprintf(stderr, "minishell: memory allocation failed\n");
                return -1;
            }
            continue;
        }

        if (line[pos] == '>') {
            int src_fd = has_explicit_fd ? explicit_fd : STDOUT_FILENO;
            if (line[pos + 1] == '>') {
                pos += 2;
                if (token_list_push(tokens, TOK_REDIR_APPEND, NULL, src_fd) != 0) {
                    fprintf(stderr, "minishell: memory allocation failed\n");
                    return -1;
                }
            } else if (line[pos + 1] == '&') {
                pos += 2;
                /* Bitisik hedef fd varsa hemen oku (orn. 2>&1>out.txt durumu) */
                size_t start = pos;
                while (line[pos] != '\0' &&
                       !isspace((unsigned char)line[pos]) &&
                       line[pos] != '<' && line[pos] != '>') {
                    pos++;
                }
                char *target_str = NULL;
                if (pos > start) {
                    size_t len = pos - start;
                    target_str = (char *)malloc(len + 1U);
                    if (target_str == NULL) {
                        fprintf(stderr, "minishell: memory allocation failed\n");
                        return -1;
                    }
                    memcpy(target_str, line + start, len);
                    target_str[len] = '\0';
                }
                if (token_list_push(tokens, TOK_REDIR_DUP, target_str, src_fd) != 0) {
                    fprintf(stderr, "minishell: memory allocation failed\n");
                    return -1;
                }
            } else {
                pos++;
                if (token_list_push(tokens, TOK_REDIR_OUT, NULL, src_fd) != 0) {
                    fprintf(stderr, "minishell: memory allocation failed\n");
                    return -1;
                }
            }
            continue;
        }

        /* Normal arguman / kelime (tek ve cift tirnak destekli) */
        strbuf_t sb;
        sb_init(&sb);

        while (line[pos] != '\0') {
            char c = line[pos];
            if (isspace((unsigned char)c) || c == '<' || c == '>') {
                break;
            }

            if (c == '\'') {
                pos++;
                while (line[pos] != '\0' && line[pos] != '\'') {
                    if (sb_append_char(&sb, line[pos++]) != 0) {
                        sb_free(&sb);
                        fprintf(stderr, "minishell: memory allocation failed\n");
                        return -1;
                    }
                }
                if (line[pos] != '\'') {
                    sb_free(&sb);
                    fprintf(stderr, "minishell: syntax error: unclosed single quote\n");
                    return -1;
                }
                pos++;
            } else if (c == '"') {
                pos++;
                while (line[pos] != '\0' && line[pos] != '"') {
                    if (line[pos] == '\\' &&
                        (line[pos + 1] == '"' || line[pos + 1] == '\\')) {
                        pos++;
                    }
                    if (sb_append_char(&sb, line[pos++]) != 0) {
                        sb_free(&sb);
                        fprintf(stderr, "minishell: memory allocation failed\n");
                        return -1;
                    }
                }
                if (line[pos] != '"') {
                    sb_free(&sb);
                    fprintf(stderr, "minishell: syntax error: unclosed double quote\n");
                    return -1;
                }
                pos++;
            } else if (c == '\\' && line[pos + 1] != '\0') {
                pos++;
                if (sb_append_char(&sb, line[pos++]) != 0) {
                    sb_free(&sb);
                    fprintf(stderr, "minishell: memory allocation failed\n");
                    return -1;
                }
            } else {
                if (sb_append_char(&sb, line[pos++]) != 0) {
                    sb_free(&sb);
                    fprintf(stderr, "minishell: memory allocation failed\n");
                    return -1;
                }
            }
        }

        char *word = sb_take_string(&sb);
        if (word == NULL) {
            fprintf(stderr, "minishell: memory allocation failed\n");
            return -1;
        }
        if (token_list_push(tokens, TOK_WORD, word, -1) != 0) {
            fprintf(stderr, "minishell: memory allocation failed\n");
            return -1;
        }
    }

    return 0;
}

static int append_argv(command_t *cmd, size_t *argv_cap, char *arg) {
    if ((size_t)cmd->argc + 2U > *argv_cap) {
        size_t new_cap = (*argv_cap == 0U) ? 8U : (*argv_cap * 2U);
        char **new_argv = (char **)realloc(cmd->argv, new_cap * sizeof(char *));
        if (new_argv == NULL) {
            free(arg);
            return -1;
        }
        cmd->argv = new_argv;
        *argv_cap = new_cap;
    }
    cmd->argv[cmd->argc++] = arg;
    cmd->argv[cmd->argc] = NULL;
    return 0;
}

static int append_redir(command_t *cmd, size_t *redir_cap,
                        redir_type_t type, int src_fd, int target_fd, char *filename) {
    if ((size_t)cmd->redir_count + 1U > *redir_cap) {
        size_t new_cap = (*redir_cap == 0U) ? 4U : (*redir_cap * 2U);
        redirection_t *new_redirs =
            (redirection_t *)realloc(cmd->redirs, new_cap * sizeof(redirection_t));
        if (new_redirs == NULL) {
            free(filename);
            return -1;
        }
        cmd->redirs = new_redirs;
        *redir_cap = new_cap;
    }

    redirection_t *slot = &cmd->redirs[cmd->redir_count++];
    slot->type = type;
    slot->src_fd = src_fd;
    slot->target_fd = target_fd;
    slot->filename = filename;
    return 0;
}

int parse_command_line(const char *line, command_t *cmd) {
    if (cmd == NULL) {
        return -1;
    }

    cmd->argv = NULL;
    cmd->argc = 0;
    cmd->redirs = NULL;
    cmd->redir_count = 0;

    if (line == NULL) {
        return 0;
    }

    token_list_t tokens;
    token_list_init(&tokens);

    if (tokenize_line(line, &tokens) != 0) {
        token_list_free(&tokens);
        return -1;
    }

    if (tokens.count == 0U) {
        token_list_free(&tokens);
        return 0;
    }

    size_t argv_cap = 0;
    size_t redir_cap = 0;

    for (size_t i = 0; i < tokens.count; i++) {
        token_t *tok = &tokens.items[i];

        if (tok->kind == TOK_WORD) {
            char *arg_copy = dup_str(tok->text);
            if (arg_copy == NULL || append_argv(cmd, &argv_cap, arg_copy) != 0) {
                fprintf(stderr, "minishell: memory allocation failed\n");
                free_command(cmd);
                token_list_free(&tokens);
                return -1;
            }
        } else if (tok->kind == TOK_REDIR_IN ||
                   tok->kind == TOK_REDIR_OUT ||
                   tok->kind == TOK_REDIR_APPEND) {
            if (i + 1U >= tokens.count || tokens.items[i + 1U].kind != TOK_WORD) {
                fprintf(stderr, "minishell: syntax error: missing filename after redirection\n");
                free_command(cmd);
                token_list_free(&tokens);
                return -1;
            }

            const char *fname = tokens.items[++i].text;
            if (fname[0] == '\0') {
                fprintf(stderr, "minishell: syntax error: empty redirection filename\n");
                free_command(cmd);
                token_list_free(&tokens);
                return -1;
            }

            redir_type_t rtype = REDIR_INPUT;
            if (tok->kind == TOK_REDIR_OUT) {
                rtype = REDIR_OUTPUT_TRUNC;
            } else if (tok->kind == TOK_REDIR_APPEND) {
                rtype = REDIR_OUTPUT_APPEND;
            }

            char *fname_copy = dup_str(fname);
            if (fname_copy == NULL ||
                append_redir(cmd, &redir_cap, rtype, tok->fd, -1, fname_copy) != 0) {
                fprintf(stderr, "minishell: memory allocation failed\n");
                free_command(cmd);
                token_list_free(&tokens);
                return -1;
            }
        } else if (tok->kind == TOK_REDIR_DUP) {
            const char *target_s = tok->text;
            if (target_s == NULL) {
                if (i + 1U >= tokens.count || tokens.items[i + 1U].kind != TOK_WORD) {
                    fprintf(stderr,
                            "minishell: syntax error: missing target fd after '>&'\n");
                    free_command(cmd);
                    token_list_free(&tokens);
                    return -1;
                }
                target_s = tokens.items[++i].text;
            }

            int target_fd = -1;
            if (parse_fd_number(target_s, &target_fd) != 0) {
                fprintf(stderr,
                        "minishell: syntax error: invalid target file descriptor '%s'\n",
                        target_s);
                free_command(cmd);
                token_list_free(&tokens);
                return -1;
            }

            if (append_redir(cmd, &redir_cap, REDIR_DUP_FD, tok->fd, target_fd, NULL) != 0) {
                fprintf(stderr, "minishell: memory allocation failed\n");
                free_command(cmd);
                token_list_free(&tokens);
                return -1;
            }
        }
    }

    token_list_free(&tokens);

    if (cmd->argc == 0) {
        fprintf(stderr, "minishell: syntax error: missing command\n");
        free_command(cmd);
        return -1;
    }

    return 1;
}

void free_command(command_t *cmd) {
    if (cmd == NULL) {
        return;
    }

    if (cmd->argv != NULL) {
        for (int i = 0; i < cmd->argc; i++) {
            free(cmd->argv[i]);
        }
        free(cmd->argv);
        cmd->argv = NULL;
    }
    cmd->argc = 0;

    if (cmd->redirs != NULL) {
        free_redirections(cmd->redirs, cmd->redir_count);
        free(cmd->redirs);
        cmd->redirs = NULL;
    }
    cmd->redir_count = 0;
}

/* =========================================================================
 * Yerlesik Kabuk Komutlari (cd, exit) ve Komut Yurutme
 * ========================================================================= */

static int cmd_cd(int argc, char **argv) {
    if (argc > 2) {
        fprintf(stderr, "cd: too many arguments\n");
        return 1;
    }

    const char *target = (argc == 2) ? argv[1] : getenv("HOME");
    if (target == NULL) {
        fprintf(stderr, "cd: HOME not set\n");
        return 1;
    }

    if (chdir(target) != 0) {
        fprintf(stderr, "cd: %s: %s\n", target, strerror(errno));
        return 1;
    }

    return 0;
}

static int cmd_exit(int argc, char **argv) {
    if (argc > 2) {
        fprintf(stderr, "exit: too many arguments\n");
        return 1;
    }

    int code = g_last_status;
    if (argc == 2) {
        errno = 0;
        char *endptr = NULL;
        long val = strtol(argv[1], &endptr, 10);
        if (errno != 0 || endptr == NULL || *endptr != '\0') {
            fprintf(stderr, "exit: numeric argument required: %s\n", argv[1]);
            g_should_exit = 1;
            return 2;
        }
        code = (int)(val & 0xFF);
    }

    g_should_exit = 1;
    return code;
}

typedef int (*builtin_fn_t)(int argc, char **argv);

typedef struct {
    const char *name;
    builtin_fn_t fn;
    bool modifies_shell_state;
} builtin_entry_t;

static const builtin_entry_t BUILTINS[] = {
    { "cd",          cmd_cd,          true  },
    { "exit",        cmd_exit,        true  },
    { "myumask",     cmd_myumask,     true  },
    { "myls",        cmd_myls,        false },
    { "mydu",        cmd_mydu,        false },
    { "mylink",      cmd_mylink,      false },
    { "mysymlink",   cmd_mysymlink,   false },
    { "myreadlink",  cmd_myreadlink,  false },
    { "mychmod",     cmd_mychmod,     false },
    { "myunlink",    cmd_myunlink,    false },
    { "mycat_bench", cmd_mycat_bench, false }
};

static const builtin_entry_t *find_builtin(const char *name) {
    size_t n = sizeof(BUILTINS) / sizeof(BUILTINS[0]);
    for (size_t i = 0; i < n; i++) {
        if (strcmp(BUILTINS[i].name, name) == 0) {
            return &BUILTINS[i];
        }
    }
    return NULL;
}

static int wait_for_child(pid_t pid) {
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno == EINTR) {
            continue;
        }
        perror("minishell: waitpid");
        return 1;
    }

    if (WIFEXITED(status)) {
        return WEXITSTATUS(status);
    }
    if (WIFSIGNALED(status)) {
        return 128 + WTERMSIG(status);
    }
    return 1;
}

/* Kabuk durumunu degistiren (cd, myumask) yerlesik komutlari yonlendirme ile calistirir */
static int run_stateful_builtin_redirected(const builtin_entry_t *b, const command_t *cmd) {
    int n = cmd->redir_count;
    int *saved_fds = (int *)malloc((size_t)n * sizeof(int));
    if (saved_fds == NULL) {
        fprintf(stderr, "minishell: memory allocation failed\n");
        return 1;
    }

    fflush(stdout);
    fflush(stderr);

    for (int i = 0; i < n; i++) {
        int orig = cmd->redirs[i].src_fd;
        int dup_fd = fcntl(orig, F_DUPFD_CLOEXEC, 10);
        if (dup_fd < 0 && errno != EBADF) {
            perror("minishell: fcntl");
            for (int j = 0; j < i; j++) {
                if (saved_fds[j] >= 0) {
                    close(saved_fds[j]);
                }
            }
            free(saved_fds);
            return 1;
        }
        saved_fds[i] = dup_fd; /* -1 ise orig bastan kapaliydi */
    }

    int rc = 1;
    if (apply_redirections(cmd->redirs, n) == 0) {
        rc = b->fn(cmd->argc, cmd->argv);
        fflush(stdout);
        fflush(stderr);
    }

    /* Orijinal dosya taniticilarini ters sirada geri yukle */
    for (int i = n - 1; i >= 0; i--) {
        int orig = cmd->redirs[i].src_fd;
        if (saved_fds[i] >= 0) {
            if (dup2(saved_fds[i], orig) < 0) {
                perror("minishell: dup2 restore");
            }
            close(saved_fds[i]);
        } else {
            close(orig);
        }
    }

    free(saved_fds);
    return rc;
}

int execute_command(const command_t *cmd) {
    if (cmd == NULL || cmd->argc == 0 || cmd->argv == NULL) {
        return 0;
    }

    const builtin_entry_t *b = find_builtin(cmd->argv[0]);
    if (b != NULL) {
        if (cmd->redir_count == 0 || strcmp(b->name, "exit") == 0) {
            return b->fn(cmd->argc, cmd->argv);
        }
        if (b->modifies_shell_state) {
            return run_stateful_builtin_redirected(b, cmd);
        }

        /* Yonlendirmeli yerlesik komutlari kabuk fd'lerini korumak icin alt surecte calistir */
        fflush(stdout);
        fflush(stderr);
        pid_t pid = fork();
        if (pid < 0) {
            perror("minishell: fork");
            return 1;
        }
        if (pid == 0) {
            if (apply_redirections(cmd->redirs, cmd->redir_count) != 0) {
                _exit(1);
            }
            int rc = b->fn(cmd->argc, cmd->argv);
            fflush(stdout);
            fflush(stderr);
            _exit(rc & 0xFF);
        }
        return wait_for_child(pid);
    }

    /* Harici komutlar: fork -> child'da yonlendirme -> execvp -> parent'ta waitpid */
    fflush(stdout);
    fflush(stderr);

    pid_t pid = fork();
    if (pid < 0) {
        perror("minishell: fork");
        return 1;
    }

    if (pid == 0) {
        if (cmd->redir_count > 0) {
            if (apply_redirections(cmd->redirs, cmd->redir_count) != 0) {
                _exit(1);
            }
        }
        execvp(cmd->argv[0], cmd->argv);
        int err = errno;
        fprintf(stderr, "minishell: %s: %s\n", cmd->argv[0], strerror(err));
        _exit((err == ENOENT) ? 127 : 126);
    }

    return wait_for_child(pid);
}

/* =========================================================================
 * Etkilesimli Ana Dongu
 * ========================================================================= */

int run_shell_loop(void) {
    bool interactive = (isatty(STDIN_FILENO) == 1);
    char *line = NULL;
    size_t cap = 0;

    g_should_exit = 0;
    g_last_status = 0;

    while (!g_should_exit) {
        if (interactive) {
            fputs("minishell> ", stdout);
            fflush(stdout);
        }

        ssize_t nread = getline(&line, &cap, stdin);
        if (nread < 0) {
            if (interactive && feof(stdin)) {
                fputc('\n', stdout);
            } else if (ferror(stdin)) {
                perror("minishell: getline");
            }
            break;
        }

        command_t cmd;
        int parse_rc = parse_command_line(line, &cmd);
        if (parse_rc == 0) {
            continue;
        }
        if (parse_rc < 0) {
            g_last_status = 2;
            continue;
        }

        g_last_status = execute_command(&cmd);
        free_command(&cmd);
    }

    free(line);
    return g_last_status;
}
