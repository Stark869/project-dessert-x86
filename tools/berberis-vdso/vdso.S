// libnative_bridge_vdso.so for Berberis, Google's ARM translator (docs/arm-translation.md).
//
// The translator never runs this code. It loads the library to have ARM64 addresses of its own, and attaches a handler of its
// own to each address it asks for by name. Whatever an ARM app calls there arrives in the translator.
//
// The copy in Google's build 17068098 is older than its libndk_translation.so and lacks native_bridge_jni_trampolines. So the
// translator aborts as soon as an ARM library with a JNI_OnLoad is loaded.
//
// How large the table is comes from libndk_translation.so itself: it wants one 8 byte place for each of these, and stops with a
// message if the symbol is smaller than JNI_SLOTS * 8 bytes (0xcf8).

#define JNI_SLOTS 415

    .text

// An address that nothing is attached to: stop there, instead of running on into the next one.
.macro place name
    .globl  \name
    .type   \name, %function
    .balign 8
\name:
    .cfi_startproc
    udf     #0
    udf     #0
    .cfi_endproc
    .size   \name, . - \name
.endm

    place native_bridge_trace
    place native_bridge_intercept_symbol
    place native_bridge_post_init

// Where ARM functions return to that were called by x86 code. A program that walks up the stack finds here how to go on: the
// translator puts a frame of 32 bytes on the ARM stack, which begins with the caller's x29 and x30. Such a program looks at the
// instruction BEFORE a return address, so the description begins one instruction early.
    .balign 8
    .cfi_startproc
    .cfi_def_cfa x29, 32
    .cfi_offset  x29, -32
    .cfi_offset  x30, -24
    udf     #0
    .globl  native_bridge_call_guest
    .type   native_bridge_call_guest, %function
native_bridge_call_guest:
    udf     #0
    .cfi_endproc
    .size   native_bridge_call_guest, . - native_bridge_call_guest

// One place for each function of JNIEnv and JavaVM, and for the other functions that the translator hands to ARM code.
    .globl  native_bridge_jni_trampolines
    .type   native_bridge_jni_trampolines, %function
    .balign 8
native_bridge_jni_trampolines:
    .cfi_startproc
    .rept   JNI_SLOTS * 2
    udf     #0
    .endr
    .cfi_endproc
    .size   native_bridge_jni_trampolines, . - native_bridge_jni_trampolines

    .section .note.GNU-stack, "", %progbits
