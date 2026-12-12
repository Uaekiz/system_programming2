#define _POSIX_C_SOURCE 200809L

#include "dir_manager.h"

#include <dirent.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>

/* =========================================================================
 * Yardımcı Bellek ve Yol Fonksiyonları
 * ========================================================================= */

static char *dup_string(const char *s) {
    size_t len = strlen(s) + 1;
    char *copy = (char *)malloc(len);
    if (copy == NULL) {
        return NULL;
    }
    memcpy(copy, s, len);
    return copy;
}

/* PATH_MAX sınırı olmadan "base/name" biçiminde dinamik yol birleştirir. */
static char *join_path(const char *base, const char *name) {
    size_t base_len = strlen(base);
    size_t name_len = strlen(name);
    bool need_slash = (base_len > 0 && base[base_len - 1] != '/');

    size_t total_len = base_len + (need_slash ? 1U : 0U) + name_len + 1U;
    char *path = (char *)malloc(total_len);
    if (path == NULL) {
        return NULL;
    }

    memcpy(path, base, base_len);
    size_t pos = base_len;
    if (need_slash) {
        path[pos++] = '/';
    }
    memcpy(path + pos, name, name_len + 1U);
    return path;
}

static bool is_dot_or_dotdot(const char *name) {
    return (strcmp(name, ".") == 0 || strcmp(name, "..") == 0);
}

static void format_human_size(uint64_t bytes, char *buf, size_t buf_size) {
    const double kib = 1024.0;
    const double mib = 1024.0 * 1024.0;
    const double gib = 1024.0 * 1024.0 * 1024.0;

    if ((double)bytes >= gib) {
        snprintf(buf, buf_size, "%.2f GiB", (double)bytes / gib);
    } else if ((double)bytes >= mib) {
        snprintf(buf, buf_size, "%.2f MiB", (double)bytes / mib);
    } else {
        snprintf(buf, buf_size, "%.2f KiB", (double)bytes / kib);
    }
}

/* =========================================================================
 * (st_dev, st_ino) Hash Kümesi (Hard-Link ve Dizin Döngüsü Takibi)
 * ========================================================================= */

typedef struct {
    dev_t dev;
    ino_t ino;
    bool occupied;
} inode_slot_t;

typedef struct {
    inode_slot_t *slots;
    size_t capacity;
    size_t count;
} inode_set_t;

static uint64_t hash_inode_pair(dev_t dev, ino_t ino) {
    uint64_t h = ((uint64_t)dev * 0x9E3779B97F4A7C15ULL) ^ (uint64_t)ino;
    h ^= h >> 30;
    h *= 0xBF58476D1CE4E5B9ULL;
    h ^= h >> 27;
    h *= 0x94D049BB133111EBULL;
    h ^= h >> 31;
    return h;
}

static int inode_set_init(inode_set_t *set, size_t initial_capacity) {
    set->slots = (inode_slot_t *)calloc(initial_capacity, sizeof(inode_slot_t));
    if (set->slots == NULL) {
        set->capacity = 0;
        set->count = 0;
        return -1;
    }
    set->capacity = initial_capacity;
    set->count = 0;
    return 0;
}

static void inode_set_free(inode_set_t *set) {
    free(set->slots);
    set->slots = NULL;
    set->capacity = 0;
    set->count = 0;
}

static int inode_set_grow(inode_set_t *set) {
    size_t new_cap = set->capacity * 2U;
    inode_slot_t *new_slots = (inode_slot_t *)calloc(new_cap, sizeof(inode_slot_t));
    if (new_slots == NULL) {
        return -1;
    }

    size_t mask = new_cap - 1U;
    for (size_t i = 0; i < set->capacity; i++) {
        if (!set->slots[i].occupied) {
            continue;
        }
        size_t idx = (size_t)(hash_inode_pair(set->slots[i].dev, set->slots[i].ino) & mask);
        while (new_slots[idx].occupied) {
            idx = (idx + 1U) & mask;
        }
        new_slots[idx] = set->slots[i];
    }

    free(set->slots);
    set->slots = new_slots;
    set->capacity = new_cap;
    return 0;
}

/*
 * (dev, ino) çiftini kümeye ekler.
 * Zaten varsa *was_present = true döner. Bellek hatasında -1 döner.
 */
static int inode_set_insert(inode_set_t *set, dev_t dev, ino_t ino, bool *was_present) {
    if ((set->count + 1U) * 10U >= set->capacity * 7U) {
        if (inode_set_grow(set) != 0) {
            return -1;
        }
    }

    size_t mask = set->capacity - 1U;
    size_t idx = (size_t)(hash_inode_pair(dev, ino) & mask);

    while (set->slots[idx].occupied) {
        if (set->slots[idx].dev == dev && set->slots[idx].ino == ino) {
            *was_present = true;
            return 0;
        }
        idx = (idx + 1U) & mask;
    }

    set->slots[idx].dev = dev;
    set->slots[idx].ino = ino;
    set->slots[idx].occupied = true;
    set->count++;
    *was_present = false;
    return 0;
}

/* =========================================================================
 * Dinamik Dizin Yığını (Açık DIR* Sayısını 1 ile Sınırlar)
 * ========================================================================= */

typedef struct {
    char **items;
    size_t count;
    size_t capacity;
} path_stack_t;

static void path_stack_init(path_stack_t *stack) {
    stack->items = NULL;
    stack->count = 0;
    stack->capacity = 0;
}

static int path_stack_push(path_stack_t *stack, char *path) {
    if (stack->count == stack->capacity) {
        size_t new_cap = (stack->capacity == 0U) ? 64U : (stack->capacity * 2U);
        char **new_items = (char **)realloc(stack->items, new_cap * sizeof(char *));
        if (new_items == NULL) {
            return -1;
        }
        stack->items = new_items;
        stack->capacity = new_cap;
    }
    stack->items[stack->count++] = path;
    return 0;
}

static char *path_stack_pop(path_stack_t *stack) {
    if (stack->count == 0U) {
        return NULL;
    }
    return stack->items[--stack->count];
}

static void path_stack_free(path_stack_t *stack) {
    for (size_t i = 0; i < stack->count; i++) {
        free(stack->items[i]);
    }
    free(stack->items);
    stack->items = NULL;
    stack->count = 0;
    stack->capacity = 0;
}

/* =========================================================================
 * myls -F [dizin] Uygulaması
 * ========================================================================= */

typedef struct {
    char *name;
    char suffix;
} ls_entry_t;

static char get_classify_suffix(mode_t mode) {
    if (S_ISDIR(mode)) {
        return '/';
    }
    if (S_ISLNK(mode)) {
        return '@';
    }
    if (S_ISREG(mode) && (mode & (S_IXUSR | S_IXGRP | S_IXOTH)) != 0) {
        return '*';
    }
    return '\0';
}

static int compare_ls_entries(const void *a, const void *b) {
    const ls_entry_t *ea = (const ls_entry_t *)a;
    const ls_entry_t *eb = (const ls_entry_t *)b;
    return strcmp(ea->name, eb->name);
}

static void free_ls_entries(ls_entry_t *entries, size_t count) {
    for (size_t i = 0; i < count; i++) {
        free(entries[i].name);
    }
    free(entries);
}

int cmd_myls(int argc, char **argv) {
    bool classify = false;
    const char *target_path = NULL;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-F") == 0) {
            classify = true;
        } else if (argv[i][0] == '-') {
            fprintf(stderr, "myls: gecersiz secenek '%s'\n", argv[i]);
            fprintf(stderr, "Kullanim: myls [-F] [dizin]\n");
            return 1;
        } else if (target_path == NULL) {
            target_path = argv[i];
        } else {
            fprintf(stderr, "myls: fazladan arguman '%s'\n", argv[i]);
            fprintf(stderr, "Kullanim: myls [-F] [dizin]\n");
            return 1;
        }
    }

    if (target_path == NULL) {
        target_path = ".";
    }

    struct stat target_st;
    if (lstat(target_path, &target_st) != 0) {
        fprintf(stderr, "myls: '%s' erisilemedi: %s\n", target_path, strerror(errno));
        return 1;
    }

    /* Hedef dizin degilse (duzenli dosya veya sembolik link) dogrudan yazdir */
    if (!S_ISDIR(target_st.st_mode)) {
        char suffix = classify ? get_classify_suffix(target_st.st_mode) : '\0';
        if (suffix != '\0') {
            printf("%s%c\n", target_path, suffix);
        } else {
            printf("%s\n", target_path);
        }
        return 0;
    }

    DIR *dir = opendir(target_path);
    if (dir == NULL) {
        fprintf(stderr, "myls: '%s' acilamadi: %s\n", target_path, strerror(errno));
        return 1;
    }

    ls_entry_t *entries = NULL;
    size_t count = 0;
    size_t capacity = 0;
    bool had_error = false;

    struct dirent *ent = NULL;
    errno = 0;
    while ((ent = readdir(dir)) != NULL) {
        if (is_dot_or_dotdot(ent->d_name)) {
            errno = 0;
            continue;
        }

        char *full_path = join_path(target_path, ent->d_name);
        if (full_path == NULL) {
            fprintf(stderr, "myls: bellek ayirma hatasi\n");
            closedir(dir);
            free_ls_entries(entries, count);
            return 1;
        }

        char suffix = '\0';
        struct stat st;
        if (lstat(full_path, &st) != 0) {
            fprintf(stderr, "myls: lstat basarisiz '%s': %s\n", full_path, strerror(errno));
            had_error = true;
            free(full_path);
            errno = 0;
            continue;
        }
        free(full_path);

        if (classify) {
            suffix = get_classify_suffix(st.st_mode);
        }

        char *name_copy = dup_string(ent->d_name);
        if (name_copy == NULL) {
            fprintf(stderr, "myls: bellek ayirma hatasi\n");
            closedir(dir);
            free_ls_entries(entries, count);
            return 1;
        }

        if (count == capacity) {
            size_t new_cap = (capacity == 0U) ? 64U : (capacity * 2U);
            ls_entry_t *new_entries = (ls_entry_t *)realloc(entries, new_cap * sizeof(ls_entry_t));
            if (new_entries == NULL) {
                fprintf(stderr, "myls: bellek ayirma hatasi\n");
                free(name_copy);
                closedir(dir);
                free_ls_entries(entries, count);
                return 1;
            }
            entries = new_entries;
            capacity = new_cap;
        }

        entries[count].name = name_copy;
        entries[count].suffix = suffix;
        count++;

        errno = 0;
    }

    if (errno != 0) {
        fprintf(stderr, "myls: '%s' okuma hatasi: %s\n", target_path, strerror(errno));
        had_error = true;
    }

    if (closedir(dir) != 0) {
        fprintf(stderr, "myls: '%s' kapatma hatasi: %s\n", target_path, strerror(errno));
        had_error = true;
    }

    if (count > 1U) {
        qsort(entries, count, sizeof(ls_entry_t), compare_ls_entries);
    }

    for (size_t i = 0; i < count; i++) {
        if (entries[i].suffix != '\0') {
            printf("%s%c\n", entries[i].name, entries[i].suffix);
        } else {
            printf("%s\n", entries[i].name);
        }
    }

    free_ls_entries(entries, count);
    return had_error ? 1 : 0;
}

/* =========================================================================
 * mydu [-n] [dizin] Uygulaması
 * ========================================================================= */

int cmd_mydu(int argc, char **argv) {
    bool track_hardlinks = true;
    const char *target_path = NULL;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-n") == 0) {
            track_hardlinks = false;
        } else if (argv[i][0] == '-') {
            fprintf(stderr, "mydu: gecersiz secenek '%s'\n", argv[i]);
            fprintf(stderr, "Kullanim: mydu [-n] [dizin]\n");
            return 1;
        } else if (target_path == NULL) {
            target_path = argv[i];
        } else {
            fprintf(stderr, "mydu: fazladan arguman '%s'\n", argv[i]);
            fprintf(stderr, "Kullanim: mydu [-n] [dizin]\n");
            return 1;
        }
    }

    if (target_path == NULL) {
        target_path = ".";
    }

    struct stat root_st;
    if (lstat(target_path, &root_st) != 0) {
        fprintf(stderr, "mydu: '%s' erisilemedi: %s\n", target_path, strerror(errno));
        return 1;
    }

    char human_buf[64];

    /* Sembolik linkler varsayilan olarak izlenmez */
    if (S_ISLNK(root_st.st_mode)) {
        format_human_size(0U, human_buf, sizeof(human_buf));
        printf("Target: %s (inode tracking: %s)\n",
               target_path, track_hardlinks ? "ON" : "OFF");
        printf("Regular files: 0 | Hard-links skipped: 0 | Directories: 0 | Errors: 0\n");
        printf("Total logical size: 0 bytes (%s)\n", human_buf);
        return 0;
    }

    /* Tek bir duzenli dosya verildiyse dogrudan hesapla */
    if (S_ISREG(root_st.st_mode)) {
        uint64_t size = (root_st.st_size > 0) ? (uint64_t)root_st.st_size : 0U;
        format_human_size(size, human_buf, sizeof(human_buf));
        printf("Target: %s (inode tracking: %s)\n",
               target_path, track_hardlinks ? "ON" : "OFF");
        printf("Regular files: 1 | Hard-links skipped: 0 | Directories: 0 | Errors: 0\n");
        printf("Total logical size: %llu bytes (%s)\n",
               (unsigned long long)size, human_buf);
        return 0;
    }

    if (!S_ISDIR(root_st.st_mode)) {
        format_human_size(0U, human_buf, sizeof(human_buf));
        printf("Target: %s (inode tracking: %s)\n",
               target_path, track_hardlinks ? "ON" : "OFF");
        printf("Regular files: 0 | Hard-links skipped: 0 | Directories: 0 | Errors: 0\n");
        printf("Total logical size: 0 bytes (%s)\n", human_buf);
        return 0;
    }

    inode_set_t visited_dirs;
    inode_set_t visited_files;
    path_stack_t stack;
    path_stack_init(&stack);

    if (inode_set_init(&visited_dirs, 1024U) != 0) {
        fprintf(stderr, "mydu: bellek ayirma hatasi\n");
        return 1;
    }
    if (track_hardlinks) {
        if (inode_set_init(&visited_files, 1024U) != 0) {
            fprintf(stderr, "mydu: bellek ayirma hatasi\n");
            inode_set_free(&visited_dirs);
            return 1;
        }
    } else {
        visited_files.slots = NULL;
        visited_files.capacity = 0;
        visited_files.count = 0;
    }

    bool already_seen = false;
    if (inode_set_insert(&visited_dirs, root_st.st_dev, root_st.st_ino, &already_seen) != 0) {
        fprintf(stderr, "mydu: bellek ayirma hatasi\n");
        inode_set_free(&visited_dirs);
        inode_set_free(&visited_files);
        return 1;
    }

    char *root_copy = dup_string(target_path);
    if (root_copy == NULL || path_stack_push(&stack, root_copy) != 0) {
        fprintf(stderr, "mydu: bellek ayirma hatasi\n");
        free(root_copy);
        inode_set_free(&visited_dirs);
        inode_set_free(&visited_files);
        path_stack_free(&stack);
        return 1;
    }

    uint64_t total_bytes = 0;
    size_t regular_files = 0;
    size_t skipped_hardlinks = 0;
    size_t dirs_scanned = 0;
    size_t error_count = 0;
    bool oom_error = false;

    while (stack.count > 0U && !oom_error) {
        char *current_dir = path_stack_pop(&stack);
        DIR *dir = opendir(current_dir);
        if (dir == NULL) {
            fprintf(stderr, "mydu: dizin acilamadi '%s': %s\n",
                    current_dir, strerror(errno));
            error_count++;
            free(current_dir);
            continue;
        }

        dirs_scanned++;

        struct dirent *ent = NULL;
        errno = 0;
        while ((ent = readdir(dir)) != NULL) {
            if (is_dot_or_dotdot(ent->d_name)) {
                errno = 0;
                continue;
            }

            char *child_path = join_path(current_dir, ent->d_name);
            if (child_path == NULL) {
                fprintf(stderr, "mydu: bellek ayirma hatasi\n");
                oom_error = true;
                break;
            }

            struct stat st;
            if (lstat(child_path, &st) != 0) {
                fprintf(stderr, "mydu: lstat basarisiz '%s': %s\n",
                        child_path, strerror(errno));
                error_count++;
                free(child_path);
                errno = 0;
                continue;
            }

            if (S_ISLNK(st.st_mode)) {
                /* Sembolik link hedefleri izlenmez ve boyuta dahil edilmez */
                free(child_path);
            } else if (S_ISDIR(st.st_mode)) {
                bool dir_seen = false;
                if (inode_set_insert(&visited_dirs, st.st_dev, st.st_ino, &dir_seen) != 0) {
                    fprintf(stderr, "mydu: bellek ayirma hatasi\n");
                    free(child_path);
                    oom_error = true;
                    break;
                }
                if (!dir_seen) {
                    /* Alt dizini yigina ekle; mevcut DIR* kapandiktan sonra gezilecek */
                    if (path_stack_push(&stack, child_path) != 0) {
                        fprintf(stderr, "mydu: bellek ayirma hatasi\n");
                        free(child_path);
                        oom_error = true;
                        break;
                    }
                } else {
                    free(child_path);
                }
            } else if (S_ISREG(st.st_mode)) {
                bool duplicate = false;
                if (track_hardlinks) {
                    if (inode_set_insert(&visited_files, st.st_dev, st.st_ino, &duplicate) != 0) {
                        fprintf(stderr, "mydu: bellek ayirma hatasi\n");
                        free(child_path);
                        oom_error = true;
                        break;
                    }
                }

                if (duplicate) {
                    skipped_hardlinks++;
                } else {
                    if (st.st_size > 0) {
                        total_bytes += (uint64_t)st.st_size;
                    }
                    regular_files++;
                }
                free(child_path);
            } else {
                /* FIFO, soket, aygit dosyasi vb. duzenli dosya degildir */
                free(child_path);
            }

            errno = 0;
        }

        if (!oom_error && errno != 0) {
            fprintf(stderr, "mydu: dizin okuma hatasi '%s': %s\n",
                    current_dir, strerror(errno));
            error_count++;
        }

        /* Alt dizinlere gecmeden once mevcut DIR* akisini mutlaka kapat */
        if (closedir(dir) != 0) {
            fprintf(stderr, "mydu: dizin kapatma hatasi '%s': %s\n",
                    current_dir, strerror(errno));
            error_count++;
        }

        free(current_dir);
    }

    inode_set_free(&visited_dirs);
    inode_set_free(&visited_files);
    path_stack_free(&stack);

    if (oom_error) {
        return 1;
    }

    format_human_size(total_bytes, human_buf, sizeof(human_buf));
    printf("Target: %s (inode tracking: %s)\n",
           target_path, track_hardlinks ? "ON" : "OFF");
    printf("Regular files: %zu | Hard-links skipped: %zu | Directories: %zu | Errors: %zu\n",
           regular_files, skipped_hardlinks, dirs_scanned, error_count);
    printf("Total logical size: %llu bytes (%s)\n",
           (unsigned long long)total_bytes, human_buf);

    return (error_count > 0U) ? 1 : 0;
}