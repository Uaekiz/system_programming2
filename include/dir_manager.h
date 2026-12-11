#ifndef DIR_MANAGER_H
#define DIR_MANAGER_H

/* myls -F [dizin]: dizin (/), sembolik link (@), calistirilabilir (*) */
int cmd_myls(int argc, char **argv);

/* mydu [-n] [dizin]: -n secenegi hard-link/inode takibini kapatir */
int cmd_mydu(int argc, char **argv);

#endif /* DIR_MANAGER_H */