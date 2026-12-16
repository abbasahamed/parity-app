package com.parity.android

import java.math.BigInteger
import java.nio.ByteBuffer
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.SecureRandom
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Protocol v2 crypto (see PROTOCOL.md). Mirrors mac/Sources/Parity/Crypto.swift. */
object PBCrypto {
    fun hmac(key: ByteArray, vararg parts: ByteArray): ByteArray {
        val m = Mac.getInstance("HmacSHA256")
        m.init(SecretKeySpec(key, "HmacSHA256"))
        parts.forEach { m.update(it) }
        return m.doFinal()
    }

    /** HKDF-SHA256, output <= 32 bytes (single expand block). */
    fun hkdf(ikm: ByteArray, salt: ByteArray, info: String): ByteArray {
        val prk = hmac(if (salt.isEmpty()) ByteArray(32) else salt, ikm)
        return hmac(prk, info.toByteArray(), byteArrayOf(1))
    }

    fun random(n: Int) = ByteArray(n).also { SecureRandom().nextBytes(it) }
    fun equal(a: ByteArray, b: ByteArray) = java.security.MessageDigest.isEqual(a, b)

    private fun fix32(b: BigInteger): ByteArray {
        val a = b.toByteArray()
        return when {
            a.size == 32 -> a
            a.size > 32 -> a.copyOfRange(a.size - 32, a.size)
            else -> ByteArray(32 - a.size) + a
        }
    }

    class EcKeys {
        private val kp: KeyPair = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
        /** Uncompressed X9.63 point (65 bytes), same as CryptoKit's x963Representation. */
        val rawPub: ByteArray get() {
            val w = (kp.public as ECPublicKey).w
            return byteArrayOf(4) + fix32(w.affineX) + fix32(w.affineY)
        }
        fun shared(peerRaw: ByteArray): ByteArray {
            require(peerRaw.size == 65 && peerRaw[0].toInt() == 4) { "bad key" }
            val x = BigInteger(1, peerRaw.copyOfRange(1, 33))
            val y = BigInteger(1, peerRaw.copyOfRange(33, 65))
            val pub = KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(ECPoint(x, y), (kp.public as ECPublicKey).params))
            return KeyAgreement.getInstance("ECDH").run { init(kp.private); doPhase(pub, true); generateSecret() }
        }
    }
}

/** AES-GCM frames with strictly sequential counters. The phone sends on p2m and receives on m2p. */
class Session(secret: ByteArray, salt: ByteArray) {
    private val sendKey = SecretKeySpec(PBCrypto.hkdf(secret, salt, "pb2 p2m"), "AES")
    private val recvKey = SecretKeySpec(PBCrypto.hkdf(secret, salt, "pb2 m2p"), "AES")
    private var sendCtr = 0L
    private var recvCtr = 0L

    private fun nonce(c: Long): ByteArray = ByteBuffer.allocate(12).putLong(c).array()

    /** frame = nonce(12) || ciphertext || tag(16); plaintext = type(1) || payload */
    @Synchronized
    fun seal(type: Int, payload: ByteArray, len: Int = payload.size): ByteArray {
        val plain = ByteArray(1 + len)
        plain[0] = type.toByte()
        System.arraycopy(payload, 0, plain, 1, len)
        val n = nonce(sendCtr++)
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, sendKey, GCMParameterSpec(128, n))
        return n + c.doFinal(plain)
    }

    /** Returns (type, payload) or null if the frame is forged, replayed or out of order. */
    @Synchronized
    fun open(frame: ByteArray): Pair<Int, ByteArray>? {
        if (frame.size < 12 + 16 + 1) return null
        val n = frame.copyOfRange(0, 12)
        if (!n.contentEquals(nonce(recvCtr))) return null
        return try {
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, recvKey, GCMParameterSpec(128, n))
            val plain = c.doFinal(frame, 12, frame.size - 12)
            recvCtr++
            plain[0].toInt() to plain.copyOfRange(1, plain.size)
        } catch (_: Exception) { null }
    }
}
