package moneyjar.core

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.bouncycastle.crypto.InvalidCipherTextException
import org.bouncycastle.crypto.agreement.X25519Agreement
import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.crypto.generators.HKDFBytesGenerator
import org.bouncycastle.crypto.modes.ChaCha20Poly1305
import org.bouncycastle.crypto.params.AEADParameters
import org.bouncycastle.crypto.params.HKDFParameters
import org.bouncycastle.crypto.params.KeyParameter
import org.bouncycastle.crypto.params.X25519PrivateKeyParameters
import org.bouncycastle.crypto.params.X25519PublicKeyParameters
import java.io.DataInputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

internal fun hkdf(material: ByteArray, salt: ByteArray, info: String): ByteArray = ByteArray(32).also { out ->
    HKDFBytesGenerator(SHA256Digest()).run { init(HKDFParameters(material, salt, info.encodeToByteArray())); generateBytes(out, 0, 32) }
}

/** Encrypts one connection, as SecureChannel does in SyncChannel.swift. */
internal class SecureChannel(material: ByteArray, transcript: ByteArray, isClient: Boolean) {
    private val sendKey: ByteArray
    private val receiveKey: ByteArray
    private var sent = 0L
    private var received = 0L

    init {
        val salt = MessageDigest.getInstance("SHA-256").digest(transcript)
        fun key(direction: String) = KeyParameter(hkdf(material, salt, "moneyjar.sync.v1.$direction")).key
        sendKey = key(if (isClient) "up" else "down")
        receiveKey = key(if (isClient) "down" else "up")
    }

    private fun run(encrypt: Boolean, key: ByteArray, count: Long, input: ByteArray): ByteArray {
        // Counting the messages means one can't be repeated, dropped or reordered.
        val nonce = ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN).putInt(0).putLong(count).array()
        val cipher = ChaCha20Poly1305()
        cipher.init(encrypt, AEADParameters(KeyParameter(key), 128, nonce))
        val out = ByteArray(cipher.getOutputSize(input.size))
        cipher.doFinal(out, cipher.processBytes(input, 0, input.size, out, 0))
        return out
    }

    fun seal(plain: ByteArray) = run(true, sendKey, sent, plain).also { sent++ }

    fun open(sealed: ByteArray): ByteArray {
        if (sealed.size < 16) throw SyncError.Insecure()
        return try { run(false, receiveKey, received, sealed).also { received++ } } catch (_: InvalidCipherTextException) { throw SyncError.Insecure() }
    }

    companion object {
        fun client(ephemeral: X25519PrivateKeyParameters, mac: ByteArray, macEphemeral: ByteArray, shared: ByteArray?, transcript: ByteArray): SecureChannel {
            fun agree(theirs: ByteArray) = ByteArray(32).also { out ->
                // Refuses keys that would give a predictable secret.
                try { X25519Agreement().run { init(ephemeral); calculateAgreement(X25519PublicKeyParameters(theirs, 0), out, 0) } }
                catch (_: RuntimeException) { throw SyncError.Insecure() }
            }
            return SecureChannel(agree(macEphemeral) + agree(mac) + (shared ?: ByteArray(0)), transcript, true)
        }
    }
}

/** How this device reaches others. Android supplies sockets that stay on Wi-Fi, and looks names up on the local network. */
interface LocalNetwork {
    fun socket(): Socket = Socket()
    fun find(service: String): InetSocketAddress? = null
}

/** What came back from the Mac. `snapshot` is null when both already match. */
class SyncAnswer(val snapshot: SyncSnapshot?, val hidden: HiddenEMIs)

/** The phone's side of syncing. It always makes the call; the Mac answers. These calls block, so make them off the main thread. */
class SyncClient(private val network: LocalNetwork) {
    /** Connects to a new Mac with the password or key chosen there. */
    fun pair(link: PairingLink, secret: String, device: ID, deviceName: String): SyncPeer = call(link.address, link.token, null, null) { connection ->
        connection.send("pair", buildJsonObject { put("secret", secret); put("device", device); put("name", deviceName) })
        val (kind, body) = connection.receive()
        when (kind) {
            "paired" -> {
                val key = body.text("key")
                if (Base64.getDecoder().decode(key).size != 32) throw SyncError.Insecure()
                SyncPeer(body.text("mac"), body.text("name"), key, link.address)
            }
            "wrongSecret" -> body.getValue("triesLeft").jsonPrimitive.int.let { throw if (it > 0) SyncError.WrongSecret(it) else SyncError.ExpiredCode() }
            "failed" -> throw SyncError.NotSaved()
            else -> throw SyncError.Insecure()
        }
    }

    /** Swaps changes with the Mac. Merged data must be merged once more, in case something changed here while waiting. */
    fun sync(mine: SyncSnapshot, mac: SyncPeer, device: ID): SyncAnswer = call(mac.address, null, device, Base64.getDecoder().decode(mac.key)) { connection ->
        connection.send("check", buildJsonObject { put("digest", Base64.getEncoder().encodeToString(mine.digest)) })
        val (first, hidden) = connection.receive()
        when (first) {
            "upToDate" -> return@call SyncAnswer(null, hidden.hidden())
            "sendYours" -> {}
            else -> throw SyncError.Insecure()
        }
        connection.quietLimit(60)
        connection.send("snapshot", JsonObject(mapOf("_0" to SwiftJson.json.encodeToJsonElement(SyncSnapshot.serializer(), mine))))
        val (kind, body) = connection.receive()
        when (kind) {
            "answer" -> {
                val merged = SwiftJson.json.decodeFromJsonElement(SyncSnapshot.serializer(), body.getValue("_0"))
                if (!merged.hasPlausibleTimes()) throw SyncError.WrongClock()
                SyncAnswer(merged, body.hidden())
            }
            "failed" -> throw if (body.text("_0") == "wrongClock") SyncError.WrongClock() else SyncError.NotSaved()
            else -> throw SyncError.Insecure()
        }
    }

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.content
    private fun JsonObject.hidden() = SwiftJson.json.decodeFromJsonElement(HiddenEMIs.serializer(), getValue("hidden"))

    private fun <T> call(address: SyncAddress, token: String?, device: ID?, shared: ByteArray?, work: (Connection) -> T): T {
        val connection = Connection(connect(address))
        try {
            val ephemeral = X25519PrivateKeyParameters(SecureRandom())
            val hello = SwiftJson.write(buildJsonObject {
                put("version", PROTOCOL)
                token?.let { put("token", it) }
                device?.let { put("device", it) }
                put("ephemeral", Base64.getEncoder().encodeToString(ephemeral.generatePublicKey().encoded))
            })
            connection.sendFrame(hello)
            val replyData = connection.receiveFrame(HELLO_LIMIT)
            val reply = SwiftJson.json.parseToJsonElement(replyData.decodeToString()).jsonObject
            when ((reply["refusal"] as? JsonPrimitive)?.content) {
                null -> {}
                "unknownDevice" -> throw SyncError.NotConnected()
                "expiredCode" -> throw SyncError.ExpiredCode()
                "newerVersion" -> throw SyncError.NewerVersion()
                else -> throw SyncError.Insecure()
            }
            connection.channel = SecureChannel.client(ephemeral, Base64.getDecoder().decode(address.publicKey), Base64.getDecoder().decode(reply.text("ephemeral")),
                                                      shared, hello + replyData)
            return work(connection)
        } catch (_: IOException) { throw SyncError.Interrupted()
        // Malformed messages: bad JSON, a missing field or bad Base64.
        } catch (_: IllegalArgumentException) { throw SyncError.Insecure()
        } catch (_: NoSuchElementException) { throw SyncError.Insecure()
        } finally { connection.close() }
    }

    /** Tries the Mac's last known addresses, then looks for it by name. */
    private fun connect(address: SyncAddress): Socket {
        fun attempt(place: InetSocketAddress, millis: Int): Socket? {
            val socket = network.socket()
            return try { socket.apply { tcpNoDelay = true; connect(place, millis) } } catch (_: IOException) { socket.close(); null }
        }
        return address.hosts.firstNotNullOfOrNull { attempt(InetSocketAddress(it, address.port), 2000) }
            ?: network.find(address.service)?.let { attempt(it, 10_000) } ?: throw SyncError.NotFound()
    }

    /** Whole messages over TCP, each with its length in front. */
    private class Connection(private val socket: Socket) {
        var channel: SecureChannel? = null
        private val input = DataInputStream(socket.getInputStream().buffered())

        init { quietLimit(15) }

        /** Drops the connection if the other side goes quiet. */
        fun quietLimit(seconds: Int) { socket.soTimeout = seconds * 1000 }

        fun sendFrame(body: ByteArray) {
            socket.getOutputStream().run { write(ByteBuffer.allocate(4 + body.size).putInt(body.size).put(body).array()); flush() }
        }

        fun receiveFrame(limit: Int): ByteArray {
            val length = input.readInt()
            if (length !in 1..limit) throw SyncError.Insecure()
            return ByteArray(length).also { input.readFully(it) }
        }

        fun send(kind: String, body: JsonObject) = sendFrame(channel!!.seal(SwiftJson.write(JsonObject(mapOf(kind to body)))))

        fun receive(): Pair<String, JsonObject> {
            val message = SwiftJson.json.parseToJsonElement(channel!!.open(receiveFrame(MESSAGE_LIMIT)).decodeToString()).jsonObject
            return message.entries.single().let { it.key to it.value.jsonObject }
        }

        fun close() { try { socket.close() } catch (_: IOException) {} }
    }

    companion object {
        /** Must equal ClientHello.current in SyncChannel.swift. Raise both together, when records gain something an older app would drop. */
        const val PROTOCOL = 9
        private const val HELLO_LIMIT = 1024
        private const val MESSAGE_LIMIT = 64 * 1024 * 1024
    }
}
