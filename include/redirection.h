#ifndef REDIRECTION_H
#define REDIRECTION_H

typedef enum {
    REDIR_INPUT = 0,       /* <  (varsayilan fd: 0) */
    REDIR_OUTPUT_TRUNC,    /* >, 2>, N> (O_WRONLY | O_CREAT | O_TRUNC) */
    REDIR_OUTPUT_APPEND,   /* >>, N>>   (O_WRONLY | O_CREAT | O_APPEND) */
    REDIR_DUP_FD           /* 2>&1, N>&M (dup2(target_fd, src_fd)) */
} redir_type_t;

typedef struct {
    redir_type_t type;
    int src_fd;            /* Yonlendirilecek fd (0, 1, 2, 3, 9, ...) */
    int target_fd;         /* Yalnizca REDIR_DUP_FD icin hedef fd, digerlerinde -1 */
    char *filename;        /* Dosya adi (REDIR_DUP_FD icin NULL) */
} redirection_t;

/*
 * Alt surecte (execvp oncesi) yonlendirmeleri soldan saga uygular.
 * Basariliysa 0, hata durumunda -1 dondurur.
 */
int apply_redirections(const redirection_t *redirs, int count);

/*
 * Yonlendirme dizisindeki dinamik dosya adlarini serbest birakir.
 */
void free_redirections(redirection_t *redirs, int count);

#endif /* REDIRECTION_H */