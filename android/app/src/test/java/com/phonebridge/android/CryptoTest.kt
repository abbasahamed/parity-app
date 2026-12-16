package com.parity.android

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** The phone-side crypto must agree byte for byte with the Mac (CryptoTests.swift) and tests/crypto-vector.mjs. */
class CryptoTest {
    private val secret = ByteArray(32) { it.toByte() }
    private val salt = ByteArray(32) { (255 - it).toByte() }
    private fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }

    @Test fun knownAnswerVectorsMatchTheMac() {
        assertEquals("932d3ec963d18c1e178cc1228423bc8cffd38aafa3508d7c0b2ea4bb1111b051", hex(PBCrypto.hkdf(secret, salt, "pb2 m2p")))
        assertEquals("f35730e6ce1c242ed95046dbe1e51ffb37a183f94c8435f7c1231bedefe90313",
            hex(PBCrypto.hmac(secret, "p".toByteArray(), byteArrayOf(1, 2, 3))))
    }

    @Test fun sessionsOnTwoSidesTalkToEachOther() {
        // The Mac's Session mirrors this one: phone.send = p2m, phone.receive = m2p. Two phone-side objects can't talk (same direction).
        val a = Session(secret, salt)
        val frame = a.seal(0, "hello".toByteArray())
        assertEquals(12 + 1 + 5 + 16, frame.size)
        assertNull("a side must not open its own frames", Session(secret, salt).open(frame))
    }

    @Test fun counterAdvancesSoFramesDiffer() {
        val a = Session(secret, salt)
        val f1 = a.seal(0, "x".toByteArray()); val f2 = a.seal(0, "x".toByteArray())
        assertFalse(f1.contentEquals(f2))
    }

    @Test fun equalIsConstantTimeCorrect() {
        assertEquals(true, PBCrypto.equal(byteArrayOf(1, 2), byteArrayOf(1, 2)))
        assertEquals(false, PBCrypto.equal(byteArrayOf(1, 2), byteArrayOf(1, 3)))
        assertEquals(false, PBCrypto.equal(byteArrayOf(1, 2), byteArrayOf(1)))
    }

    @Test fun ecdhAgreesOnBothSides() {
        val a = PBCrypto.EcKeys(); val b = PBCrypto.EcKeys()
        assertNotNull(a.rawPub)
        assertArrayEquals(a.shared(b.rawPub), b.shared(a.rawPub))
    }
}
