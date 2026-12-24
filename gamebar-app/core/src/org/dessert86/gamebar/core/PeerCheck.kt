package org.dessert86.gamebar.core

private const val UIDS_PER_USER = 100_000
private const val FIRST_APP_UID = 10_000

/** Whether the process on the other end of the helper's socket is our app, for any user of the laptop. */
fun isOurApp(peerUid: Int, ourAppId: Int?, sameSigner: Boolean): Boolean {
    val appId = peerUid % UIDS_PER_USER
    return sameSigner && appId >= FIRST_APP_UID && appId == ourAppId
}

fun userOf(uid: Int): Int = uid / UIDS_PER_USER

fun appIdOf(uid: Int): Int = uid % UIDS_PER_USER
