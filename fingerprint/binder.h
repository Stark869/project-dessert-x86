/* SPDX-License-Identifier: Apache-2.0
 * What the fingerprint services use of Android's own libraries. They are built without Google's NDK, so it is declared here. */
#pragma once

/* ---- libbinder_ndk: Android's interface for services in C ---- */
typedef struct AIBinder AIBinder;
typedef struct AIBinder_Class AIBinder_Class;
typedef struct AParcel AParcel;
typedef struct AStatus AStatus;
typedef int32_t binder_status_t;
typedef uint32_t transaction_code_t;
typedef uint32_t binder_flags_t;
enum { STATUS_OK = 0, STATUS_PERMISSION_DENIED = -1, STATUS_BAD_VALUE = -22, UNKNOWN_TRANSACTION = -74 };

AIBinder_Class *AIBinder_Class_define(const char *interface, void *(*create)(void *), void (*destroy)(void *),
				      binder_status_t (*call)(AIBinder *, transaction_code_t, const AParcel *, AParcel *));
AIBinder *AIBinder_new(const AIBinder_Class *class, void *args);
void *AIBinder_getUserData(AIBinder *binder);
bool AIBinder_associateClass(AIBinder *binder, const AIBinder_Class *class);
void AIBinder_incStrong(AIBinder *binder);
void AIBinder_decStrong(AIBinder *binder);
void AIBinder_markVintfStability(AIBinder *binder);
uint32_t AIBinder_getCallingUid(void);
binder_status_t AIBinder_prepareTransaction(AIBinder *binder, AParcel **in);
binder_status_t AIBinder_transact(AIBinder *binder, transaction_code_t code, AParcel **in, AParcel **out, binder_flags_t flags);
int32_t AServiceManager_addService(AIBinder *binder, const char *name);
bool ABinderProcess_setThreadPoolMaxThreadCount(uint32_t threads);
void ABinderProcess_joinThreadPool(void);

void AParcel_delete(AParcel *parcel);
int32_t AParcel_getDataPosition(const AParcel *parcel);
binder_status_t AParcel_setDataPosition(const AParcel *parcel, int32_t position);
binder_status_t AParcel_readInt32(const AParcel *parcel, int32_t *value);
binder_status_t AParcel_readInt64(const AParcel *parcel, int64_t *value);
binder_status_t AParcel_readStrongBinder(const AParcel *parcel, AIBinder **binder);
binder_status_t AParcel_readByteArray(const AParcel *parcel, void *data, bool (*allocate)(void *data, int32_t size, int8_t **out));
binder_status_t AParcel_readInt32Array(const AParcel *parcel, void *data, bool (*allocate)(void *data, int32_t count, int32_t **out));
binder_status_t AParcel_writeInt32(AParcel *parcel, int32_t value);
binder_status_t AParcel_writeInt64(AParcel *parcel, int64_t value);
binder_status_t AParcel_writeByte(AParcel *parcel, int8_t value);
binder_status_t AParcel_writeBool(AParcel *parcel, bool value);
binder_status_t AParcel_writeByteArray(AParcel *parcel, const int8_t *bytes, int32_t size);
binder_status_t AParcel_writeInt32Array(AParcel *parcel, const int32_t *values, int32_t count);
binder_status_t AParcel_writeString(AParcel *parcel, const char *text, int32_t length);
binder_status_t AParcel_writeStrongBinder(AParcel *parcel, AIBinder *binder);
binder_status_t AParcel_writeStatusHeader(AParcel *parcel, const AStatus *result);
AStatus *AStatus_newOk(void);
void AStatus_delete(AStatus *result);

/* ---- libc: the start of a program, which the NDK's crtbegin.o does otherwise (bionic/libc/bionic/libc_init_common.h) ---- */
struct init_arrays {
	void (**before)(void), (**start)(void), (**end)(void);
	size_t before_count, start_count, end_count;
};
_Noreturn void __libc_init(void *stack, void (*unused)(void), int (*main)(int, char **, char **), const struct init_arrays *arrays);
