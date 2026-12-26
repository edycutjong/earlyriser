/*
 * The workload inside a machine, and the check of its memory: one static program, no libraries needed in the image.
 *
 *   check serve PORT MIB SEED   fills MIB MiB, every page different and not compressible, from SEED, then answers HTTP:
 *       /            "here": the first answer; it reads none of the filled memory
 *       /all         reads every page and compares it with what it must hold: "pages N wrong W first P"
 *       /random/S    for S seconds reads pages in no order and compares: "read N wrong W first_ms T"
 *       /boot        the machine's boot id: the same after a wake, another after a start from the disks
 *
 * It checks the region it filled, not the guest's other memory, and each page as it is when it is read.
 * A page's content follows from the seed and its number alone, so nothing has to be remembered to check it.
 */
#include <errno.h>
#include <netinet/in.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#define PAGE 4096
#define WORDS (PAGE / sizeof(uint64_t))

static uint64_t mix(uint64_t x) /* splitmix64 */
{
	x += 0x9e3779b97f4a7c15ULL;
	x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
	x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
	return x ^ (x >> 31);
}

static void fill(uint64_t *page, uint64_t seed, uint64_t number)
{
	uint64_t x = mix(seed ^ mix(number));

	for (size_t i = 0; i < WORDS; i++)
		page[i] = x = mix(x);
}

static int right(const uint64_t *page, uint64_t seed, uint64_t number)
{
	uint64_t x = mix(seed ^ mix(number));

	for (size_t i = 0; i < WORDS; i++)
		if (page[i] != (x = mix(x)))
			return 0;
	return 1;
}

static uint64_t now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return (uint64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void boot_id(char *out, size_t size)
{
	FILE *file = fopen("/proc/sys/kernel/random/boot_id", "r");

	if (!file || !fgets(out, (int)size, file))
		snprintf(out, size, "unknown\n");
	if (file)
		fclose(file);
}

/* Writes the reply to `path` into `out`; says whether it knew the path. */
static int answer(const char *path, const char *memory, uint64_t pages, uint64_t seed, char *out, size_t size)
{
	uint64_t wrong = 0, read = 0, first = 0;

	if (!strcmp(path, "/")) {
		snprintf(out, size, "here\n");
	} else if (!strcmp(path, "/boot")) {
		boot_id(out, size);
	} else if (!strcmp(path, "/all")) {
		for (uint64_t n = 0; n < pages; n++)
			if (!right((const uint64_t *)(memory + n * PAGE), seed, n) && !wrong++)
				first = n;
		snprintf(out, size, "pages %llu wrong %llu first %llu\n", (unsigned long long)pages,
			 (unsigned long long)wrong, (unsigned long long)first);
	} else if (!strncmp(path, "/random/", 8)) {
		uint64_t start = now_ms(), until = start + 1000 * strtoull(path + 8, NULL, 10);
		uint64_t x = mix(start);

		while (now_ms() < until) {
			uint64_t n = (x = mix(x)) % pages;

			read++;
			if (!right((const uint64_t *)(memory + n * PAGE), seed, n) && !wrong++)
				first = now_ms() - start;
		}
		snprintf(out, size, "read %llu wrong %llu first_ms %llu\n", (unsigned long long)read,
			 (unsigned long long)wrong, (unsigned long long)first);
	} else {
		snprintf(out, size, "unknown\n");
		return 0;
	}
	return 1;
}

int main(int argc, char **argv)
{
	if (argc != 5 || strcmp(argv[1], "serve")) {
		fprintf(stderr, "usage: check serve PORT MIB SEED\n");
		return 2;
	}
	int port = atoi(argv[2]);
	uint64_t pages = strtoull(argv[3], NULL, 10) * (1024 * 1024 / PAGE), seed = strtoull(argv[4], NULL, 10);
	char *memory = mmap(NULL, pages * PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	if (!pages || memory == MAP_FAILED) {
		perror("check: mmap");
		return 1;
	}
	for (uint64_t n = 0; n < pages; n++)
		fill((uint64_t *)(memory + n * PAGE), seed, n);

	int one = 1, listening = socket(AF_INET, SOCK_STREAM, 0);
	struct sockaddr_in at = { .sin_family = AF_INET, .sin_port = htons((uint16_t)port) };

	signal(SIGPIPE, SIG_IGN);
	setsockopt(listening, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
	if (bind(listening, (struct sockaddr *)&at, sizeof(at)) || listen(listening, 64)) {
		perror("check: listen");
		return 1;
	}
	printf("check: %llu pages filled, serving on %d\n", (unsigned long long)pages, port);
	fflush(stdout);
	for (;;) {
		char request[1024], path[256] = "", body[256], reply[512];
		int client = accept(listening, NULL, NULL);

		if (client < 0)
			continue;
		ssize_t got = read(client, request, sizeof(request) - 1);

		if (got > 0) {
			request[got] = 0;
			if (sscanf(request, "GET %255s", path) == 1) {
				const char *status = answer(path, memory, pages, seed, body, sizeof(body)) ? "200 OK" : "404 Not Found";
				int length = snprintf(reply, sizeof(reply),
						      "HTTP/1.1 %s\r\nContent-Length: %zu\r\nConnection: close\r\n\r\n%s",
						      status, strlen(body), body);
				if (write(client, reply, (size_t)length) < 0)
					perror("check: write");
			}
		}
		close(client);
	}
}
