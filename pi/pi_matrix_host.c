#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <linux/spi/spidev.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define CMD_SET_SIZE    0x10u
#define CMD_WRITE_A     0x20u
#define CMD_WRITE_B     0x30u
#define CMD_START       0x40u
#define CMD_READ_STATUS 0x50u
#define CMD_READ_RESULT 0x60u
#define CMD_READ_CYCLES 0x70u
#define CMD_READ_CHECKSUM 0x80u

#define MAX_DIM 16
#define STATUS_BUSY_MASK 0x01u
#define STATUS_DONE_MASK 0x02u
#define STATUS_SIZE_SHIFT 2u
#define DEFAULT_SPI_SPEED_HZ 20000000u
#define SMALL_DIM 3
#define MEDIUM_DIM 8
#define LARGE_DIM 16

static const char *HOST_BUILD_ID = "host-2026-04-13a";
static int g_debug_spi = 0;
static int g_force_full_readback = 0;
static int g_done_gpio = -1;
static int g_done_gpio_fd = -1;
static uint8_t g_last_status_rx[4] = {0};
static uint8_t g_last_cycles_rx[6] = {0};
static uint8_t g_last_configured_size = SMALL_DIM;

static int64_t diff_ns(const struct timespec *start, const struct timespec *end);
static void die_perror(const char *label);

static uint8_t recover_shifted_spi_byte(uint8_t current, uint8_t next)
{
    return (uint8_t)(((uint32_t)current << 1) | ((uint32_t)next >> 7));
}

static uint8_t decode_status_byte(const uint8_t *rx)
{
    uint8_t direct = rx[3] != 0u ? rx[3] : (rx[2] != 0u ? rx[2] : rx[1]);
    uint8_t shifted = recover_shifted_spi_byte(rx[1], rx[2]);
    uint8_t direct_size = (uint8_t)(direct >> STATUS_SIZE_SHIFT);
    uint8_t shifted_size = (uint8_t)(shifted >> STATUS_SIZE_SHIFT);

    if (shifted_size == g_last_configured_size &&
        (direct_size != g_last_configured_size ||
         ((direct & (STATUS_BUSY_MASK | STATUS_DONE_MASK)) == (STATUS_BUSY_MASK | STATUS_DONE_MASK)))) {
        return shifted;
    }

    if (direct_size >= 1u && direct_size <= MAX_DIM) {
        return direct;
    }

    return shifted;
}

static int write_text_file(const char *path, const char *value)
{
    int fd = open(path, O_WRONLY);
    ssize_t expected = (ssize_t)strlen(value);
    ssize_t written;

    if (fd < 0) {
        return -1;
    }

    written = write(fd, value, (size_t)expected);
    close(fd);
    return written == expected ? 0 : -1;
}

static void close_done_gpio(void)
{
    if (g_done_gpio_fd >= 0) {
        close(g_done_gpio_fd);
        g_done_gpio_fd = -1;
    }
}

static void init_done_gpio_from_env(void)
{
    const char *gpio_env = getenv("MATRIX_DONE_GPIO");
    char path[128];
    char value[32];

    if (gpio_env == NULL || gpio_env[0] == '\0') {
        return;
    }

    g_done_gpio = (int)strtol(gpio_env, NULL, 10);
    if (g_done_gpio < 0) {
        g_done_gpio = -1;
        return;
    }

    snprintf(path, sizeof(path), "/sys/class/gpio/gpio%d/value", g_done_gpio);
    if (access(path, F_OK) != 0) {
        int fd = open("/sys/class/gpio/export", O_WRONLY);
        if (fd >= 0) {
            snprintf(value, sizeof(value), "%d", g_done_gpio);
            (void)write(fd, value, strlen(value));
            close(fd);
        }
    }

    snprintf(path, sizeof(path), "/sys/class/gpio/gpio%d/direction", g_done_gpio);
    (void)write_text_file(path, "in");

    snprintf(path, sizeof(path), "/sys/class/gpio/gpio%d/value", g_done_gpio);
    g_done_gpio_fd = open(path, O_RDONLY);
    if (g_done_gpio_fd < 0) {
        fprintf(stderr, "Warning: could not open done GPIO %d, falling back to SPI polling\n", g_done_gpio);
        g_done_gpio = -1;
    }
}

static int wait_done_gpio(int timeout_ms)
{
    struct timespec start, now, sleep_time;
    int seen_low = 0;

    if (g_done_gpio_fd < 0) {
        return -1;
    }

    if (clock_gettime(CLOCK_MONOTONIC, &start) != 0) {
        die_perror("clock_gettime");
    }

    sleep_time.tv_sec = 0;
    sleep_time.tv_nsec = 50000L;

    for (;;) {
        char value = '0';

        if (lseek(g_done_gpio_fd, 0, SEEK_SET) >= 0) {
            if (read(g_done_gpio_fd, &value, 1) == 1) {
                if (value == '0') {
                    seen_low = 1;
                } else if (seen_low != 0) {
                    return 0;
                }
            }
        }

        if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) {
            die_perror("clock_gettime");
        }
        if (diff_ns(&start, &now) > ((int64_t)timeout_ms * 1000000LL)) {
            return -1;
        }

        nanosleep(&sleep_time, NULL);
    }
}

static uint32_t cpu_checksum(const int32_t *values, size_t count)
{
    uint32_t checksum = 0;
    size_t i;

    for (i = 0; i < count; ++i) {
        checksum += (uint32_t)values[i];
    }

    return checksum;
}

static void describe_status_candidates(const uint8_t *rx, uint8_t *direct_out, uint8_t *shifted_out)
{
    uint8_t direct = rx[3] != 0u ? rx[3] : (rx[2] != 0u ? rx[2] : rx[1]);
    uint8_t shifted = recover_shifted_spi_byte(rx[1], rx[2]);

    if (direct_out != NULL) {
        *direct_out = direct;
    }
    if (shifted_out != NULL) {
        *shifted_out = shifted;
    }
}

static int64_t diff_ns(const struct timespec *start, const struct timespec *end)
{
    return ((int64_t)end->tv_sec - (int64_t)start->tv_sec) * 1000000000LL +
           ((int64_t)end->tv_nsec - (int64_t)start->tv_nsec);
}

static void die_perror(const char *label)
{
    fprintf(stderr, "%s: %s\n", label, strerror(errno));
    exit(EXIT_FAILURE);
}

static int open_spi_device(const char *device, uint32_t speed_hz)
{
    int fd = open(device, O_RDWR);
    uint8_t mode = SPI_MODE_0;
    uint8_t bits_per_word = 8;

    if (fd < 0) {
        die_perror("open");
    }
    if (ioctl(fd, SPI_IOC_WR_MODE, &mode) < 0) {
        die_perror("SPI_IOC_WR_MODE");
    }
    if (ioctl(fd, SPI_IOC_WR_BITS_PER_WORD, &bits_per_word) < 0) {
        die_perror("SPI_IOC_WR_BITS_PER_WORD");
    }
    if (ioctl(fd, SPI_IOC_WR_MAX_SPEED_HZ, &speed_hz) < 0) {
        die_perror("SPI_IOC_WR_MAX_SPEED_HZ");
    }

    return fd;
}

static void spi_transfer(int fd, const uint8_t *tx, uint8_t *rx, size_t len, uint32_t speed_hz)
{
    struct spi_ioc_transfer tr = {
        .tx_buf = (unsigned long)tx,
        .rx_buf = (unsigned long)rx,
        .len = (uint32_t)len,
        .speed_hz = speed_hz,
        .bits_per_word = 8,
        .delay_usecs = 0,
    };

    if (ioctl(fd, SPI_IOC_MESSAGE(1), &tr) < 0) {
        die_perror("SPI_IOC_MESSAGE");
    }
}

static void fpga_set_size(int fd, uint8_t size, uint32_t speed_hz)
{
    uint8_t tx[2] = {CMD_SET_SIZE, size};
    uint8_t rx[2] = {0};
    spi_transfer(fd, tx, rx, sizeof(tx), speed_hz);
    g_last_configured_size = size;
}

static void fpga_write_matrix(int fd, uint8_t command, const int8_t *matrix, size_t elements, uint32_t speed_hz)
{
    uint8_t *tx = calloc(elements + 1u, sizeof(*tx));
    uint8_t *rx = calloc(elements + 1u, sizeof(*rx));
    size_t i;

    if (tx == NULL || rx == NULL) {
        fprintf(stderr, "allocation failed while streaming matrix payload\n");
        free(tx);
        free(rx);
        exit(EXIT_FAILURE);
    }

    tx[0] = command;
    for (i = 0; i < elements; ++i) {
        tx[i + 1u] = (uint8_t)matrix[i];
    }

    spi_transfer(fd, tx, rx, elements + 1u, speed_hz);
    free(tx);
    free(rx);
}

static void fpga_start(int fd, uint32_t speed_hz)
{
    uint8_t tx[2] = {CMD_START, 0x00u};
    uint8_t rx[2] = {0};
    spi_transfer(fd, tx, rx, sizeof(tx), speed_hz);
}

static uint8_t fpga_read_status(int fd, uint32_t speed_hz)
{
    uint8_t tx[4] = {CMD_READ_STATUS, 0x00u, 0x00u, 0x00u};
    uint8_t rx[4] = {0};
    spi_transfer(fd, tx, rx, sizeof(tx), speed_hz);
    memcpy(g_last_status_rx, rx, sizeof(rx));
    if (g_debug_spi != 0) {
        printf("DEBUG status tx=[%02X %02X %02X %02X] rx=[%02X %02X %02X %02X]\n",
               tx[0], tx[1], tx[2], tx[3], rx[0], rx[1], rx[2], rx[3]);
    }
    return decode_status_byte(rx);
}

static uint32_t fpga_read_cycles(int fd, uint32_t speed_hz)
{
    uint8_t tx[7] = {CMD_READ_CYCLES, 0x00u, 0x00u, 0x00u, 0x00u, 0x00u, 0x00u};
    uint8_t rx[7] = {0};
    uint8_t b0, b1, b2, b3;
    spi_transfer(fd, tx, rx, sizeof(tx), speed_hz);
    memcpy(g_last_cycles_rx, rx, sizeof(g_last_cycles_rx));
    if (g_debug_spi != 0) {
        printf("DEBUG cycles rx=[%02X %02X %02X %02X %02X %02X %02X]\n",
               rx[0], rx[1], rx[2], rx[3], rx[4], rx[5], rx[6]);
    }
    b0 = recover_shifted_spi_byte(rx[1], rx[2]);
    b1 = recover_shifted_spi_byte(rx[2], rx[3]);
    b2 = recover_shifted_spi_byte(rx[3], rx[4]);
    b3 = recover_shifted_spi_byte(rx[4], rx[5]);
    return ((uint32_t)b0 << 24) |
           ((uint32_t)b1 << 16) |
           ((uint32_t)b2 << 8) |
           (uint32_t)b3;
}

static uint32_t fpga_read_checksum(int fd, uint32_t speed_hz)
{
    uint8_t tx[7] = {CMD_READ_CHECKSUM, 0x00u, 0x00u, 0x00u, 0x00u, 0x00u, 0x00u};
    uint8_t rx[7] = {0};
    uint8_t b0, b1, b2, b3;

    spi_transfer(fd, tx, rx, sizeof(tx), speed_hz);
    if (g_debug_spi != 0) {
        printf("DEBUG checksum rx=[%02X %02X %02X %02X %02X %02X %02X]\n",
               rx[0], rx[1], rx[2], rx[3], rx[4], rx[5], rx[6]);
    }

    b0 = recover_shifted_spi_byte(rx[1], rx[2]);
    b1 = recover_shifted_spi_byte(rx[2], rx[3]);
    b2 = recover_shifted_spi_byte(rx[3], rx[4]);
    b3 = recover_shifted_spi_byte(rx[4], rx[5]);
    return ((uint32_t)b0 << 24) |
           ((uint32_t)b1 << 16) |
           ((uint32_t)b2 << 8) |
           (uint32_t)b3;
}

static void fpga_read_results(int fd, int32_t *results, size_t elements, uint32_t speed_hz)
{
    size_t transfer_len = (elements * 2u) + 3u;
    uint8_t *tx = calloc(transfer_len, sizeof(*tx));
    uint8_t *rx = calloc(transfer_len, sizeof(*rx));
    size_t i;

    if (tx == NULL || rx == NULL) {
        fprintf(stderr, "allocation failed while reading results\n");
        free(tx);
        free(rx);
        exit(EXIT_FAILURE);
    }

    tx[0] = CMD_READ_RESULT;
    spi_transfer(fd, tx, rx, transfer_len, speed_hz);

    if (g_debug_spi != 0) {
        size_t preview = transfer_len < 18u ? transfer_len : 18u;
        size_t j;
        printf("DEBUG result rx first bytes:");
        for (j = 0; j < preview; ++j) {
            printf(" %02X", rx[j]);
        }
        printf("\n");
    }

    for (i = 0; i < elements; ++i) {
        size_t base = 2u + (i * 2u);
        uint32_t word16 = ((uint32_t)recover_shifted_spi_byte(rx[base], rx[base + 1u]) << 8) |
                          (uint32_t)recover_shifted_spi_byte(rx[base + 1u], rx[base + 2u]);
        if ((word16 & 0x00008000u) != 0u) {
            word16 |= 0xFFFF0000u;
        }
        results[i] = (int32_t)word16;
    }

    free(tx);
    free(rx);
}

static int fpga_wait_done(int fd, uint32_t speed_hz, int timeout_ms)
{
    struct timespec start, now;
    unsigned int poll_count = 0;

    if (clock_gettime(CLOCK_MONOTONIC, &start) != 0) {
        die_perror("clock_gettime");
    }

    for (;;) {
        uint8_t status = fpga_read_status(fd, speed_hz);
        uint8_t size_field = (uint8_t)(status >> STATUS_SIZE_SHIFT);

        if (g_debug_spi != 0) {
            printf("DEBUG poll=%u status=0x%02X busy=%u done=%u size=%u\n",
                   poll_count,
                   status,
                   (unsigned int)(status & STATUS_BUSY_MASK ? 1u : 0u),
                   (unsigned int)(status & STATUS_DONE_MASK ? 1u : 0u),
                   (unsigned int)size_field);
        }

        if ((status & STATUS_DONE_MASK) != 0u && (status & STATUS_BUSY_MASK) == 0u) {
            return 0;
        }

        if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) {
            die_perror("clock_gettime");
        }
        if (diff_ns(&start, &now) > ((int64_t)timeout_ms * 1000000LL)) {
            uint8_t direct = 0;
            uint8_t shifted = 0;
            describe_status_candidates(g_last_status_rx, &direct, &shifted);
            fprintf(stderr,
                    "Timeout debug: raw=[%02X %02X %02X %02X] direct=0x%02X shifted=0x%02X decoded=0x%02X expected_size=%u\n",
                    g_last_status_rx[0],
                    g_last_status_rx[1],
                    g_last_status_rx[2],
                    g_last_status_rx[3],
                    direct,
                    shifted,
                    decode_status_byte(g_last_status_rx),
                    (unsigned int)g_last_configured_size);
            return -1;
        }
        ++poll_count;
    }
}

static void cpu_matrix_multiply(const int8_t *a, const int8_t *b, int32_t *out, int size)
{
    int row, col, k;

    for (row = 0; row < size; ++row) {
        for (col = 0; col < size; ++col) {
            int32_t acc = 0;
            for (k = 0; k < size; ++k) {
                acc += (int32_t)a[row * size + k] * (int32_t)b[k * size + col];
            }
            out[row * size + col] = acc;
        }
    }
}

static void fill_matrix_pattern(int8_t *matrix, int size, int bias)
{
    int i;
    int total = size * size;

    for (i = 0; i < total; ++i) {
        matrix[i] = (int8_t)(((i + bias) % 11) - 5);
    }
}

static int compare_results(const int32_t *lhs, const int32_t *rhs, size_t elements)
{
    size_t i;

    for (i = 0; i < elements; ++i) {
        if (lhs[i] != rhs[i]) {
            fprintf(stderr, "Mismatch at element %zu: cpu=%" PRId32 ", fpga=%" PRId32 "\n",
                    i, lhs[i], rhs[i]);
            return -1;
        }
    }
    return 0;
}

static void run_case(int fd, int size, uint32_t speed_hz)
{
    size_t elements = (size_t)size * (size_t)size;
    int8_t *a = calloc(elements, sizeof(*a));
    int8_t *b = calloc(elements, sizeof(*b));
    int32_t *cpu_out = calloc(elements, sizeof(*cpu_out));
    int32_t *fpga_out = NULL;
    uint32_t fpga_cycles = 0;
    uint32_t cpu_sum = 0;
    uint32_t fpga_sum = 0;
    int use_full_readback = (size <= SMALL_DIM) || g_force_full_readback;
    struct timespec cpu_start_ts, cpu_end_ts, fpga_start_ts, fpga_end_ts;

    if (use_full_readback != 0) {
        fpga_out = calloc(elements, sizeof(*fpga_out));
    }

    if (a == NULL || b == NULL || cpu_out == NULL || (use_full_readback != 0 && fpga_out == NULL)) {
        fprintf(stderr, "allocation failed for %dx%d matrices\n", size, size);
        free(a);
        free(b);
        free(cpu_out);
        free(fpga_out);
        exit(EXIT_FAILURE);
    }

    fill_matrix_pattern(a, size, 1);
    fill_matrix_pattern(b, size, 4);

    if (clock_gettime(CLOCK_MONOTONIC, &cpu_start_ts) != 0) {
        die_perror("clock_gettime");
    }
    cpu_matrix_multiply(a, b, cpu_out, size);
    if (clock_gettime(CLOCK_MONOTONIC, &cpu_end_ts) != 0) {
        die_perror("clock_gettime");
    }
    cpu_sum = cpu_checksum(cpu_out, elements);

    if (clock_gettime(CLOCK_MONOTONIC, &fpga_start_ts) != 0) {
        die_perror("clock_gettime");
    }
    fpga_set_size(fd, (uint8_t)size, speed_hz);
    fpga_write_matrix(fd, CMD_WRITE_A, a, elements, speed_hz);
    fpga_write_matrix(fd, CMD_WRITE_B, b, elements, speed_hz);
    fpga_start(fd, speed_hz);
    if (g_done_gpio_fd >= 0) {
        if (wait_done_gpio(5000) != 0) {
            fprintf(stderr, "Warning: done GPIO timeout for %dx%d, falling back to SPI status polling\n", size, size);
            if (fpga_wait_done(fd, speed_hz, 5000) != 0) {
                fprintf(stderr, "Timed out waiting for FPGA result for %dx%d case\n", size, size);
                free(a);
                free(b);
                free(cpu_out);
                free(fpga_out);
                exit(EXIT_FAILURE);
            }
        }
    } else if (fpga_wait_done(fd, speed_hz, 5000) != 0) {
        fprintf(stderr, "Timed out waiting for FPGA result for %dx%d case\n", size, size);
        free(a);
        free(b);
        free(cpu_out);
        free(fpga_out);
        exit(EXIT_FAILURE);
    }
    fpga_cycles = fpga_read_cycles(fd, speed_hz);
    if (use_full_readback != 0) {
        fpga_read_results(fd, fpga_out, elements, speed_hz);
    } else {
        fpga_sum = fpga_read_checksum(fd, speed_hz);
    }
    if (clock_gettime(CLOCK_MONOTONIC, &fpga_end_ts) != 0) {
        die_perror("clock_gettime");
    }

    if (use_full_readback != 0) {
        if (compare_results(cpu_out, fpga_out, elements) != 0) {
            fprintf(stderr, "Verification failed for %dx%d case\n", size, size);
            free(a);
            free(b);
            free(cpu_out);
            free(fpga_out);
            exit(EXIT_FAILURE);
        }
    } else if (cpu_sum != fpga_sum) {
        fprintf(stderr, "Checksum mismatch for %dx%d case: cpu=0x%08" PRIX32 ", fpga=0x%08" PRIX32 "\n",
                size, size, cpu_sum, fpga_sum);
        free(a);
        free(b);
        free(cpu_out);
        free(fpga_out);
        exit(EXIT_FAILURE);
    }

    printf("%dx%d verified\n", size, size);
    if (use_full_readback == 0) {
        printf("  Verification: checksum 0x%08" PRIX32 "\n", fpga_sum);
    }
    printf("  CPU time : %.3f us\n", (double)diff_ns(&cpu_start_ts, &cpu_end_ts) / 1000.0);
    printf("  FPGA compute: %u cycles (%.3f us at 100 MHz)\n",
           fpga_cycles,
           (double)fpga_cycles / 100.0);
    printf("  FPGA time: %.3f us (transfer + compute + readback)\n",
           (double)diff_ns(&fpga_start_ts, &fpga_end_ts) / 1000.0);

    free(a);
    free(b);
    free(cpu_out);
    free(fpga_out);
}

int main(int argc, char **argv)
{
    const char *device = "/dev/spidev0.0";
    const char *debug_env = getenv("MATRIX_DEBUG_SPI");
    const char *full_readback_env = getenv("MATRIX_FULL_READBACK");
    uint32_t speed_hz = DEFAULT_SPI_SPEED_HZ;
    int fd;

    if (debug_env != NULL && debug_env[0] != '\0' && strcmp(debug_env, "0") != 0) {
        g_debug_spi = 1;
    }
    if (full_readback_env != NULL && full_readback_env[0] != '\0' && strcmp(full_readback_env, "0") != 0) {
        g_force_full_readback = 1;
    }

    if (argc >= 2) {
        device = argv[1];
    }
    if (argc >= 3) {
        speed_hz = (uint32_t)strtoul(argv[2], NULL, 10);
    }

    init_done_gpio_from_env();
    fd = open_spi_device(device, speed_hz);

    printf("Host build: %s\n", HOST_BUILD_ID);
    printf("Using SPI device %s at %u Hz\n", device, speed_hz);
    if (g_done_gpio_fd >= 0) {
        printf("Using done GPIO %d for completion wait\n", g_done_gpio);
    }
    if (g_force_full_readback != 0) {
        printf("Full result readback forced for all sizes\n");
    }
    printf("Running small / medium / large benchmark set: %dx%d, %dx%d, %dx%d\n",
           SMALL_DIM, SMALL_DIM, MEDIUM_DIM, MEDIUM_DIM, LARGE_DIM, LARGE_DIM);
    run_case(fd, SMALL_DIM, speed_hz);
    run_case(fd, MEDIUM_DIM, speed_hz);
    run_case(fd, LARGE_DIM, speed_hz);

    close(fd);
    close_done_gpio();
    return EXIT_SUCCESS;
}
