package org.dessert86.gamebar.core

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PeerCheckTest {
    @Test fun ourAppIsAccepted() = assertTrue(isOurApp(10123, 10123, sameSigner = true))
    @Test fun ourAppOfAnotherUserIsAccepted() = assertTrue(isOurApp(1010123, 10123, sameSigner = true))
    @Test fun anotherAppIsRefused() = assertFalse(isOurApp(10124, 10123, sameSigner = true))
    @Test fun notInstalledIsRefused() = assertFalse(isOurApp(10123, null, sameSigner = true))
    @Test fun anotherSignerIsRefused() = assertFalse(isOurApp(10123, 10123, sameSigner = false))
    @Test fun systemUidsAreRefused() = assertFalse(isOurApp(1000, 1000, sameSigner = true))
}
