// SPDX-License-Identifier: Apache-2.0
/*
 * The libraries soft_gk.c uses, for gatekeeper/test.sh on a PC: a parcel is a growing array, "random" numbers count up, the clock stands still.
 *
 *   soft_gk_test < calls      each line is one call: its number, then "i VALUE", "l VALUE" and "b HEX" (or "b -" for null) as arguments
 *
 * prints for every call its status and the reply in hex.
 */
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef struct AParcel { uint8_t data[8192]; int32_t position, size; } AParcel;
typedef int32_t (*call_function)(void *, uint32_t, const AParcel *, AParcel *);
static call_function service;
static uint8_t next_random = 1;

static void put(AParcel *p, const void *from, int32_t size)
{
	if (size) memcpy(p->data + p->position, from, size);
	p->position += (size + 3) & ~3;
	if (p->position > p->size) p->size = p->position;
}
static int32_t get(const AParcel *in, void *to, int32_t size)
{
	AParcel *p = (AParcel *)in;

	if (p->position + size > p->size) return -61;			/* not enough data */
	if (size) memcpy(to, p->data + p->position, size);
	p->position += (size + 3) & ~3;
	return 0;
}

void arc4random_buf(void *to, size_t size) { for (uint8_t *p = to; size--; p++) *p = next_random++; }
int clock_gettime(clockid_t clock, struct timespec *now) { (void)clock; *now = (struct timespec){ 1234567, 891000000 }; return 0; }
int __android_log_print(int priority, const char *tag, const char *format, ...)
{
	va_list args;

	va_start(args, format);
	fprintf(stderr, "%d %s: ", priority, tag); vfprintf(stderr, format, args); fputc('\n', stderr);
	va_end(args);
	return 0;
}
void *AIBinder_Class_define(const char *name, void *create, void *destroy, call_function call)
{
	(void)create; (void)destroy;
	printf("interface %s\n", name);
	service = call;
	return &service;
}
void *AIBinder_new(const void *class, void *args) { (void)args; return (void *)class; }
void AIBinder_markVintfStability(void *binder) { (void)binder; puts("stable"); }
int32_t AServiceManager_addService(void *binder, const char *name) { (void)binder; printf("service %s\n", name); return 0; }
bool ABinderProcess_setThreadPoolMaxThreadCount(uint32_t threads) { printf("threads %u\n", threads); return true; }
int32_t AParcel_readInt32(const AParcel *p, int32_t *v) { return get(p, v, 4); }
int32_t AParcel_readInt64(const AParcel *p, int64_t *v) { return get(p, v, 8); }
int32_t AParcel_readByteArray(const AParcel *p, void *data, bool (*allocate)(void *, int32_t, int8_t **))
{
	int32_t size, error = get(p, &size, 4);
	int8_t *to = NULL;

	if (error) return error;
	if (!allocate(data, size, &to)) return -12;
	return size > 0 ? get(p, to, size) : 0;
}
int32_t AParcel_writeInt32(AParcel *p, int32_t v) { put(p, &v, 4); return 0; }
int32_t AParcel_writeInt64(AParcel *p, int64_t v) { put(p, &v, 8); return 0; }
int32_t AParcel_writeByteArray(AParcel *p, const int8_t *bytes, int32_t size) { put(p, &size, 4); if (size > 0) put(p, bytes, size); return 0; }
int32_t AParcel_writeString(AParcel *p, const char *text, int32_t length) { put(p, &length, 4); put(p, text, length); return 0; }
int32_t AParcel_getDataPosition(const AParcel *p) { return p->position; }
int32_t AParcel_setDataPosition(const AParcel *p, int32_t position) { ((AParcel *)p)->position = position; return 0; }
int32_t AParcel_writeStatusHeader(AParcel *p, const void *status) { (void)status; return AParcel_writeInt32(p, 0); }
void *AStatus_newOk(void) { return malloc(1); }
void AStatus_delete(void *status) { free(status); }

void ABinderProcess_joinThreadPool(void)
{
	char line[8192];

	while (fgets(line, sizeof(line), stdin)) {
		AParcel in = {}, out = {};
		char *word = strtok(line, " \n"), *value;
		uint32_t what = strtoul(word, NULL, 0);

		while ((word = strtok(NULL, " \n")) && (value = strtok(NULL, " \n"))) {
			if (*word == 'i') AParcel_writeInt32(&in, strtol(value, NULL, 0));
			if (*word == 'l') AParcel_writeInt64(&in, strtoll(value, NULL, 0));
			if (*word == 'b') {
				int8_t bytes[4096];
				int32_t n = 0;

				if (*value == '-') { AParcel_writeInt32(&in, -1); continue; }
				for (; *value && *value != '.'; value += 2) { unsigned int b; sscanf(value, "%2x", &b); bytes[n++] = b; }
				AParcel_writeByteArray(&in, bytes, n);
			}
		}
		in.position = 0;
		printf("call %#x -> %d ", what, service(NULL, what, &in, &out));
		for (int i = 0; i < out.size; i++) printf("%02x", out.data[i]);
		putchar('\n');
	}
}
