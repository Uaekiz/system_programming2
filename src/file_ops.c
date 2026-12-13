
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include "file_ops.h"

#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/stat.h>
#include <limits.h>
#include <fcntl.h>
#include <string.h>
#include <errno.h>

/*
 * File Operations Module
 * Student 3 - Yusuf Buyuktas
 *
 * Implements POSIX file and link operations.
 * Commands return 0 on success and nonzero on failure.
 */


/* ==================== HELPER FUNCTIONS ==================== */

/* Validate and convert an octal permission value. */
static int parse_octal_mode(const char *text,
                            unsigned int maximum,
                            mode_t *result)
{
    unsigned int value = 0;

    if (text == NULL || *text == '\0') {
        return -1;
    }

    while (*text != '\0') {
        if (*text < '0' || *text > '7') {
            return -1;
        }

        unsigned int digit = (unsigned int)(*text - '0');

        if (value > (maximum - digit) / 8U) {
            return -1;
        }

        value = value * 8U + digit;
        text++;
    }

    *result = (mode_t)value;
    return 0;
}


/* ==================== HARD LINK ==================== */

int cmd_mylink(int argc, char **argv)
{
    if (argc != 3) {
        fprintf(stderr, "Usage: mylink source target\n");
        return 1;
    }

    if (link(argv[1], argv[2]) == -1) {
        perror("mylink");
        return 1;
    }

    return 0;
}


/* ==================== SYMBOLIC LINK ==================== */

int cmd_mysymlink(int argc, char **argv)
{
    if (argc != 3) {
        fprintf(stderr, "Usage: mysymlink target link_name\n");
        return 1;
    }

    if (symlink(argv[1], argv[2]) == -1) {
        perror("mysymlink");
        return 1;
    }

    return 0;
}


/* ==================== READ SYMBOLIC LINK ==================== */

int cmd_myreadlink(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "Usage: myreadlink link_name\n");
        return 1;
    }

    size_t capacity = 256;

    for (;;) {
        char *buffer = malloc(capacity + 1);

        if (buffer == NULL) {
            perror("myreadlink: malloc");
            return 1;
        }

        ssize_t length = readlink(argv[1], buffer, capacity);

        if (length == -1) {
            perror("myreadlink");
            free(buffer);
            return 1;
        }

        if ((size_t)length < capacity) {
            buffer[length] = '\0';

            if (puts(buffer) == EOF) {
                perror("myreadlink: output");
                free(buffer);
                return 1;
            }

            free(buffer);
            return 0;
        }

        free(buffer);

        if (capacity > (size_t)SSIZE_MAX / 2) {
            fprintf(stderr, "myreadlink: target too long\n");
            return 1;
        }

        capacity *= 2;
    }
}


/* ==================== CHANGE PERMISSIONS ==================== */

int cmd_mychmod(int argc, char **argv)
{
    if (argc != 3) {
        fprintf(stderr, "Usage: mychmod mode file\n");
        return 1;
    }

    mode_t mode;

    if (parse_octal_mode(argv[1], 07777, &mode) != 0) {
        fprintf(stderr, "mychmod: invalid octal mode: %s\n",
                argv[1]);
        return 1;
    }

    if (chmod(argv[2], mode) == -1) {
        perror("mychmod");
        return 1;
    }

    return 0;
}


/* ==================== FILE CREATION MASK ==================== */

int cmd_myumask(int argc, char **argv)
{
    /* Display the current mask without changing it. */
    if (argc == 1) {
        mode_t current = umask(0);
        umask(current);

        printf("%04o\n", (unsigned int)current);
        return 0;
    }

    if (argc != 2) {
        fprintf(stderr, "Usage: myumask [mask]\n");
        return 1;
    }

    mode_t mask;

    if (parse_octal_mode(argv[1], 0777, &mask) != 0) {
        fprintf(stderr, "myumask: invalid octal mask: %s\n",
                argv[1]);
        return 1;
    }

    mode_t previous = umask(mask);

    printf("Previous umask: %04o\n", (unsigned int)previous);
    printf("Current umask:  %04o\n", (unsigned int)mask);

    return 0;
}


/* ==================== UNLINK ==================== */

int cmd_myunlink(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "Usage: myunlink file\n");
        return 1;
    }

    if (unlink(argv[1]) == -1) {
        perror("myunlink");
        return 1;
    }

    return 0;
}



/* ==================== I/O BENCHMARK ==================== */

#define MAX_BUFFER_SIZE 65536

typedef enum {
    COPY_SYSCALL,
    COPY_STDIO_CHAR,
    COPY_STDIO_BUFFER
} copy_method_t;

typedef struct {
    const char *name;
    const char *buffer_arg;
    const char *suffix;
    copy_method_t method;
    size_t buffer_size;
} benchmark_config_t;

static const benchmark_config_t CONFIGS[] = {
    {"sys-byte", NULL, "sys-byte", COPY_SYSCALL, 1},
    {"sys-buffer", "128", "sys-buffer-128", COPY_SYSCALL, 128},
    {"sys-buffer", "1024", "sys-buffer-1024", COPY_SYSCALL, 1024},
    {"sys-buffer", "8192", "sys-buffer-8192", COPY_SYSCALL, 8192},
    {"sys-buffer", "65536", "sys-buffer-65536", COPY_SYSCALL, 65536},
    {"stdio-char", NULL, "stdio-char", COPY_STDIO_CHAR, 1},
    {"stdio-buffer", "128", "stdio-buffer-128", COPY_STDIO_BUFFER, 128},
    {"stdio-buffer", "1024", "stdio-buffer-1024", COPY_STDIO_BUFFER, 1024},
    {"stdio-buffer", "8192", "stdio-buffer-8192", COPY_STDIO_BUFFER, 8192},
    {"stdio-buffer", "65536", "stdio-buffer-65536", COPY_STDIO_BUFFER, 65536}
};

/* Handle partial writes and system call errors. */
static int write_all(int fd, const unsigned char *buffer, size_t length)
{
    size_t written = 0;
    while (written < length) {
        ssize_t n = write(fd, buffer + written, length - written);
        if (n < 0) {
            perror("mycat_bench: write");
            return 1;
        }
        if (n == 0) {
            fprintf(stderr, "mycat_bench: write returned zero\n");
            return 1;
        }
        written += (size_t)n;
    }
    return 0;
}

/* Method A and Method B. */
static int copy_syscall(int input_fd, int output_fd, size_t buffer_size)
{
    unsigned char buffer[MAX_BUFFER_SIZE];
    for (;;) {
        ssize_t n = read(input_fd, buffer, buffer_size);
        if (n < 0) {
            perror("mycat_bench: read");
            return 1;
        }
        if (n == 0) {
            break;
        }
        if (write_all(output_fd, buffer, (size_t)n) != 0) {
            return 1;
        }
    }
    return 0;
}

/* Method C: character-level standard C I/O. */
static int copy_stdio_char(FILE *input, FILE *output)
{
    int ch;
    while ((ch = fgetc(input)) != EOF) {
        if (fputc(ch, output) == EOF) {
            perror("mycat_bench: fputc");
            return 1;
        }
    }
    if (ferror(input)) {
        perror("mycat_bench: fgetc");
        return 1;
    }
    return 0;
}

/* Method D: buffered standard C I/O. */
static int copy_stdio_buffer(FILE *input, FILE *output, size_t buffer_size)
{
    unsigned char buffer[MAX_BUFFER_SIZE];
    size_t count;
    while ((count = fread(buffer, 1, buffer_size, input)) > 0) {
        if (fwrite(buffer, 1, count, output) != count) {
            perror("mycat_bench: fwrite");
            return 1;
        }
    }
    if (ferror(input)) {
        perror("mycat_bench: fread");
        return 1;
    }
    return 0;
}

/* Validate the destination before truncating its contents. */
static int benchmark_copy(const char *source, const char *target,
                          const benchmark_config_t *config)
{
    int input_fd = -1;
    int output_fd = -1;
    FILE *input = NULL;
    FILE *output = NULL;
    struct stat source_info;
    struct stat target_info;
    int result = 1;

    input_fd = open(source, O_RDONLY | O_NONBLOCK);
    if (input_fd == -1) {
        perror("mycat_bench: open source");
        goto cleanup;
    }
    if (fstat(input_fd, &source_info) == -1) {
        perror("mycat_bench: fstat source");
        goto cleanup;
    }
    if (!S_ISREG(source_info.st_mode)) {
        fprintf(stderr, "mycat_bench: source must be a regular file\n");
        goto cleanup;
    }

    output_fd = open(target, O_WRONLY | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0666);
    if (output_fd == -1) {
        perror("mycat_bench: open target");
        goto cleanup;
    }
    if (fstat(output_fd, &target_info) == -1) {
        perror("mycat_bench: fstat target");
        goto cleanup;
    }
    if (!S_ISREG(target_info.st_mode)) {
        fprintf(stderr, "mycat_bench: target must be a regular file\n");
        goto cleanup;
    }
    if (source_info.st_dev == target_info.st_dev &&
        source_info.st_ino == target_info.st_ino) {
        fprintf(stderr, "mycat_bench: source and target are identical\n");
        goto cleanup;
    }
    if (target_info.st_nlink != 1) {
        fprintf(stderr, "mycat_bench: refusing hard-linked target\n");
        goto cleanup;
    }
    if (ftruncate(output_fd, 0) == -1) {
        perror("mycat_bench: ftruncate");
        goto cleanup;
    }
    if (config->method == COPY_SYSCALL) {
        result = copy_syscall(input_fd, output_fd, config->buffer_size);
        goto cleanup;
    }

    /* fdopen transfers descriptor ownership to FILE on success. */
    input = fdopen(input_fd, "rb");
    if (input == NULL) {
        perror("mycat_bench: fdopen input");
        goto cleanup;
    }
    input_fd = -1;
    output = fdopen(output_fd, "wb");
    if (output == NULL) {
        perror("mycat_bench: fdopen output");
        goto cleanup;
    }
    output_fd = -1;
    if (config->method == COPY_STDIO_CHAR) {
        result = copy_stdio_char(input, output);
    } else {
        result = copy_stdio_buffer(input, output, config->buffer_size);
    }
    /* Check buffered write errors before fclose. */
    if (fflush(output) == EOF || ferror(output)) {
        perror("mycat_bench: output flush");
        result = 1;
    }

cleanup:
    if (output != NULL && fclose(output) == EOF) {
        perror("mycat_bench: fclose output");
        result = 1;
    }
    if (input != NULL && fclose(input) == EOF) {
        perror("mycat_bench: fclose input");
        result = 1;
    }
    if (output_fd != -1 && close(output_fd) == -1) {
        perror("mycat_bench: close output");
        result = 1;
    }
    if (input_fd != -1 && close(input_fd) == -1) {
        perror("mycat_bench: close input");
        result = 1;
    }
    return result;
}

/* Verify both file size and byte-for-byte equality. */
static int verify_copy(const char *source, const char *target)
{
    FILE *input = fopen(source, "rb");
    if (input == NULL) {
        perror("mycat_bench: verify source");
        return 1;
    }
    FILE *output = fopen(target, "rb");
    if (output == NULL) {
        perror("mycat_bench: verify target");
        fclose(input);
        return 1;
    }
    unsigned char a[8192];
    unsigned char b[8192];
    int result = 0;
    for (;;) {
        size_t na = fread(a, 1, sizeof(a), input);
        size_t nb = fread(b, 1, sizeof(b), output);
        if (ferror(input) || ferror(output)) {
            fprintf(stderr, "mycat_bench: verification read error\n");
            result = 1;
            break;
        }
        if (na != nb || memcmp(a, b, na) != 0) {
            fprintf(stderr, "mycat_bench: content mismatch: %s\n", target);
            result = 1;
            break;
        }
        if (na == 0) {
            break;
        }
    }
    if (fclose(input) == EOF) {
        result = 1;
    }
    if (fclose(output) == EOF) {
        result = 1;
    }
    return result;
}

static void benchmark_usage(void)
{
    fprintf(stderr,
        "Usage:\n"
        "  mycat_bench source target_prefix\n"
        "  mycat_bench source target sys-byte\n"
        "  mycat_bench source target stdio-char\n"
        "  mycat_bench source target sys-buffer BUFFER\n"
        "  mycat_bench source target stdio-buffer BUFFER\n"
        "Buffers: 128, 1024, 8192, 65536\n");
}

int cmd_mycat_bench(int argc, char **argv)
{
    const size_t config_count = sizeof(CONFIGS) / sizeof(CONFIGS[0]);
    if (argc < 3 || argc > 5) {
        benchmark_usage();
        return 1;
    }
    /* Run every configuration and verify all copies. */
    if (argc == 3) {
        for (size_t i = 0; i < config_count; i++) {
            int length = snprintf(NULL, 0, "%s.%s", argv[2], CONFIGS[i].suffix);
            if (length < 0) {
                fprintf(stderr, "mycat_bench: invalid target path\n");
                return 1;
            }
            char *target = malloc((size_t)length + 1);
            if (target == NULL) {
                perror("mycat_bench: malloc");
                return 1;
            }
            snprintf(target, (size_t)length + 1, "%s.%s", argv[2], CONFIGS[i].suffix);
            int result = benchmark_copy(argv[1], target, &CONFIGS[i]);
            if (result == 0) {
                result = verify_copy(argv[1], target);
            }
            if (result != 0) {
                free(target);
                return 1;
            }
            printf("[PASS] %-22s %s\n", CONFIGS[i].suffix, target);
            free(target);
        }
        printf("[SUCCESS] All %zu copies verified\n", config_count);
        return 0;
    }
    /* Single configuration: external verification is outside timing. */
    for (size_t i = 0; i < config_count; i++) {
        if (strcmp(argv[3], CONFIGS[i].name) != 0) {
            continue;
        }
        if (CONFIGS[i].buffer_arg == NULL) {
            if (argc == 4) {
                return benchmark_copy(argv[1], argv[2], &CONFIGS[i]);
            }
        } else if (argc == 5 && strcmp(argv[4], CONFIGS[i].buffer_arg) == 0) {
            return benchmark_copy(argv[1], argv[2], &CONFIGS[i]);
        }
    }
    benchmark_usage();
    return 1;
}
