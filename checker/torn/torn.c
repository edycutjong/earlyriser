/*
 * Shows, on memory of Linux's own and with no module of anybody's, that one word can reach a system call in two halves.
 * One thread writes whole 8-byte words, one passes the page to pwrite(), one unmaps the page and touches it again. When
 * the first load of a copy finds no page, arm64's copy_from_user tries a single byte; if the page is back by then, one
 * byte is copied, and the rest in another go. A word written in between has its first byte from before. That can be
 * any word of the page, as a copy that stops halfway begins again there.
 * On x86-64 a word can come in halves too, far less often.
 * So the checker asks that every byte is from before or after a write, and not every word (src/content.rs).
 *
 * usage: cc -O2 -pthread torn.c -o torn && ./torn [SECONDS]
 */
#define _GNU_SOURCE
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static volatile int stop;
static uint64_t *always, *flaps;

static void *writes(void *none)
{
	for (uint64_t next = 1; !stop; next++)
		for (int at = 0; at < 512; at++)
			__atomic_store_n(&always[at], (next & 0xff) * 0x0101010101010101ull, __ATOMIC_RELAXED);
	return none;
}

static void *unmaps(void *none)
{
	while (!stop) {
		madvise(flaps, 4096, MADV_DONTNEED);
		(void)*(volatile uint64_t *)flaps;
	}
	return none;
}

int main(int count, char **words)
{
	int memory = memfd_create("torn", 0), into = memfd_create("into", 0);
	time_t end = time(NULL) + (count > 1 ? atoi(words[1]) : 60);
	unsigned long copies = 0, first = 0, later = 0;
	pthread_t threads[2];
	uint64_t got[512];

	if (memory < 0 || into < 0 || ftruncate(memory, 4096))
		return 1;
	always = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, memory, 0);
	flaps = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, memory, 0);
	pthread_create(&threads[0], NULL, writes, NULL);
	pthread_create(&threads[1], NULL, unmaps, NULL);
	while (time(NULL) < end) {
		for (long done = 0, one; done < 4096; done += one)
			if ((one = pwrite(into, (char *)flaps + done, 4096 - done, done)) <= 0)
				return 1;
		if (pread(into, got, 4096, 0) != 4096)
			return 1;
		copies++;
		for (int at = 0; at < 512; at++) {
			if (got[at] == (got[at] & 0xff) * 0x0101010101010101ull)
				continue;
			if (!(at ? later++ : first++))
				printf("word %d: %016llx\n", at, (unsigned long long)got[at]);
		}
	}
	stop = 1;
	printf("%lu copies of a page: the first word in halves %lu times, other words %lu times\n", copies, first, later);
	return 0;
}
