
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

/*
 * Temporary implementation.
 * Will be replaced during the benchmark development stage.
 */
int cmd_mycat_bench(int argc, char **argv)
{
    (void)argc;
    (void)argv;

    fprintf(stderr, "mycat_bench: not implemented yet\n");

    return 1;
}
