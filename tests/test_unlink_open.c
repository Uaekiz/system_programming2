#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/types.h>
#include <sys/stat.h>

/*
 * Student 3 - Yusuf Buyuktas
 * Demonstrates access to an open file after unlink().
 */

int main(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "Usage: %s test_file\n", argv[0]);
        return 1;
    }

    const char *path = argv[1];
    const char data[] = "Data remains accessible after unlink.";
    const size_t data_size = sizeof(data) - 1;

    char buffer[sizeof(data)] = {0};

    struct stat info;
    int result = 1;
    int linked = 1;

    int fd = open(path, O_CREAT | O_EXCL | O_RDWR, 0600);

    if (fd == -1) {
        perror("open");
        return 1;
    }

    printf("[PASS] File opened successfully (fd=%d)\n", fd);

    size_t written = 0;

    while (written < data_size) {
        ssize_t n = write(fd, data + written,
                          data_size - written);

        if (n <= 0) {
            if (n < 0) {
                perror("write");
            } else {
                fprintf(stderr, "write returned zero\n");
            }
            goto cleanup;
        }

        written += (size_t)n;
    }

    printf("[PASS] %zu bytes written\n", written);

    if (fstat(fd, &info) == -1) {
        perror("fstat");
        goto cleanup;
    }

    if (info.st_nlink != 1) {
        fprintf(stderr, "Unexpected initial link count\n");
        goto cleanup;
    }

    printf("[PASS] Initial link count = 1\n");

    if (unlink(path) == -1) {
        perror("unlink");
        goto cleanup;
    }

    linked = 0;

    printf("[PASS] unlink() completed\n");

    if (lstat(path, &info) != -1 || errno != ENOENT) {
        fprintf(stderr, "Directory entry check failed\n");
        goto cleanup;
    }

    printf("[PASS] Directory entry no longer exists\n");

    if (fstat(fd, &info) == -1) {
        perror("fstat after unlink");
        goto cleanup;
    }

    if (info.st_nlink != 0) {
        fprintf(stderr, "Unexpected remaining link count\n");
        goto cleanup;
    }

    printf("[PASS] Link count after unlink = 0\n");

    if (lseek(fd, 0, SEEK_SET) == (off_t)-1) {
        perror("lseek");
        goto cleanup;
    }

    size_t received = 0;

    while (received < sizeof(buffer)) {
        ssize_t n = read(fd, buffer + received,
                         sizeof(buffer) - received);

        if (n < 0) {
            perror("read");
            goto cleanup;
        }

        if (n == 0) {
            break;
        }

        received += (size_t)n;
    }

    if (received != data_size ||
        memcmp(buffer, data, data_size) != 0) {
        fprintf(stderr, "Data verification failed\n");
        goto cleanup;
    }

    printf("[PASS] Data readable after unlink\n");
    printf("Read content: %s\n", buffer);
    printf("[PASS] Content verification successful\n");

    result = 0;

cleanup:

    if (close(fd) == -1) {
        perror("close");
        result = 1;
    } else {
        printf("[PASS] File descriptor closed\n");
    }

    if (linked && unlink(path) == -1) {
        perror("cleanup unlink");
        result = 1;
    }

    if (result == 0) {
        printf("[SUCCESS] UNLINK OPEN FILE TEST PASSED\n");
    }

    return result;
}
