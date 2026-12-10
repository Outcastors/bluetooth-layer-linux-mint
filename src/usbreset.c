/* usbreset — software replug for a USB device, no physical unplug needed.
 * Usage: sudo ./usbreset /dev/bus/usb/002/004
 *    or: sudo ./usbreset 0a12:0001        (finds first matching VID:PID)
 * Sends USBDEVFS_RESET ioctl. For the CSR clone this is the "plug it in
 * after boot" trick, done in software. Returns 0 on success.
 * Bundled inside Bluetooth Doctor v2 — no extra package needed.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <dirent.h>
#include <sys/ioctl.h>
#include <linux/usbdevice_fs.h>

static int reset_path(const char *path) {
    int fd = open(path, O_WRONLY);
    if (fd < 0) { perror(path); return 1; }
    int rc = ioctl(fd, USBDEVFS_RESET, 0);
    if (rc < 0) perror("USBDEVFS_RESET");
    else printf("Reset OK: %s\n", path);
    close(fd);
    return rc < 0 ? 1 : 0;
}

static int find_and_reset(const char *vidpid) {
    /* Walk /dev/bus/usb/NNN/DDD, read descriptor via sysfs is complex;
     * simpler: use lsusb output via popen to find bus/device numbers. */
    char cmd[256];
    snprintf(cmd, sizeof(cmd), "lsusb -d %s 2>/dev/null", vidpid);
    FILE *p = popen(cmd, "r");
    if (!p) { fprintf(stderr, "lsusb not found\n"); return 1; }
    char line[256];
    int found = 0, rc = 1;
    while (fgets(line, sizeof(line), p)) {
        int bus, dev;
        if (sscanf(line, "Bus %d Device %d:", &bus, &dev) == 2) {
            char path[64];
            snprintf(path, sizeof(path), "/dev/bus/usb/%03d/%03d", bus, dev);
            printf("Found %s at %s\n", vidpid, path);
            rc = reset_path(path);
            found = 1;
        }
    }
    pclose(p);
    if (!found) fprintf(stderr, "Device %s not found (lsusb)\n", vidpid);
    return found ? rc : 1;
}

int main(int argc, char **argv) {
    if (argc != 2) {
        fprintf(stderr, "Usage: %s /dev/bus/usb/BBB/DDD | VID:PID\n  e.g. %s 0a12:0001\n", argv[0], argv[0]);
        return 1;
    }
    if (strchr(argv[1], '/')) return reset_path(argv[1]);
    return find_and_reset(argv[1]);
}
